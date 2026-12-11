-- ============================================================================
-- Q15  What does each carrier actually move, split by box type?
--
-- Business question: a pivot of cargo moves by carrier and container category,
-- with the reefer share called out, because reefer cargo pays a different
-- tariff and needs plug capacity reserved.
--
-- Techniques: conditional aggregation with FILTER, ratio per row, ordering on
-- a derived total.
-- ============================================================================
SELECT sl.name                                                                     AS carrier,
       sl.alliance,
       count(*)                                                                    AS cargo_moves,
       count(*) FILTER (WHERE ct.container_category = 'dry')                        AS dry_moves,
       count(*) FILTER (WHERE ct.container_category = 'reefer')                     AS reefer_moves,
       count(*) FILTER (WHERE ct.container_category IN ('open_top','flat_rack'))    AS special_moves,
       count(*) FILTER (WHERE ct.container_category = 'tank')                       AS tank_moves,
       round(100.0 * count(*) FILTER (WHERE ct.container_category = 'reefer')
             / count(*), 2)                                                        AS reefer_share_pct,
       round(sum(ct.teu_factor), 0)                                                AS teu
  FROM container_moves m
  JOIN containers ct     ON ct.container_id = m.container_id
  JOIN vessel_visits v   ON v.visit_id      = m.visit_id
  JOIN vessels ve        ON ve.vessel_id    = v.vessel_id
  JOIN shipping_lines sl ON sl.line_id      = ve.line_id
 WHERE m.move_type IN ('discharge', 'load')
 GROUP BY sl.name, sl.alliance
 ORDER BY teu DESC;
