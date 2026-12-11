-- ============================================================================
-- seeds/004_commercial.sql
--
-- Invoices and their lines. One invoice per customer per month where that
-- customer had chargeable handling, billed from the tariff in force on the
-- day of the move, so the 2026 rate revision shows up in the totals.
-- ============================================================================

SET TIME ZONE 'UTC';
BEGIN;

INSERT INTO invoices (invoice_number, customer_id, visit_id, issued_on, due_on, currency, status)
WITH pairs AS (
    SELECT bl.consignee_id                             AS customer_id,
           date_trunc('month', m.moved_at)::date       AS month_start
      FROM container_moves m
      JOIN bills_of_lading bl ON bl.bl_id = m.bl_id
     WHERE m.move_type IN ('discharge','load','restow')
     GROUP BY 1, 2
), picked AS (
    SELECT p.customer_id,
           p.month_start,
           row_number() OVER (PARTITION BY extract(year FROM p.month_start)
                              ORDER BY p.customer_id, p.month_start) AS seq
      FROM pairs p
     WHERE seed.rnd('inv-' || p.customer_id || '-' || p.month_start) < 0.35
)
SELECT 'INV-' || to_char(pk.month_start, 'YYYY') || '-' || lpad(pk.seq::text, 6, '0'),
       pk.customer_id,
       NULL,
       pk.month_start + 3,
       pk.month_start + 3 + c.credit_terms_days,
       'USD',
       CASE
           WHEN pk.month_start + 3 + c.credit_terms_days < CURRENT_DATE - 60 THEN 'paid'
           WHEN pk.month_start + 3 + c.credit_terms_days < CURRENT_DATE - 15
                THEN CASE WHEN seed.rnd('inv-st-' || pk.customer_id || pk.month_start) < 0.8
                          THEN 'paid' ELSE 'overdue' END
           WHEN pk.month_start + 3 + c.credit_terms_days < CURRENT_DATE THEN 'overdue'
           ELSE 'issued'
       END
  FROM picked pk
  JOIN customers c ON c.customer_id = pk.customer_id;

INSERT INTO invoice_lines (invoice_id, tariff_item_id, description, quantity, unit_rate_usd)
SELECT i.invoice_id,
       ti.tariff_item_id,
       ti.description || ' ' || to_char(date_trunc('month', i.issued_on - interval '3 days'), 'YYYY-MM'),
       CASE ti.charge_basis WHEN 'per_teu' THEN sum(c.teu_factor) ELSE count(*)::numeric END,
       ti.rate_usd
  FROM invoices i
  JOIN bills_of_lading bl   ON bl.consignee_id = i.customer_id
  JOIN container_moves m    ON m.bl_id = bl.bl_id
                           AND m.move_type IN ('discharge','load','restow')
  JOIN containers c         ON c.container_id = m.container_id
  JOIN tariff_items ti      ON ti.code = CASE m.move_type
                                  WHEN 'discharge' THEN 'THC_DIS'
                                  WHEN 'load'      THEN 'THC_LOAD'
                                  ELSE 'RESTOW'
                                END
                           AND m.moved_at >= ti.effective_from
                           AND (ti.effective_to IS NULL OR m.moved_at < ti.effective_to)
 WHERE m.moved_at >= date_trunc('month', i.issued_on - interval '3 days')
   AND m.moved_at <  date_trunc('month', i.issued_on - interval '3 days') + interval '1 month'
 GROUP BY i.invoice_id, ti.tariff_item_id, ti.description, ti.charge_basis, ti.rate_usd, i.issued_on;

COMMIT;
