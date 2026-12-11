-- ============================================================================
-- 004_analytics_indexes.sql
--
-- Indexes that exist for the reporting workload, not for the OLTP paths.
-- The primary-key and unique indexes created with the tables already cover
-- lookups by id; these cover the access patterns the analytical queries in
-- db/analytics actually use.
--
-- scripts/explain_compare.sh drops the three indexes marked [DEMO], reruns the
-- two comparison queries without them, and then re-applies this file. Every
-- statement is written IF NOT EXISTS so re-applying it is a no-op for the
-- indexes that are still in place.
-- ============================================================================

BEGIN;

-- Waterside vs landside moves for one call, and the visit -> moves join.
CREATE INDEX IF NOT EXISTS container_moves_visit_type_idx
    ON container_moves (visit_id, move_type);

-- [DEMO] Range scans by time: monthly throughput, rolling windows, period billing.
CREATE INDEX IF NOT EXISTS container_moves_moved_at_idx
    ON container_moves (moved_at) INCLUDE (visit_id, container_id, move_type, crane_id);

-- [DEMO] Dwell: pair a discharge with the later gate_out of the same box.
CREATE INDEX IF NOT EXISTS container_moves_container_type_time_idx
    ON container_moves (container_id, move_type, moved_at);

-- [DEMO] Visits by terminal and month; also used by the ranking queries.
CREATE INDEX IF NOT EXISTS vessel_visits_terminal_ata_idx
    ON vessel_visits (terminal_id, ata DESC) WHERE ata IS NOT NULL;

CREATE INDEX IF NOT EXISTS vessel_visits_ata_idx
    ON vessel_visits (ata) WHERE ata IS NOT NULL;

CREATE INDEX IF NOT EXISTS berth_allocations_berth_time_idx
    ON berth_allocations (berth_id, planned_start, planned_end);

CREATE INDEX IF NOT EXISTS berth_allocations_visit_idx
    ON berth_allocations (visit_id);

CREATE INDEX IF NOT EXISTS crane_assignments_allocation_idx
    ON crane_assignments (allocation_id);

-- Crane productivity joins a move to the assignment window it fell in.
CREATE INDEX IF NOT EXISTS crane_assignments_crane_time_idx
    ON crane_assignments (crane_id, started_at, ended_at);

CREATE INDEX IF NOT EXISTS pilot_assignments_visit_idx
    ON pilot_assignments (visit_id);

CREATE INDEX IF NOT EXISTS incidents_visit_idx
    ON incidents (visit_id);

CREATE INDEX IF NOT EXISTS bills_of_lading_consignee_idx
    ON bills_of_lading (consignee_id, visit_id);

CREATE INDEX IF NOT EXISTS bills_of_lading_shipper_idx
    ON bills_of_lading (shipper_id);

CREATE INDEX IF NOT EXISTS container_moves_bl_idx
    ON container_moves (bl_id) WHERE bl_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS gate_transactions_container_time_idx
    ON gate_transactions (container_id, occurred_at);

CREATE INDEX IF NOT EXISTS invoices_customer_issued_idx
    ON invoices (customer_id, issued_on DESC);

CREATE INDEX IF NOT EXISTS invoice_lines_invoice_idx
    ON invoice_lines (invoice_id);

-- Customer hierarchy walks are shallow but frequent.
CREATE INDEX IF NOT EXISTS customers_group_idx
    ON customers (group_id) WHERE group_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS customer_groups_parent_idx
    ON customer_groups (parent_group_id) WHERE parent_group_id IS NOT NULL;

COMMIT;
