-- ============================================================================
-- seeds/005_refresh_statistics.sql
--
-- Statistics and a sanity check. The planner needs these before any
-- EXPLAIN ANALYZE comparison means anything.
-- ============================================================================

SET TIME ZONE 'UTC';

ANALYZE countries;
ANALYZE ports;
ANALYZE terminals;
ANALYZE berths;
ANALYZE shipping_lines;
ANALYZE vessels;
ANALYZE services;
ANALYZE customer_groups;
ANALYZE customers;
ANALYZE commodities;
ANALYZE containers;
ANALYZE yard_blocks;
ANALYZE quay_cranes;
ANALYZE pilots;
ANALYZE vessel_visits;
ANALYZE berth_allocations;
ANALYZE crane_assignments;
ANALYZE pilot_assignments;
ANALYZE incidents;
ANALYZE bills_of_lading;
ANALYZE container_moves;
ANALYZE gate_transactions;
ANALYZE tariff_items;
ANALYZE invoices;
ANALYZE invoice_lines;
