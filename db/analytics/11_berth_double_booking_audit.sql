-- ============================================================================
-- Q11  Are we promising the same berth to two ships at the same time?
--
-- Business question: a planning audit. Two allocations on the same berth whose
-- actual (or planned, when the call has not finished) windows overlap are a
-- double booking and will show up as a delayed sailing.
--
-- Techniques: self-join with the interval-overlap predicate, least/greatest
-- to measure the overlap, aggregate with HAVING, join back to the berth and
-- terminal masters for a readable report.
-- ============================================================================
WITH windows AS (
    SELECT allocation_id,
           berth_id,
           visit_id,
           coalesce(actual_start, planned_start) AS start_ts,
           coalesce(actual_end,   planned_end)   AS end_ts
      FROM berth_allocations
), conflicts AS (
    SELECT a1.berth_id,
           a1.visit_id AS visit_a,
           a2.visit_id AS visit_b,
           a1.start_ts,
           a2.start_ts AS other_start_ts,
           EXTRACT(epoch FROM (least(a1.end_ts, a2.end_ts)
                             - greatest(a1.start_ts, a2.start_ts))) / 3600.0 AS overlap_hours
      FROM windows a1
      JOIN windows a2
        ON a2.berth_id      = a1.berth_id
       AND a2.allocation_id > a1.allocation_id
       AND a2.start_ts      < a1.end_ts
       AND a2.end_ts        > a1.start_ts
)
SELECT t.name                                        AS terminal,
       b.code                                        AS berth,
       count(*)                                      AS overlapping_pairs,
       round(sum(c.overlap_hours)::numeric, 1)       AS total_overlap_hours,
       round(max(c.overlap_hours)::numeric, 1)       AS worst_overlap_hours
  FROM conflicts c
  JOIN berths b    ON b.berth_id    = c.berth_id
  JOIN terminals t ON t.terminal_id = b.terminal_id
 GROUP BY t.name, b.code
HAVING count(*) > 0
 ORDER BY overlapping_pairs DESC, total_overlap_hours DESC;
