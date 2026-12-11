-- ============================================================================
-- Q16  How old is the money we are owed?
--
-- Business question: an accounts-receivable ageing report over invoices that
-- are not settled, with each bucket's share of the total and a cumulative
-- share so the collections team can see how much of the exposure sits in the
-- worst bucket.
--
-- Techniques: CASE bucketing inside a CTE, aggregate with an ordering key,
-- cumulative window SUM, view-computed invoice totals.
-- ============================================================================
WITH open_invoices AS (
    SELECT status,
           days_past_due,
           invoice_total_usd
      FROM v_invoice_balances
     WHERE status IN ('issued', 'partially_paid', 'overdue')
), bucketed AS (
    SELECT CASE WHEN days_past_due = 0              THEN '1 current'
                WHEN days_past_due <= 30            THEN '2 1-30 days'
                WHEN days_past_due <= 60            THEN '3 31-60 days'
                WHEN days_past_due <= 90            THEN '4 61-90 days'
                ELSE                                     '5 90+ days'
           END                                              AS ageing_bucket,
           CASE WHEN days_past_due = 0              THEN 1
                WHEN days_past_due <= 30            THEN 2
                WHEN days_past_due <= 60            THEN 3
                WHEN days_past_due <= 90            THEN 4
                ELSE                                     5
           END                                              AS bucket_order,
           count(*)                                         AS invoices,
           sum(invoice_total_usd)                           AS amount_usd,
           round(avg(days_past_due)::numeric, 1)            AS avg_days_past_due
      FROM open_invoices
     GROUP BY 1, 2
)
SELECT ageing_bucket,
       invoices,
       amount_usd,
       avg_days_past_due,
       round(100.0 * amount_usd / sum(amount_usd) OVER (), 1)                          AS pct_of_exposure,
       round(100.0 * sum(amount_usd) OVER (ORDER BY bucket_order)
             / sum(amount_usd) OVER (), 1)                                             AS cumulative_pct
  FROM bucketed
 ORDER BY bucket_order;
