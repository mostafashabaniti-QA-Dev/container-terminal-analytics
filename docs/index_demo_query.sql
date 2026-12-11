-- ============================================================================
-- The selective lookup used by scripts/explain_compare.sh.
--
-- A planner asks for one terminal's discharge moves in one month. This is the
-- shape of query the index is there for: a narrow slice of a 2.4 million row
-- table. Without container_moves_moved_at_idx the planner has no choice but to
-- scan the whole table.
-- ============================================================================
SELECT count(*)                     AS discharge_moves,
       sum(ct.teu_factor)           AS teu,
       count(DISTINCT m.visit_id)   AS calls
  FROM container_moves m
  JOIN containers ct   ON ct.container_id = m.container_id
  JOIN vessel_visits v ON v.visit_id      = m.visit_id
 WHERE v.terminal_id = 6
   AND m.move_type = 'discharge'
   AND m.moved_at >= timestamptz '2026-06-01 00:00:00+00'
   AND m.moved_at <  timestamptz '2026-07-01 00:00:00+00';
