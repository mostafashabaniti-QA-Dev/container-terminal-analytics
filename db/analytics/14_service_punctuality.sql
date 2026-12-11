-- ============================================================================
-- Q14  Which liner services arrive on time?
--
-- Business question: on-time performance per service, where on time means
-- within 30 minutes of the estimated arrival. Only services with enough calls
-- to mean something are listed.
--
-- Techniques: FILTER inside count, ratio, HAVING, RANK() over the ratio, and
-- a join across three tables to get from a call to its carrier.
-- ============================================================================
WITH service_calls AS (
    SELECT s.service_id,
           s.code                                     AS service_code,
           sl.name                                    AS carrier,
           count(*)                                   AS calls,
           count(*) FILTER (WHERE v.ata <= v.eta + interval '30 minutes') AS on_time_calls,
           round(avg(EXTRACT(epoch FROM (v.ata - v.eta)) / 60.0)::numeric, 1) AS avg_delay_min
      FROM vessel_visits v
      JOIN services s        ON s.service_id = v.service_id
      JOIN shipping_lines sl ON sl.line_id   = s.line_id
     WHERE v.ata IS NOT NULL
     GROUP BY s.service_id, s.code, sl.name
    HAVING count(*) >= 50
)
SELECT service_code,
       carrier,
       calls,
       on_time_calls,
       round(100.0 * on_time_calls / calls, 1) AS on_time_pct,
       avg_delay_min,
       rank() OVER (ORDER BY 1.0 * on_time_calls / calls DESC) AS punctuality_rank
  FROM service_calls
 ORDER BY on_time_pct DESC;
