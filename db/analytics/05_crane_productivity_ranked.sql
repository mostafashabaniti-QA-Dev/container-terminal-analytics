-- ============================================================================
-- Q05  Which cranes actually earn their keep?
--
-- Business question: moves per crane-hour for every ship-to-shore crane, with
-- each crane ranked inside its own terminal, so a crane that looks good only
-- because its terminal is busy does not hide a real productivity gap.
--
-- Techniques: a time-window join (move falls inside the assignment), two
-- aggregate CTEs, division with nullif, RANK() PARTITION BY.
-- ============================================================================
WITH moves_per_crane AS (
    SELECT ca.crane_id,
           count(*) AS moves
      FROM container_moves m
      JOIN crane_assignments ca
        ON ca.crane_id  = m.crane_id
       AND m.moved_at  >= ca.started_at
       AND m.moved_at  <  ca.ended_at
     WHERE m.move_type IN ('discharge', 'load', 'restow')
     GROUP BY ca.crane_id
), hours_per_crane AS (
    SELECT crane_id,
           sum(EXTRACT(epoch FROM (ended_at - started_at)) / 3600.0) AS crane_hours
      FROM crane_assignments
     GROUP BY crane_id
)
SELECT t.name                                                            AS terminal,
       q.code                                                            AS crane,
       q.crane_type,
       q.max_lift_tonnes,
       mp.moves,
       round(hp.crane_hours::numeric, 1)                                 AS crane_hours,
       round(mp.moves / nullif(hp.crane_hours, 0), 2)                    AS moves_per_crane_hour,
       rank() OVER (PARTITION BY t.terminal_id
                    ORDER BY mp.moves / nullif(hp.crane_hours, 0) DESC)  AS rank_in_terminal
  FROM moves_per_crane mp
  JOIN hours_per_crane hp ON hp.crane_id = mp.crane_id
  JOIN quay_cranes q      ON q.crane_id  = mp.crane_id
  JOIN terminals t        ON t.terminal_id = q.terminal_id
 ORDER BY terminal, rank_in_terminal;
