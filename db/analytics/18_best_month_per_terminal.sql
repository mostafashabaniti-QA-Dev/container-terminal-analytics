-- ============================================================================
-- Q18  What was each terminal's best month, and how far above its own average
--      was it?
--
-- Business question: the peak month per terminal, the peak volume and how
-- much headroom is left against the terminal's stated annual capacity. This
-- is the slide that justifies a capacity investment.
--
-- Techniques: rank inside a partition and filter to rank 1, plus a per-
-- terminal average window and a capacity ratio.
-- ============================================================================
WITH monthly AS (
    SELECT m.terminal_id,
           m.terminal_name,
           m.month_start,
           coalesce(m.teu, 0) AS teu
      FROM v_terminal_monthly_throughput m
     WHERE m.month_start < date '2026-12-01'
), ranked AS (
    SELECT monthly.*,
           rank() OVER (PARTITION BY terminal_id ORDER BY teu DESC)      AS month_rank,
           round(avg(teu) OVER (PARTITION BY terminal_id), 1)            AS terminal_avg_teu
      FROM monthly
)
SELECT r.terminal_name,
       r.month_start                                       AS best_month,
       r.teu                                               AS best_month_teu,
       r.terminal_avg_teu,
       round(r.teu - r.terminal_avg_teu, 1)                AS above_own_average,
       t.annual_capacity_teu,
       round(100.0 * r.teu / (t.annual_capacity_teu / 12.0), 1) AS pct_of_monthly_capacity
  FROM ranked r
  JOIN terminals t ON t.terminal_id = r.terminal_id
 WHERE r.month_rank = 1
 ORDER BY r.teu DESC;
