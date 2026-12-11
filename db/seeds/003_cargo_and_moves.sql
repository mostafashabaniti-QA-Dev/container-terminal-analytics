-- ============================================================================
-- seeds/003_cargo_and_moves.sql
--
-- Commercial documents (bills of lading), the container move fact table and
-- gate transactions.
--
-- Moves are generated from each completed call: the discharge sequence runs
-- from 5% to 50% of the time the ship spent alongside, restows sit in the
-- middle of the call, and the load sequence runs from 60% to 95%. Landside
-- moves are derived from those waterside moves, so a box is always gated in
-- before it is loaded and gated out after it is discharged.
-- ============================================================================

SET TIME ZONE 'UTC';
BEGIN;

-- ---------------------------------------------------------------------------
-- Bills of lading: 4-12 per call, each with its own shipper, consignee and
-- commodity, loaded at a port elsewhere on the rotation.
-- ---------------------------------------------------------------------------
INSERT INTO bills_of_lading (bl_number, visit_id, shipper_id, consignee_id, commodity_id,
                             load_port_id, freight_terms, declared_value_usd, issued_on)
WITH ctx AS (
    SELECT (SELECT array_agg(customer_id ORDER BY customer_id) FROM customers)               AS custs,
           (SELECT array_agg(commodity_id ORDER BY commodity_id) FROM commodities)           AS comms,
           (SELECT array_agg(port_id ORDER BY port_id) FROM ports WHERE NOT is_home_port)    AS load_ports
), gen AS (
    SELECT row_number() OVER (ORDER BY v.visit_id, g.n) AS seq,
           v.visit_id,
           v.ata,
           ctx.custs AS custs,
           ctx.comms[1 + ((v.visit_id * 17 + g.n) * 4099) % array_length(ctx.comms, 1)]      AS commodity_id,
           ctx.load_ports[1 + ((v.visit_id * 29 + g.n) * 3571) % array_length(ctx.load_ports, 1)] AS load_port_id,
           -- volume follows a power law: a small book of accounts carries most of the cargo
           ctx.custs[1 + floor(power(seed.rnd('bl-con-' || v.visit_id || '-' || g.n), 3)
                               * (array_length(ctx.custs, 1) - 1))::int]                    AS consignee_id,
           ctx.custs[1 + floor(power(seed.rnd('bl-shi-' || v.visit_id || '-' || g.n), 2.2)
                               * (array_length(ctx.custs, 1) - 1))::int]                    AS shipper_id
      FROM vessel_visits v
      CROSS JOIN ctx
      CROSS JOIN LATERAL (SELECT seed.rnd_int('blcnt-' || v.visit_id, 4, 12) AS n) c
      CROSS JOIN LATERAL generate_series(1, c.n) AS g(n)
     WHERE v.status = 'completed'
)
SELECT 'BLA' || lpad(seq::text, 9, '0'),
       visit_id,
       -- a shipper and a consignee are never the same party
       CASE WHEN shipper_id = consignee_id
            THEN custs[1 + (shipper_id % array_length(custs, 1))]
            ELSE shipper_id END,
       consignee_id,
       commodity_id,
       load_port_id,
       CASE WHEN seed.rnd('bl-ft-' || seq) < 0.55 THEN 'prepaid' ELSE 'collect' END,
       round(seed.rnd_num('bl-val-' || seq, 4500, 2400000, 2), 2),
       (ata - interval '3 days')::date
  FROM gen;

-- ---------------------------------------------------------------------------
-- Context tables used by the move generators.
-- ---------------------------------------------------------------------------
CREATE TEMP TABLE ctx_blocks ON COMMIT DROP AS
SELECT terminal_id,
       array_agg(block_id ORDER BY block_id) FILTER (WHERE block_type = 'import') AS import_blocks,
       array_agg(block_id ORDER BY block_id) FILTER (WHERE block_type = 'export') AS export_blocks
  FROM yard_blocks
 GROUP BY terminal_id;

