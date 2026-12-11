-- ============================================================================
-- Q13  Who is carrying the pilot roster, and is the load spread fairly?
--
-- Business question: the three busiest pilots in each month, their hours on
-- board and their share of that month's movements. A pilot who is on every
-- third job is a fatigue risk, not a hero.
--
-- Techniques: two-level aggregation, ROW_NUMBER() PARTITION BY month,
-- share of a partitioned total, filter on the row number.
-- ============================================================================
WITH per_pilot AS (
    SELECT date_trunc('month', boarded_at)::date                                       AS month,
           pilot_id,
           count(*)                                                                    AS assignments,
           round(sum(EXTRACT(epoch FROM (disembarked_at - boarded_at)) / 3600.0)::numeric, 1) AS hours_on_board
      FROM pilot_assignments
     GROUP BY 1, 2
), ranked AS (
    SELECT p.*,
           row_number() OVER (PARTITION BY month ORDER BY assignments DESC, hours_on_board DESC) AS rn,
           sum(assignments) OVER (PARTITION BY month)                                            AS month_assignments
      FROM per_pilot p
)
SELECT r.month,
       pl.full_name,
       pl.grade,
       r.assignments,
       r.hours_on_board,
       round(100.0 * r.assignments / r.month_assignments, 1) AS pct_of_month_assignments
  FROM ranked r
  JOIN pilots pl ON pl.pilot_id = r.pilot_id
 WHERE r.rn <= 3
 ORDER BY r.month, r.assignments DESC;
