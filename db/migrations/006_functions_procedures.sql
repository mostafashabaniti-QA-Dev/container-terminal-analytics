-- ============================================================================
-- 006_functions_procedures.sql
--
-- Reusable logic that belongs in the database rather than in every caller:
-- two scalar functions for metrics that are easy to get subtly wrong
-- (occupancy has to clip allocations to the reporting window) and one
-- procedure that does a real multi-statement transaction.
-- ============================================================================

BEGIN;

-- ---------------------------------------------------------------------------
-- TEU handled at a terminal inside a date range (inclusive).
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_teu_handled(
    p_terminal_id integer,
    p_from        date,
    p_to          date
) RETURNS numeric
LANGUAGE sql
STABLE
AS $$
    SELECT coalesce(sum(c.teu_factor), 0)::numeric(14,1)
      FROM container_moves m
      JOIN containers c    ON c.container_id = m.container_id
      JOIN vessel_visits v ON v.visit_id     = m.visit_id
     WHERE v.terminal_id = p_terminal_id
       AND m.move_type IN ('discharge','load')
       AND m.moved_at >= p_from::timestamptz
       AND m.moved_at <  (p_to + 1)::timestamptz;
$$;

COMMENT ON FUNCTION fn_teu_handled(integer, date, date) IS
    'Waterside TEU (discharge + load) at one terminal between two dates, both inclusive.';

-- ---------------------------------------------------------------------------
-- Berth occupancy as a percentage of wall-clock hours in the window.
-- Allocations are clipped to the window so a call that started before the
-- window does not inflate the result.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_berth_occupancy_pct(
    p_berth_id integer,
    p_from     date,
    p_to       date
) RETURNS numeric
LANGUAGE sql
STABLE
AS $$
    WITH win AS (
        SELECT p_from::timestamptz        AS from_ts,
               (p_to + 1)::timestamptz    AS to_ts
    ), occupied AS (
        SELECT sum(EXTRACT(epoch FROM (
                   least(coalesce(a.actual_end, a.planned_end), w.to_ts)
                 - greatest(coalesce(a.actual_start, a.planned_start), w.from_ts)
               )) / 3600.0) AS hours
          FROM berth_allocations a
          CROSS JOIN win w
         WHERE a.berth_id = p_berth_id
           AND coalesce(a.actual_start, a.planned_start) < w.to_ts
           AND coalesce(a.actual_end,   a.planned_end)   > w.from_ts
    )
    SELECT round(100.0 * coalesce(occupied.hours, 0)
                 / (24.0 * (p_to - p_from + 1)), 2)
      FROM occupied;
$$;

COMMENT ON FUNCTION fn_berth_occupancy_pct(integer, date, date) IS
    'Percentage of the wall-clock hours in the window that the berth was occupied, clipped to the window.';

-- ---------------------------------------------------------------------------
-- Dwell days for one box on one call: discharge move to the next gate-out.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_dwell_days(
    p_container_id integer,
    p_visit_id     bigint
) RETURNS numeric
LANGUAGE sql
STABLE
AS $$
    WITH d AS (
        SELECT min(moved_at) AS discharged_at
          FROM container_moves
         WHERE container_id = p_container_id
           AND visit_id     = p_visit_id
           AND move_type    = 'discharge'
    ), g AS (
        SELECT min(moved_at) AS gated_out_at
          FROM container_moves, d
         WHERE container_id = p_container_id
           AND visit_id     = p_visit_id
           AND move_type    = 'gate_out'
           AND moved_at > d.discharged_at
    )
    SELECT round(EXTRACT(epoch FROM (g.gated_out_at - d.discharged_at)) / 86400.0, 2)
      FROM d, g
     WHERE d.discharged_at IS NOT NULL AND g.gated_out_at IS NOT NULL;
$$;

COMMENT ON FUNCTION fn_dwell_days(integer, bigint) IS
    'Days between discharge and the next gate-out of the same box; null if either move is missing.';

-- ---------------------------------------------------------------------------
-- Invoice numbering for invoices raised by the procedure. Kept out of the
-- range used by the seeded invoices so the two never collide.
-- ---------------------------------------------------------------------------
CREATE SEQUENCE invoice_number_seq START WITH 900001;

