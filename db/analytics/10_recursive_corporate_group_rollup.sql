-- ============================================================================
-- Q10  How much of our volume sits under each corporate group, once every
--      sub-group and trading unit is rolled up to its ultimate parent?
--
-- Business question: the customer table holds a three-level hierarchy
-- (holding group -> sub-group -> trading unit). Volume is booked against the
-- leaf customer, so the rollup needs a recursive walk.
--
-- Techniques: WITH RECURSIVE, depth tracking, self-join to children, then a
-- fact join on the leaves and a share-of-total window.
-- ============================================================================
WITH RECURSIVE tree AS (
    -- anchor: the top-level holding groups
    SELECT g.group_id,
           g.name  AS root_name,
           g.group_id AS root_id,
           0       AS depth
      FROM customer_groups g
     WHERE g.parent_group_id IS NULL
    UNION ALL
    -- recursive step: every child of a group already in the tree
    SELECT g.group_id,
           t.root_name,
           t.root_id,
           t.depth + 1
      FROM customer_groups g
      JOIN tree t ON g.parent_group_id = t.group_id
), grouped_customers AS (
    SELECT t.root_id,
           t.root_name,
           t.depth,
           c.customer_id
      FROM tree t
      JOIN customers c ON c.group_id = t.group_id
), volume AS (
    SELECT gc.root_id,
           gc.root_name,
           count(DISTINCT gc.customer_id)      AS customers,
           max(gc.depth)                       AS max_hierarchy_depth,
           sum(ct.teu_factor)                  AS teu,
           count(*)                            AS cargo_moves
      FROM grouped_customers gc
      JOIN bills_of_lading bl ON bl.consignee_id = gc.customer_id
      JOIN container_moves m  ON m.bl_id = bl.bl_id
                             AND m.move_type IN ('discharge', 'load')
      JOIN containers ct      ON ct.container_id = m.container_id
     GROUP BY gc.root_id, gc.root_name
)
SELECT root_name,
       customers,
       max_hierarchy_depth,
       teu,
       cargo_moves,
       round(100.0 * teu / sum(teu) OVER (), 2) AS pct_of_grouped_teu
  FROM volume
 ORDER BY teu DESC;
