-- ============================================================================
-- Q17  Which berths are the bottleneck in the first half of 2026?
--
-- Business question: berth occupancy for every berth, ranked inside its
-- terminal and compared with the terminal average. A berth well above its
-- terminal average is where the next crane or the next window should go.
--
-- Techniques: the fn_berth_occupancy_pct() function called per berth,
-- RANK() and AVG() as window functions over a partition, difference from a
-- partitioned average.
-- ============================================================================
WITH occupancy AS (
    SELECT b.berth_id,
           b.code                                AS berth_code,
           b.length_m,
           b.max_draft_m,
           t.terminal_id,
           t.name                                AS terminal,
           fn_berth_occupancy_pct(b.berth_id, date '2026-01-01', date '2026-06-30') AS occupancy_pct
      FROM berths b
      JOIN terminals t ON t.terminal_id = b.terminal_id
)
SELECT terminal,
       berth_code,
       length_m,
       max_draft_m,
       occupancy_pct,
       rank() OVER (PARTITION BY terminal_id ORDER BY occupancy_pct DESC)          AS rank_in_terminal,
       round(avg(occupancy_pct) OVER (PARTITION BY terminal_id), 2)                AS terminal_avg_pct,
       round(occupancy_pct - avg(occupancy_pct) OVER (PARTITION BY terminal_id), 2) AS vs_terminal_avg
  FROM occupancy
 ORDER BY terminal, rank_in_terminal;
