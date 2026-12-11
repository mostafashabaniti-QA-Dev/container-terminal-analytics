-- ============================================================================
-- 005_views.sql
--
-- Reporting views. Each one is a single definition of a metric that would
-- otherwise be re-derived (and re-derived slightly differently) in several
-- queries: turnaround, monthly throughput, container dwell and invoice totals.
-- ============================================================================

BEGIN;

-- ---------------------------------------------------------------------------
-- One row per port call, with the numbers operations managers ask for.
-- ---------------------------------------------------------------------------
CREATE VIEW v_vessel_visit_kpi AS
WITH move_stats AS (
    SELECT m.visit_id,
           count(*) FILTER (WHERE m.move_type = 'discharge') AS discharge_moves,
           count(*) FILTER (WHERE m.move_type = 'load')      AS load_moves,
           count(*) FILTER (WHERE m.move_type = 'restow')    AS restow_moves,
           count(*) FILTER (WHERE m.move_type IN ('discharge','load')) AS cargo_moves,
           coalesce(sum(c.teu_factor) FILTER (WHERE m.move_type IN ('discharge','load')), 0) AS cargo_teu,
           min(m.moved_at) FILTER (WHERE m.move_type IN ('discharge','load')) AS first_cargo_move_at,
           max(m.moved_at) FILTER (WHERE m.move_type IN ('discharge','load')) AS last_cargo_move_at,
           count(DISTINCT m.crane_id) FILTER (WHERE m.crane_id IS NOT NULL) AS cranes_used
      FROM container_moves m
      JOIN containers c ON c.container_id = m.container_id
     GROUP BY m.visit_id
), berth_stats AS (
    SELECT a.visit_id,
           sum(EXTRACT(epoch FROM (coalesce(a.actual_end, a.planned_end) - coalesce(a.actual_start, a.planned_start)))) / 3600.0 AS berth_hours
      FROM berth_allocations a
     GROUP BY a.visit_id
)
SELECT v.visit_id,
       v.vessel_id,
       ve.name                                   AS vessel_name,
       ve.imo_number,
       ve.teu_capacity,
       v.terminal_id,
       t.name                                    AS terminal_name,
       v.berth_id,
       b.code                                    AS berth_code,
       v.service_id,
       s.code                                    AS service_code,
       sl.name                                   AS line_name,
       v.voyage_in,
       v.eta, v.ata, v.atd, v.status,
       round(EXTRACT(epoch FROM (v.ata - v.eta)) / 60.0, 1)   AS arrival_delay_minutes,
       round(EXTRACT(epoch FROM (v.atd - v.ata)) / 3600.0, 2) AS turnaround_hours,
       round(bs.berth_hours, 2)                  AS berth_hours,
       coalesce(ms.discharge_moves, 0)           AS discharge_moves,
       coalesce(ms.load_moves, 0)                AS load_moves,
       coalesce(ms.restow_moves, 0)              AS restow_moves,
       coalesce(ms.cargo_moves, 0)               AS cargo_moves,
       coalesce(ms.cargo_teu, 0)                 AS cargo_teu,
       coalesce(ms.cranes_used, 0)               AS cranes_used,
       ms.first_cargo_move_at,
       ms.last_cargo_move_at,
       CASE WHEN coalesce(ms.cargo_moves, 0) > 0 AND bs.berth_hours > 0
            THEN round(ms.cargo_moves / bs.berth_hours, 2)
       END                                       AS moves_per_berth_hour
  FROM vessel_visits v
  JOIN vessels ve        ON ve.vessel_id  = v.vessel_id
  JOIN terminals t       ON t.terminal_id = v.terminal_id
  JOIN shipping_lines sl ON sl.line_id    = ve.line_id
  LEFT JOIN berths b     ON b.berth_id    = v.berth_id
  LEFT JOIN services s   ON s.service_id  = v.service_id
  LEFT JOIN move_stats ms ON ms.visit_id  = v.visit_id
  LEFT JOIN berth_stats bs ON bs.visit_id = v.visit_id;

COMMENT ON VIEW v_vessel_visit_kpi IS 'Port-call level KPI row: turnaround, berth hours, moves, TEU and crane count.';