CREATE TEMP TABLE ctx_cranes ON COMMIT DROP AS
SELECT terminal_id, array_agg(crane_id ORDER BY crane_id) AS sts_cranes
  FROM quay_cranes
 WHERE crane_type = 'ship_to_shore'
 GROUP BY terminal_id;

CREATE TEMP TABLE ctx_bls ON COMMIT DROP AS
SELECT visit_id, array_agg(bl_id ORDER BY bl_id) AS bls
  FROM bills_of_lading
 GROUP BY visit_id;

CREATE TEMP TABLE ctx_boxes ON COMMIT DROP AS
SELECT array_agg(container_id ORDER BY container_id) AS ids, count(*) AS n FROM containers;

-- ---------------------------------------------------------------------------
-- Discharge: waterside, 5%-50% of the time alongside.
-- ---------------------------------------------------------------------------
INSERT INTO container_moves (visit_id, container_id, bl_id, block_id, crane_id, move_type, moved_at)
SELECT v.visit_id,
       box.ids[1 + (((v.visit_id * 37 + g.n) * 7919) % box.n)],
       vb.bls[1 + (((v.visit_id * 31 + g.n) * 7919) % array_length(vb.bls, 1))],
       cb.import_blocks[1 + (((v.visit_id * 17 + g.n) * 7919) % array_length(cb.import_blocks, 1))],
       cc.sts_cranes[1 + (((v.visit_id * 13 + g.n) * 7919) % array_length(cc.sts_cranes, 1))],
       'discharge',
       v.ata + (v.atd - v.ata) * (0.05 + 0.45 * g.n / c.n::numeric)
  FROM vessel_visits v
  JOIN ctx_blocks  cb ON cb.terminal_id = v.terminal_id
  JOIN ctx_cranes  cc ON cc.terminal_id = v.terminal_id
  JOIN ctx_bls     vb ON vb.visit_id    = v.visit_id
  CROSS JOIN ctx_boxes box
  CROSS JOIN LATERAL (SELECT seed.rnd_int('dis-' || v.visit_id, 100, 400) AS n) c
  CROSS JOIN LATERAL generate_series(1, c.n) AS g(n)
 WHERE v.status = 'completed';

-- ---------------------------------------------------------------------------
-- Restows: boxes handled on board, middle of the call.
-- ---------------------------------------------------------------------------
INSERT INTO container_moves (visit_id, container_id, bl_id, block_id, crane_id, move_type, moved_at)
SELECT v.visit_id,
       box.ids[1 + (((v.visit_id * 41 + g.n) * 7919) % box.n)],
       vb.bls[1 + (((v.visit_id * 43 + g.n) * 7919) % array_length(vb.bls, 1))],
       NULL,
       cc.sts_cranes[1 + (((v.visit_id * 47 + g.n) * 7919) % array_length(cc.sts_cranes, 1))],
       'restow',
       v.ata + (v.atd - v.ata) * (0.50 + 0.10 * g.n / greatest(c.n, 1)::numeric)
  FROM vessel_visits v
  JOIN ctx_cranes cc ON cc.terminal_id = v.terminal_id
  JOIN ctx_bls    vb ON vb.visit_id    = v.visit_id
  CROSS JOIN ctx_boxes box
  CROSS JOIN LATERAL (SELECT seed.rnd_int('res-' || v.visit_id, 0, 15) AS n) c
  CROSS JOIN LATERAL generate_series(1, c.n) AS g(n)
 WHERE v.status = 'completed';

