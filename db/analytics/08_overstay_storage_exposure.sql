-- ============================================================================
-- Q08  Where is our storage revenue coming from, and who is at risk of a
--      demurrage argument?
--
-- Business question: boxes that have sat past the 14 free days, grouped by
-- consignee, priced at the current storage tariff. This is the list the
-- commercial team works through before a customer disputes an invoice.
--
-- Techniques: view + fact join, filter inside a CTE, aggregate with HAVING,
-- tariff lookup from v_current_tariff instead of a hard-coded rate,
-- RANK() for the exposure league table.
-- ============================================================================
WITH overstayed AS (
    SELECT bl.consignee_id,
           d.dwell_days,
           d.dwell_days - 14 AS chargeable_days
      FROM v_container_dwell d
      JOIN container_moves m
        ON m.container_id = d.container_id
       AND m.visit_id     = d.visit_id
       AND m.move_type    = 'discharge'
      JOIN bills_of_lading bl ON bl.bl_id = m.bl_id
     WHERE d.dwell_days > 14
)
SELECT c.name                                                                        AS consignee,
       count(*)                                                                      AS overstayed_boxes,
       round(avg(o.dwell_days)::numeric, 1)                                          AS avg_dwell_days,
       round(sum(o.chargeable_days)::numeric, 0)                                     AS chargeable_days,
       round(sum(o.chargeable_days) * (SELECT rate_usd FROM v_current_tariff
                                        WHERE code = 'STORAGE'), 2)                   AS est_storage_usd,
       rank() OVER (ORDER BY count(*) DESC)                                          AS exposure_rank
  FROM overstayed o
  JOIN customers c ON c.customer_id = o.consignee_id
 GROUP BY c.name
HAVING count(*) >= 100
 ORDER BY overstayed_boxes DESC
 LIMIT 15;