-- ---------------------------------------------------------------------------
-- Throughput per terminal per month.
-- ---------------------------------------------------------------------------
CREATE VIEW v_terminal_monthly_throughput AS
SELECT date_trunc('month', m.moved_at)::date                                   AS month_start,
       t.terminal_id,
       t.name                                                                  AS terminal_name,
       p.name                                                                  AS port_name,
       count(*) FILTER (WHERE m.move_type IN ('discharge','load'))             AS cargo_moves,
       sum(c.teu_factor) FILTER (WHERE m.move_type IN ('discharge','load'))    AS teu,
       count(*) FILTER (WHERE m.move_type = 'restow')                          AS restows,
       count(*) FILTER (WHERE m.move_type = 'gate_out')                        AS gate_out_moves,
       count(DISTINCT m.visit_id)                                              AS visits_served
  FROM container_moves m
  JOIN containers c     ON c.container_id = m.container_id
  JOIN vessel_visits v  ON v.visit_id     = m.visit_id
  JOIN terminals t      ON t.terminal_id  = v.terminal_id
  JOIN ports p          ON p.port_id      = t.port_id
 GROUP BY 1, 2, 3, 4;

COMMENT ON VIEW v_terminal_monthly_throughput IS 'TEU, moves and calls per terminal per calendar month.';

-- ---------------------------------------------------------------------------
-- Import container dwell: discharge to gate-out for the same box and call.
-- ---------------------------------------------------------------------------
CREATE VIEW v_container_dwell AS
WITH discharged AS (
    SELECT container_id,
           visit_id,
           min(moved_at) AS discharged_at
      FROM container_moves
     WHERE move_type = 'discharge'
     GROUP BY container_id, visit_id
), gated_out AS (
    SELECT container_id,
           visit_id,
           min(moved_at) AS gated_out_at
      FROM container_moves
     WHERE move_type = 'gate_out'
     GROUP BY container_id, visit_id
), paired AS (
    -- a box is gated out on the same call it was discharged, and always after
    -- the discharge move; the join keeps that pairing set-based
    SELECT d.container_id,
           d.visit_id,
           d.discharged_at,
           g.gated_out_at
      FROM discharged d
      JOIN gated_out g
        ON g.container_id = d.container_id
       AND g.visit_id     = d.visit_id
       AND g.gated_out_at > d.discharged_at
)
SELECT p.container_id,
       c.container_number,
       c.container_category,
       c.size_ft,
       c.teu_factor,
       p.visit_id,
       v.terminal_id,
       p.discharged_at,
       p.gated_out_at,
       round(EXTRACT(epoch FROM (p.gated_out_at - p.discharged_at)) / 86400.0, 2) AS dwell_days
  FROM paired p
  JOIN containers c    ON c.container_id = p.container_id
  JOIN vessel_visits v ON v.visit_id     = p.visit_id;

COMMENT ON VIEW v_container_dwell IS 'One row per discharged import box that has left the gate, with dwell in days.';

-- ---------------------------------------------------------------------------
-- The tariff rate in force today, one row per code.
-- ---------------------------------------------------------------------------
CREATE VIEW v_current_tariff AS
SELECT DISTINCT ON (code)
       tariff_item_id, code, description, charge_basis, rate_usd, effective_from, effective_to
  FROM tariff_items
 WHERE effective_from <= CURRENT_DATE
   AND (effective_to IS NULL OR effective_to > CURRENT_DATE)
 ORDER BY code, effective_from DESC;

COMMENT ON VIEW v_current_tariff IS 'Latest tariff row per code that is in force today; the rate history stays in tariff_items.';

-- ---------------------------------------------------------------------------
-- Invoice totals derived from the lines.
-- ---------------------------------------------------------------------------
CREATE VIEW v_invoice_balances AS
SELECT i.invoice_id,
       i.invoice_number,
       i.customer_id,
       cu.name                                                             AS customer_name,
       i.visit_id,
       i.issued_on,
       i.due_on,
       i.status,
       count(l.invoice_line_id)                                            AS line_count,
       coalesce(sum(l.quantity * l.unit_rate_usd), 0)::numeric(14,2)       AS invoice_total_usd,
       CASE WHEN i.status IN ('paid','void') THEN 0
            ELSE greatest(CURRENT_DATE - i.due_on, 0)
       END                                                                 AS days_past_due
  FROM invoices i
  JOIN customers cu        ON cu.customer_id = i.customer_id
  LEFT JOIN invoice_lines l ON l.invoice_id  = i.invoice_id
 GROUP BY i.invoice_id, i.invoice_number, i.customer_id, cu.name, i.visit_id, i.issued_on, i.due_on, i.status;

COMMENT ON VIEW v_invoice_balances IS 'Invoice header with the total computed from its lines and the days past due.';

COMMIT;