-- ---------------------------------------------------------------------------
-- Load: waterside, 60%-95% of the time alongside.
-- ---------------------------------------------------------------------------
INSERT INTO container_moves (visit_id, container_id, bl_id, block_id, crane_id, move_type, moved_at)
SELECT v.visit_id,
       box.ids[1 + (((v.visit_id * 59 + g.n) * 6151) % box.n)],
       vb.bls[1 + (((v.visit_id * 61 + g.n) * 6151) % array_length(vb.bls, 1))],
       cb.export_blocks[1 + (((v.visit_id * 67 + g.n) * 6151) % array_length(cb.export_blocks, 1))],
       cc.sts_cranes[1 + (((v.visit_id * 71 + g.n) * 6151) % array_length(cc.sts_cranes, 1))],
       'load',
       v.ata + (v.atd - v.ata) * (0.60 + 0.35 * g.n / c.n::numeric)
  FROM vessel_visits v
  JOIN ctx_blocks cb ON cb.terminal_id = v.terminal_id
  JOIN ctx_cranes cc ON cc.terminal_id = v.terminal_id
  JOIN ctx_bls    vb ON vb.visit_id    = v.visit_id
  CROSS JOIN ctx_boxes box
  CROSS JOIN LATERAL (SELECT seed.rnd_int('loa-' || v.visit_id, 80, 350) AS n) c
  CROSS JOIN LATERAL generate_series(1, c.n) AS g(n)
 WHERE v.status = 'completed';

-- ---------------------------------------------------------------------------
-- Landside: gate out for 55% of discharged import boxes, gate in for 50% of
-- the boxes that are loaded. Anything that would land after the data cutoff
-- is left out - those boxes are simply still in the yard.
-- ---------------------------------------------------------------------------
INSERT INTO container_moves (visit_id, container_id, bl_id, block_id, crane_id, move_type, moved_at)
SELECT m.visit_id, m.container_id, NULL, m.block_id, NULL, 'gate_out',
       m.moved_at + (2 + seed.rnd('go-dwell-' || m.move_id) * 26) * interval '1 day'
  FROM container_moves m
 WHERE m.move_type = 'discharge'
   AND seed.rnd('go-yes-' || m.move_id) < 0.55
   AND m.moved_at + (2 + seed.rnd('go-dwell-' || m.move_id) * 26) * interval '1 day'
       <= timestamptz '2026-11-30 00:00:00+00';

INSERT INTO container_moves (visit_id, container_id, bl_id, block_id, crane_id, move_type, moved_at)
SELECT m.visit_id, m.container_id, NULL, m.block_id, NULL, 'gate_in',
       m.moved_at - (2 + seed.rnd('gi-dwell-' || m.move_id) * 20) * interval '1 day'
  FROM container_moves m
 WHERE m.move_type = 'load'
   AND seed.rnd('gi-yes-' || m.move_id) < 0.50
   AND m.moved_at - (2 + seed.rnd('gi-dwell-' || m.move_id) * 20) * interval '1 day'
       >= timestamptz '2025-01-01 00:00:00+00';

-- ---------------------------------------------------------------------------
-- Gate transactions mirror the landside moves, with the haulier that
-- presented the box and the seal on the trailer.
-- ---------------------------------------------------------------------------
INSERT INTO gate_transactions (terminal_id, container_id, visit_id, haulier_id,
                               direction, occurred_at, truck_plate, seal_number)
SELECT v.terminal_id,
       m.container_id,
       m.visit_id,
       h.ids[1 + ((m.move_id * 13) % h.n)],
       CASE m.move_type WHEN 'gate_in' THEN 'in' ELSE 'out' END,
       m.moved_at + interval '12 minutes',
       'TRK-' || lpad(((m.move_id * 37) % 9000 + 1000)::text, 4, '0'),
       'SL' || lpad(((m.move_id * 91) % 100000000)::text, 8, '0')
  FROM container_moves m
  JOIN vessel_visits v ON v.visit_id = m.visit_id
  CROSS JOIN LATERAL (
        SELECT array_agg(customer_id ORDER BY customer_id) AS ids, count(*) AS n
          FROM customers
         WHERE customer_role = 'haulier'
       ) h
 WHERE m.move_type IN ('gate_in','gate_out');

COMMIT;