-- ---------------------------------------------------------------------------
-- Raise one invoice for a customer's waterside handling in a period.
--
-- Everything happens in one transaction: the header, the lines derived from
-- the moves, and the total reported back to the caller. If there is nothing
-- to bill the procedure raises and rolls back rather than writing an empty
-- invoice.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_issue_invoice(
    p_customer_id  integer,
    p_period_start date,
    p_period_end   date,
    INOUT p_invoice_id bigint DEFAULT NULL
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_terms          smallint;
    v_due_on         date;
    v_issued_on      date := CURRENT_DATE;
    v_invoice_number varchar(16);
    v_lines          integer;
    v_total          numeric(14,2);
BEGIN
    IF p_period_end < p_period_start THEN
        RAISE EXCEPTION 'period end % is before period start %', p_period_end, p_period_start
              USING ERRCODE = '22007';
    END IF;

    SELECT credit_terms_days INTO v_terms
      FROM customers
     WHERE customer_id = p_customer_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'customer % does not exist', p_customer_id
              USING ERRCODE = '23503';
    END IF;

    v_due_on         := v_issued_on + v_terms;
    v_invoice_number := format('INV-%s-%s',
                               to_char(v_issued_on, 'YYYY'),
                               lpad(nextval('invoice_number_seq')::text, 6, '0'));

    INSERT INTO invoices (invoice_number, customer_id, issued_on, due_on, currency, status)
    VALUES (v_invoice_number, p_customer_id, v_issued_on, v_due_on, 'USD', 'issued')
    RETURNING invoice_id INTO p_invoice_id;

    WITH chargeable AS (
        SELECT ti.tariff_item_id,
               ti.charge_basis,
               ti.rate_usd,
               count(*)            AS move_count,
               sum(c.teu_factor)   AS teu
          FROM container_moves m
          JOIN containers c        ON c.container_id   = m.container_id
          JOIN bills_of_lading bl  ON bl.bl_id         = m.bl_id
          JOIN v_current_tariff ti ON ti.code = CASE m.move_type
                                       WHEN 'discharge' THEN 'THC_DIS'
                                       WHEN 'load'      THEN 'THC_LOAD'
                                       WHEN 'restow'    THEN 'RESTOW'
                                     END
         WHERE bl.consignee_id = p_customer_id
           AND m.move_type IN ('discharge','load','restow')
           AND m.moved_at >= p_period_start::timestamptz
           AND m.moved_at <  (p_period_end + 1)::timestamptz
         GROUP BY ti.tariff_item_id, ti.charge_basis, ti.rate_usd
    )
    INSERT INTO invoice_lines (invoice_id, tariff_item_id, description, quantity, unit_rate_usd)
    SELECT p_invoice_id,
           ti.tariff_item_id,
           format('%s %s..%s', ti.description, p_period_start, p_period_end),
           CASE ti.charge_basis WHEN 'per_teu' THEN ch.teu ELSE ch.move_count::numeric END,
           ti.rate_usd
      FROM chargeable ch
      JOIN tariff_items ti ON ti.tariff_item_id = ch.tariff_item_id;

    GET DIAGNOSTICS v_lines = ROW_COUNT;

    IF v_lines = 0 THEN
        RAISE EXCEPTION 'no chargeable moves for customer % between % and %',
                        p_customer_id, p_period_start, p_period_end
              USING ERRCODE = 'P0002';
    END IF;

    SELECT coalesce(sum(quantity * unit_rate_usd), 0)
      INTO v_total
      FROM invoice_lines
     WHERE invoice_id = p_invoice_id;

    RAISE NOTICE 'invoice % raised: % lines, total USD %', v_invoice_number, v_lines, v_total;
END;
$$;

COMMENT ON PROCEDURE sp_issue_invoice(integer, date, date, bigint) IS
    'Raise one invoice for a customer''s discharge/load/restow handling in an inclusive date range. Raises and rolls back when nothing is chargeable.';

COMMIT;
