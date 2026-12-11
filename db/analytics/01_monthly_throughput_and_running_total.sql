-- ============================================================================
-- Q01  How much did each terminal handle each month, and how is the year
--      tracking against the run rate?
--
-- Business question: monthly TEU per terminal with a year-to-date running
-- total and the terminal's share of that month's throughput across the port.
--
-- Techniques: CTE, window SUM with PARTITION BY, running total with an
-- ORDER BY window frame, ratio-to-total.
-- ============================================================================
WITH monthly AS (
    SELECT month_start,
           terminal_id,
           terminal_name,
           coalesce(teu, 0) AS teu,
           cargo_moves,
           visits_served
      FROM v_terminal_monthly_throughput
     WHERE month_start < date '2026-12-01'   -- complete months only
)
SELECT month_start,
       terminal_name,
       teu,
       cargo_moves,
       visits_served,
       sum(teu) OVER (PARTITION BY terminal_id ORDER BY month_start)                     AS running_teu,
       round(100.0 * teu / nullif(sum(teu) OVER (PARTITION BY month_start), 0), 1)       AS pct_of_month_teu
  FROM monthly
 ORDER BY month_start, teu DESC;
