-- ============================================================================
-- Q19  How is the yard being used?
--
-- Business question: moves per yard block, each block's share of its
-- terminal's moves and its throughput per 100 TEU of nominal capacity. A
-- block running hot at low capacity is a candidate for re-planning.
--
-- Techniques: three-table join, aggregate inside a window function,
-- percentage-of-partition, ordering by a derived intensity.
-- ============================================================================
SELECT t.name                                                                     AS terminal,
       yb.code                                                                    AS block,
       yb.block_type,
       yb.capacity_teu,
       count(*)                                                                   AS moves,
       round(100.0 * count(*) / sum(count(*)) OVER (PARTITION BY t.terminal_id), 1) AS pct_of_terminal_moves,
       round(count(*)::numeric * 100 / yb.capacity_teu, 1)                        AS moves_per_100teu_capacity,
       rank() OVER (PARTITION BY t.terminal_id ORDER BY count(*) DESC)            AS busiest_rank
  FROM container_moves m
  JOIN yard_blocks yb ON yb.block_id    = m.block_id
  JOIN terminals t    ON t.terminal_id  = yb.terminal_id
 GROUP BY t.terminal_id, t.name, yb.block_id, yb.code, yb.block_type, yb.capacity_teu
 ORDER BY terminal, busiest_rank;
