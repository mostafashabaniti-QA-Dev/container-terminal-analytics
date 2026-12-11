-- ============================================================================
-- seeds/002_operations.sql
--
-- Port calls and the resources they consume: berth windows, ship-to-shore
-- cranes, pilots and incidents.
--
-- 3,500 calls over 2025-01-01 .. 2026-11-30. Each vessel's calls are spaced
-- 21 days apart so no ship is ever in two places at once and the interval
-- between consecutive calls of the same ship is meaningful.
-- ============================================================================

SET TIME ZONE 'UTC';
BEGIN;

-- ---------------------------------------------------------------------------
-- Plan every call once, then derive the visit and its berth windows from it.
-- ---------------------------------------------------------------------------
CREATE TEMP TABLE plan ON COMMIT DROP AS
WITH ref AS (
    SELECT -- terminals are picked in proportion to their annual capacity, so a
           -- 520k TEU terminal takes more calls than an 80k TEU one
           (SELECT array_agg(t.terminal_id ORDER BY t.terminal_id)
              FROM terminals t
              CROSS JOIN LATERAL generate_series(
                     1, greatest(1, round(t.annual_capacity_teu / 20000.0)::int)) AS slot) AS terms,
           (SELECT array_agg(service_id  ORDER BY service_id)  FROM services)  AS svcs
), base AS (
    SELECT i                                                                     AS rn,
           ((i - 1) % 110) + 1                                                   AS vsl_idx,
           ((i - 1) / 110)                                                       AS call_seq,
           ref.terms[1 + seed.rnd_int('v-term-' || i, 0, array_length(ref.terms, 1) - 1)] AS terminal_id,
           ref.svcs [1 + seed.rnd_int('v-svc-'  || i, 0, array_length(ref.svcs, 1) - 1)]  AS service_id,
           timestamptz '2025-01-01 00:00:00+00'
             + (((i - 1) / 110) * 22.8 + seed.rnd('v-jit-' || i) * 8) * interval '1 day'    AS eta
      FROM generate_series(1, 3500) AS i
      CROSS JOIN ref
), timed AS (
    SELECT b.*,
           -- two thirds of calls arrive within 90 minutes of the estimate
           CASE WHEN seed.rnd('v-ontime-' || b.rn) < 0.65
                THEN b.eta + (seed.rnd('v-early-' || b.rn) * 180 - 90) * interval '1 minute'
                ELSE b.eta + seed.delay_minutes('v-late-' || b.rn, 420) * interval '1 minute'
           END                                                  AS ata,
           (18 + seed.rnd('v-plan-stay-' || b.rn) * 22) * interval '1 hour' AS planned_stay,
           (16 + seed.rnd('v-act-stay-'  || b.rn) * 26) * interval '1 hour' AS actual_stay
      FROM base b
), joined AS (
    SELECT t.*,
           v.vessel_id,
           t.ata + t.planned_stay AS etd,
           t.ata + t.actual_stay  AS atd
      FROM timed t
      JOIN (SELECT vessel_id, row_number() OVER (ORDER BY vessel_id) AS idx FROM vessels) v
        ON v.idx = t.vsl_idx
)
SELECT j.rn, j.vessel_id, j.terminal_id, j.service_id, j.call_seq,
       j.eta, j.ata, j.etd, j.atd,
       CASE WHEN j.eta > timestamptz '2026-12-09 00:00:00+00' THEN 'planned'
            WHEN j.eta > timestamptz '2026-12-05 00:00:00+00' THEN 'arrived'
            ELSE 'completed' END AS status,
       bb.berth_id
  FROM joined j
  LEFT JOIN LATERAL (
        SELECT b2.berth_id
          FROM berths b2
         WHERE b2.terminal_id = j.terminal_id
         ORDER BY b2.berth_id
         LIMIT 1 OFFSET seed.rnd_int('v-berth-' || j.rn, 0, 3)
       ) bb ON true;

INSERT INTO vessel_visits (vessel_id, terminal_id, berth_id, service_id,
                           voyage_in, voyage_out, eta, ata, etd, atd, status)
SELECT p.vessel_id,
       p.terminal_id,
       CASE WHEN p.status = 'completed' THEN p.berth_id END,
       p.service_id,
       to_char(p.eta, 'YY') || 'NB' || (p.call_seq + 1),
       to_char(p.eta, 'YY') || 'SB' || (p.call_seq + 1),
       p.eta,
       CASE WHEN p.status = 'planned' THEN NULL ELSE p.ata END,
       p.etd,
       CASE WHEN p.status = 'completed' THEN p.atd END,
       p.status
  FROM plan p;

-- ---------------------------------------------------------------------------
-- Berth windows. Calls flagged as a shift get their window split in two: the
-- first allocation ends mid-call and a second berth takes over.
-- ---------------------------------------------------------------------------
INSERT INTO berth_allocations (visit_id, berth_id, planned_start, planned_end,
                               actual_start, actual_end, is_shift)
SELECT v.visit_id,
       v.berth_id,
       v.eta + interval '40 minutes',
       CASE WHEN seed.rnd('shift-' || v.visit_id) < 0.05 AND v.atd IS NOT NULL
            THEN v.ata + (v.atd - v.ata) / 2
            ELSE v.etd END,
       CASE WHEN v.ata IS NOT NULL THEN v.ata + interval '40 minutes' END,
       CASE WHEN v.atd IS NOT NULL AND seed.rnd('shift-' || v.visit_id) < 0.05
            THEN v.ata + (v.atd - v.ata) / 2
            ELSE v.atd END,
       false
  FROM vessel_visits v
 WHERE v.berth_id IS NOT NULL;

