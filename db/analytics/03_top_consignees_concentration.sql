-- ============================================================================
-- Q03  Who are the ten biggest consignees, and how concentrated is the book?
--
-- Business question: the first half of 2026 ranked by TEU, with each
-- customer's share of the total and the cumulative share, which is the
-- number a commercial director looks at to judge customer concentration.
--
-- Techniques: multi-table join, RANK(), share of total with an empty OVER (),
-- running share with a cumulative window frame.
-- ============================================================================
WITH customer_teu AS (
    SELECT c.customer_id,
           c.name,
           sum(ct.teu_factor) AS teu,
           count(*)           AS moves
      FROM container_moves m
      JOIN bills_of_lading bl ON bl.bl_id        = m.bl_id
      JOIN customers c        ON c.customer_id   = bl.consignee_id
      JOIN containers ct      ON ct.container_id = m.container_id
     WHERE m.move_type IN ('discharge', 'load')
       AND m.moved_at >= timestamptz '2026-01-01 00:00:00+00'
       AND m.moved_at <  timestamptz '2026-07-01 00:00:00+00'
     GROUP BY c.customer_id, c.name
)
SELECT name,
       teu,
       moves,
       rank() OVER (ORDER BY teu DESC)                                            AS teu_rank,
       round(100.0 * teu / sum(teu) OVER (), 2)                                   AS pct_of_total_teu,
       round(100.0 * sum(teu) OVER (ORDER BY teu DESC
                                    ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)
             / sum(teu) OVER (), 2)                                               AS cumulative_pct
  FROM customer_teu
 ORDER BY teu DESC
 LIMIT 10;
