-- ============================================================================
-- Q07  How long do import boxes sit in each yard, by box type?
--
-- Business question: average and 90th-percentile dwell per terminal and
-- container category, over combinations with enough volume to be worth
-- reading. Reefers dwell shortest (they cost money plugged in), empties
-- dwell longest.
--
-- Techniques: view reuse, two-dimensional GROUP BY, percentile_cont,
-- HAVING to drop thin combinations.
-- ============================================================================
SELECT t.name                                                                    AS terminal,
       d.container_category,
       count(*)                                                                  AS boxes,
       round(avg(d.dwell_days)::numeric, 2)                                       AS avg_dwell_days,
       round(percentile_cont(0.5) WITHIN GROUP (ORDER BY d.dwell_days)::numeric, 2) AS median_dwell_days,
       round(percentile_cont(0.9) WITHIN GROUP (ORDER BY d.dwell_days)::numeric, 2) AS p90_dwell_days,
       round(max(d.dwell_days), 2)                                                AS longest_dwell_days
  FROM v_container_dwell d
  JOIN terminals t ON t.terminal_id = d.terminal_id
 GROUP BY t.name, d.container_category
HAVING count(*) >= 200
 ORDER BY t.name, avg_dwell_days DESC;
