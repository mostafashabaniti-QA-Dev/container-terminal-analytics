-- ============================================================================
-- Q09  What does the daily work rate look like once the weekend noise is
--      smoothed out?
--
-- Business question: daily cargo moves with a 7-day moving average, over a
-- full quarter. The gap-filled calendar matters: a day with no moves is a
-- zero, not a missing row, and a ROWS frame over a sparse series would
-- silently stretch the average across more than seven days.
--
-- Techniques: generate_series calendar, LEFT JOIN to fill gaps,
-- window AVG over a ROWS BETWEEN 6 PRECEDING frame.
-- ============================================================================
WITH days AS (
    SELECT gs::date AS day
      FROM generate_series(date '2026-01-01', date '2026-03-31', interval '1 day') AS gs
), daily AS (
    SELECT m.moved_at::date AS day,
           count(*)         AS moves,
           sum(ct.teu_factor) AS teu
      FROM container_moves m
      JOIN containers ct ON ct.container_id = m.container_id
     WHERE m.move_type IN ('discharge', 'load')
       AND m.moved_at >= timestamptz '2026-01-01 00:00:00+00'
       AND m.moved_at <  timestamptz '2026-04-01 00:00:00+00'
     GROUP BY 1
)
SELECT d.day,
       coalesce(dl.moves, 0)                                                          AS cargo_moves,
       coalesce(dl.teu, 0)                                                            AS teu,
       round(avg(coalesce(dl.moves, 0)) OVER (ORDER BY d.day
               ROWS BETWEEN 6 PRECEDING AND CURRENT ROW)::numeric, 1)                 AS moving_avg_7d
  FROM days d
  LEFT JOIN daily dl ON dl.day = d.day
 ORDER BY d.day;