INSERT INTO berth_allocations (visit_id, berth_id, planned_start, planned_end,
                               actual_start, actual_end, is_shift)
SELECT v.visit_id,
       b2.berth_id,
       least(v.ata + (v.atd - v.ata) / 2, v.etd - interval '2 hours'),
       greatest(v.etd, least(v.ata + (v.atd - v.ata) / 2, v.etd - interval '2 hours') + interval '2 hours'),
       v.ata + (v.atd - v.ata) / 2,
       v.atd,
       true
  FROM vessel_visits v
  CROSS JOIN LATERAL (
        SELECT b3.berth_id
          FROM berths b3
         WHERE b3.terminal_id = v.terminal_id
           AND b3.berth_id <> v.berth_id
         ORDER BY b3.berth_id
         LIMIT 1 OFFSET seed.rnd_int('shift-berth-' || v.visit_id, 0, 2)
       ) b2
 WHERE v.atd IS NOT NULL
   AND seed.rnd('shift-' || v.visit_id) < 0.05;

-- ---------------------------------------------------------------------------
-- Ship-to-shore cranes working each window.
-- ---------------------------------------------------------------------------
INSERT INTO crane_assignments (allocation_id, crane_id, started_at, ended_at)
SELECT a.allocation_id,
       cr.crane_id,
       coalesce(a.actual_start, a.planned_start) + interval '30 minutes',
       coalesce(a.actual_end,   a.planned_end)   - interval '30 minutes'
  FROM berth_allocations a
  JOIN vessel_visits v ON v.visit_id = a.visit_id
  CROSS JOIN LATERAL generate_series(1, seed.rnd_int('cranes-' || a.allocation_id, 2, 3)) AS g(n)
  CROSS JOIN LATERAL (
        SELECT q.crane_id
          FROM quay_cranes q
         WHERE q.terminal_id = v.terminal_id
           AND q.crane_type = 'ship_to_shore'
         ORDER BY q.crane_id
         LIMIT 1 OFFSET (g.n - 1)
       ) cr
 WHERE coalesce(a.actual_end, a.planned_end) - coalesce(a.actual_start, a.planned_start) > interval '2 hours';

-- ---------------------------------------------------------------------------
-- Pilots: one inbound movement and one outbound movement per call.
-- ---------------------------------------------------------------------------
INSERT INTO pilot_assignments (visit_id, pilot_id, boarded_at, disembarked_at)
SELECT v.visit_id, p.pilot_id, v.ata - interval '90 minutes', v.ata + interval '30 minutes'
  FROM vessel_visits v
  CROSS JOIN LATERAL (SELECT pilot_id FROM pilots ORDER BY pilot_id LIMIT 1 OFFSET seed.rnd_int('pilot-in-' || v.visit_id, 0, 13)) p
 WHERE v.ata IS NOT NULL
UNION ALL
SELECT v.visit_id, p.pilot_id, v.atd - interval '60 minutes', v.atd + interval '45 minutes'
  FROM vessel_visits v
  CROSS JOIN LATERAL (SELECT pilot_id FROM pilots ORDER BY pilot_id LIMIT 1 OFFSET seed.rnd_int('pilot-out-' || v.visit_id, 0, 13)) p
 WHERE v.atd IS NOT NULL;

-- ---------------------------------------------------------------------------
-- Incidents that eat into a call.
-- ---------------------------------------------------------------------------
INSERT INTO incidents (visit_id, incident_type, severity, started_at, ended_at, notes)
SELECT v.visit_id,
       t.itype,
       (ARRAY['low','low','medium','medium','high'])[1 + seed.rnd_int('inc-sev-' || v.visit_id, 0, 4)],
       st.started_at,
       least(st.started_at + (20 + seed.rnd('inc-dur-' || v.visit_id) * 540) * interval '1 minute', v.atd),
       CASE t.itype
            WHEN 'weather'      THEN 'Wind above the crane operating limit, quay work suspended'
            WHEN 'mechanical'   THEN 'Crane spreader fault, maintenance called out'
            WHEN 'labour'       THEN 'Gang changeover ran over the planned window'
            WHEN 'customs'      THEN 'Hold placed on cargo pending documentation review'
            WHEN 'berth_shift'  THEN 'Vessel shifted to release the berth for a waiting call'
            WHEN 'pilot_delay'  THEN 'Pilot boarding delayed by launch availability'
            WHEN 'crane_failure' THEN 'Ship-to-shore crane out of service'
            ELSE 'Security inspection extended'
       END
  FROM vessel_visits v
  CROSS JOIN LATERAL (
        SELECT (ARRAY['weather','weather','weather','mechanical','labour','customs',
                      'berth_shift','pilot_delay','crane_failure','security'])[1 + seed.rnd_int('inc-type-' || v.visit_id, 0, 9)] AS itype
       ) t
  CROSS JOIN LATERAL (
        SELECT v.ata + (v.atd - v.ata) * (0.05 + seed.rnd('inc-start-' || v.visit_id) * 0.6) AS started_at
       ) st
 WHERE v.atd IS NOT NULL
   AND v.atd - v.ata > interval '3 hours'
   AND seed.rnd('inc-yes-' || v.visit_id) < 0.30
   AND st.started_at + interval '20 minutes' < v.atd;

COMMIT;
