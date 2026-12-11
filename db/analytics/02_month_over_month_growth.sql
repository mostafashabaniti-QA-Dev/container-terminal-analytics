-- ============================================================================
-- Q02  Which terminals are growing and which are sliding?
--
-- Business question: month-over-month change in TEU per terminal, so a
-- commercial review can see who is winning volume and who is losing it.
--
-- Techniques: LAG() over a partitioned window, null-safe percentage change,
-- filtering out the first month of each series (no previous value).
-- ============================================================================
WITH monthly AS (
    SELECT month_start,
           terminal_name,
           coalesce(teu, 0) AS teu
      FROM v_terminal_monthly_throughput
     WHERE month_start < date '2026-12-01'
), with_prev AS (
    SELECT month_start,
           terminal_name,
           teu,
           lag(teu) OVER (PARTITION BY terminal_name ORDER BY month_start) AS prev_teu
      FROM monthly
)
SELECT month_start,
       terminal_name,
       prev_teu,
       teu,
       teu - prev_teu                                                   AS teu_change,
       round(100.0 * (teu - prev_teu) / nullif(prev_teu, 0), 1)         AS pct_change
  FROM with_prev
 WHERE prev_teu IS NOT NULL
 ORDER BY month_start DESC, pct_change DESC NULLS LAST;
