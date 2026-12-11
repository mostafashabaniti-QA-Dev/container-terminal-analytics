-- ============================================================================
-- Q06  Are the ships keeping to their rotation?
--
-- Business question: the average gap between one call and the next for the
-- same vessel, compared with the published rotation of the service it runs.
-- A ship calling more often than its rotation means the rotation is being
-- run with extra loaders; a longer gap means a skipped call.
--
-- Techniques: LAG() per vessel, HAVING on an aggregate, join back to the
-- service master for the planned cadence.
-- ============================================================================
WITH calls AS (
    SELECT v.vessel_id,
           v.service_id,
           v.ata,
           lag(v.ata) OVER (PARTITION BY v.vessel_id ORDER BY v.ata) AS previous_ata
      FROM vessel_visits v
     WHERE v.ata IS NOT NULL
), intervals AS (
    SELECT vessel_id,
           service_id,
           EXTRACT(epoch FROM (ata - previous_ata)) / 86400.0 AS days_since_previous_call
      FROM calls
     WHERE previous_ata IS NOT NULL
)
SELECT ve.name                                                    AS vessel,
       sl.name                                                    AS carrier,
       count(*)                                                   AS calls_measured,
       round(avg(i.days_since_previous_call)::numeric, 1)         AS avg_days_between_calls,
       round(min(i.days_since_previous_call)::numeric, 1)         AS shortest_gap_days,
       round(max(i.days_since_previous_call)::numeric, 1)         AS longest_gap_days,
       round(avg(s.rotation_days)::numeric, 1)                    AS planned_rotation_days,
       round(avg(i.days_since_previous_call)::numeric - avg(s.rotation_days)::numeric, 1) AS gap_vs_rotation_days
  FROM intervals i
  JOIN vessels ve       ON ve.vessel_id = i.vessel_id
  JOIN shipping_lines sl ON sl.line_id  = ve.line_id
  LEFT JOIN services s  ON s.service_id = i.service_id
 GROUP BY ve.name, sl.name
HAVING count(*) >= 20
 ORDER BY abs(round(avg(i.days_since_previous_call)::numeric - avg(s.rotation_days)::numeric, 1)) DESC NULLS LAST
 LIMIT 20;
