-- ============================================================================
-- seeds/001_reference_data.sql
--
-- Reference data. Countries, ports, terminals, berths, carriers, ships,
-- services, customers, commodities, boxes, yard blocks, cranes, pilots and
-- the tariff book. Small tables are written out; the repetitive ones are
-- generated deterministically from their own keys.
--
-- All synthetic. The carrier names, ship names and customer names are
-- invented; no real operator's data is used anywhere in this project.
-- ============================================================================

SET TIME ZONE 'UTC';
BEGIN;

-- ---------------------------------------------------------------------------
-- Countries and ports
-- ---------------------------------------------------------------------------
INSERT INTO countries (country_code, name, region) VALUES
    ('EG','Egypt','North Africa'),
    ('GR','Greece','Southern Europe'),
    ('IT','Italy','Southern Europe'),
    ('ES','Spain','Southern Europe'),
    ('FR','France','Western Europe'),
    ('NL','Netherlands','Western Europe'),
    ('DE','Germany','Western Europe'),
    ('BE','Belgium','Western Europe'),
    ('TR','Turkey','Western Asia'),
    ('LB','Lebanon','Western Asia'),
    ('SA','Saudi Arabia','Western Asia'),
    ('AE','United Arab Emirates','Western Asia'),
    ('JO','Jordan','Western Asia'),
    ('MA','Morocco','North Africa'),
    ('TN','Tunisia','North Africa'),
    ('LY','Libya','North Africa'),
    ('SD','Sudan','North Africa'),
    ('SG','Singapore','South-East Asia'),
    ('CN','China','East Asia'),
    ('IN','India','South Asia'),
    ('US','United States','North America'),
    ('BR','Brazil','South America'),
    ('ZA','South Africa','Sub-Saharan Africa'),
    ('KE','Kenya','Sub-Saharan Africa'),
    ('CY','Cyprus','Southern Europe'),
    ('MT','Malta','Southern Europe');

INSERT INTO ports (unlocode, name, country_code, latitude, longitude, is_home_port) VALUES
    ('EGALY','Alexandria','EG', 31.20010,  29.91870, true),
    ('EGDAM','Damietta','EG',  31.41650,  31.81330, true),
    ('EGPSD','Port Said','EG', 31.25990,  32.30100, true),
    ('GRPIR','Piraeus','GR',   37.94200,  23.64600, false),
    ('ITGOA','Genoa','IT',     44.40700,   8.93400, false),
    ('ESVLC','Valencia','ES',  39.44700,  -0.31700, false),
    ('NLRTM','Rotterdam','NL', 51.94900,   4.14000, false),
    ('TRMER','Mersin','TR',    36.79200,  34.64000, false),
    ('LBBEY','Beirut','LB',    33.90200,  35.51800, false),
    ('SAJED','Jeddah','SA',    21.48500,  39.17700, false),
    ('AEJEA','Jebel Ali','AE', 25.01100,  55.06100, false),
    ('SGSIN','Singapore','SG',  1.26400, 103.84000, false),
    ('CNSHA','Shanghai','CN',  31.23000, 121.47400, false),
    ('INNSA','Nhava Sheva','IN',18.94900,  72.95000, false);

INSERT INTO terminals (port_id, code, name, terminal_type, annual_capacity_teu)
SELECT p.port_id, v.code, v.name, v.type, v.capacity
  FROM (VALUES
        ('EGALY','ACT','Alexandria Container Terminal','container',420000),
        ('EGALY','DCT','El Dekheila Container Terminal','container',300000),
        ('EGALY','AMT','Alexandria Multipurpose Terminal','multipurpose',95000),
        ('EGDAM','DMT','Damietta Container Terminal','container',360000),
        ('EGDAM','NDM','New Damietta Multipurpose','multipurpose',80000),
        ('EGPSD','PSE','Port Said East Container Terminal','container',520000),
        ('EGPSD','PSW','Port Said West Multipurpose','multipurpose',120000),
        ('EGPSD','PST','Port Said Transhipment Terminal','container',380000)
       ) AS v(unlocode, code, name, type, capacity)
  JOIN ports p ON p.unlocode = v.unlocode;

INSERT INTO berths (terminal_id, code, length_m, max_draft_m, max_quay_cranes)
SELECT t.terminal_id,
       'B' || lpad(b.n::text, 2, '0'),
       round((230 + seed.rnd('berth-len-' || t.code || b.n) * 170)::numeric, 1),
       round((12 + seed.rnd('berth-drf-' || t.code || b.n) * 5.5)::numeric, 2),
       seed.rnd_int('berth-crn-' || t.code || b.n, 2, 6)
  FROM terminals t
  CROSS JOIN LATERAL generate_series(1, CASE WHEN t.terminal_type = 'container' THEN 6 ELSE 4 END) AS b(n);

-- ---------------------------------------------------------------------------
-- Carriers, ships and liner services
-- ---------------------------------------------------------------------------
INSERT INTO shipping_lines (scac_code, name, country_code, alliance) VALUES
    ('NSTL','Nile Star Lines','EG','Ocean Alliance'),
    ('DMAR','Delta Maritime','EG','Independent'),
    ('ALEX','Alexandria Shipping Co','EG','Independent'),
    ('LEVM','Levant Mediterranean Lines','LB','THE Alliance'),
    ('PHRS','Pharos Container Line','EG','2M'),
    ('MEDL','Medline Carriers','GR','Ocean Alliance'),
    ('SEAB','Sea Bridge Navigation','TR','Independent'),
    ('ORNT','Orient Star Shipping','AE','THE Alliance'),
    ('CRES','Crescent Lines','SA','Independent'),
    ('BLHR','Blue Harbour Shipping','MT','2M');

INSERT INTO vessels (imo_number, name, call_sign, line_id, teu_capacity, gross_tonnage, built_year)
WITH words AS (
    SELECT ARRAY['HORIZON','SENTINEL','PIONEER','ORION','MERIDIAN','AURORA','TITAN','VANGUARD','ENDEAVOUR',
                 'GALAXY','NORTHSTAR','SEAFARER','CARAVAN','ODYSSEY','ATLAS','SIRIUS','POSEIDON','TRIDENT',
                 'BEACON','LUMINA','CASCADE','HARBOUR','MARINER','CORSAIR','VOYAGER','SUMMIT','COMPASS',
                 'ANCHOR','BREEZE','PATHFINDER','LEVANT','PHAROS','SAHARA','LIGHTHOUSE','SPECTRUM',
                 'HARMONY','PROSPERITY','CONCORD','SOVEREIGN','HERITAGE','MOMENTUM']::text[] AS w
), lines AS (
    SELECT line_id, row_number() OVER (ORDER BY line_id) AS ln,
           ARRAY['NILE STAR','DELTA MARITIME','ALEXANDRIA','LEVANT','PHAROS','MEDLINE','SEA BRIDGE','ORIENT','CRESCENT','BLUE HARBOUR']::text[] AS prefixes
      FROM shipping_lines
), gen AS (
    SELECT l.line_id,
           l.ln,
           l.prefixes[l.ln] AS prefix,
           i,
           w.w[((l.ln - 1) * 11 + i - 1) % 41 + 1] AS word,
           (l.ln - 1) * 11 + i AS rn
      FROM lines l
      CROSS JOIN generate_series(1, 11) AS i
      CROSS JOIN words w
)
SELECT to_char(7000000 + rn * 13, 'FM0000000'),
       prefix || ' ' || word,
       'SU' || chr(65 + ((rn / 676) % 26)::int) || chr(65 + ((rn / 26) % 26)::int) || chr(65 + (rn % 26)::int),
       line_id,
       seed.rnd_int('teu-cap-' || rn, 900, 24000),
       round(seed.rnd_num('gt-' || rn, 12000, 220000, 0))::integer,
       seed.rnd_int('built-' || rn, 1998, 2025)
  FROM gen;

INSERT INTO services (line_id, code, name, rotation_days)
SELECT l.line_id,
       'S' || l.ln || '-' || s.n,
       l.name || ' ' || (ARRAY['Express','Shuttle','Rotation','Loop','Service'])[1 + (s.n - 1) % 5] || ' ' || s.n,
       seed.rnd_int('rot-' || l.ln || '-' || s.n, 7, 56)
  FROM (SELECT line_id, name, row_number() OVER (ORDER BY line_id) AS ln FROM shipping_lines) l
  CROSS JOIN LATERAL generate_series(1, CASE WHEN l.ln <= 2 THEN 3 ELSE 2 END) AS s(n);

-- ---------------------------------------------------------------------------
-- Customer corporate hierarchy: three levels, self-referencing
-- ---------------------------------------------------------------------------
INSERT INTO customer_groups (name, parent_group_id) VALUES
    ('Delta Holding Group', NULL),
    ('Levant Freight Holdings', NULL),
    ('Nile Logistics Group', NULL),
    ('Mediterranean Cargo Group', NULL);

INSERT INTO customer_groups (name, parent_group_id)
SELECT v.name, g.group_id
  FROM (VALUES
        ('Delta Holding Trading Division','Delta Holding Group'),
        ('Delta Holding Industrial Division','Delta Holding Group'),
        ('Levant Freight Levant Region','Levant Freight Holdings'),
        ('Levant Freight North Africa','Levant Freight Holdings'),
        ('Nile Logistics Upper Egypt','Nile Logistics Group'),
        ('Nile Logistics Delta Region','Nile Logistics Group'),
        ('Med Cargo Western Hub','Mediterranean Cargo Group'),
        ('Med Cargo Eastern Hub','Mediterranean Cargo Group')
       ) AS v(name, parent_name)
  JOIN customer_groups g ON g.name = v.parent_name;

INSERT INTO customer_groups (name, parent_group_id)
SELECT v.name, g.group_id
  FROM (VALUES
        ('Delta Textiles Unit','Delta Holding Trading Division'),
        ('Delta Foods Unit','Delta Holding Trading Division'),
        ('Delta Chemicals Unit','Delta Holding Industrial Division'),
        ('Delta Steel Unit','Delta Holding Industrial Division'),
        ('Levant Retail Partners','Levant Freight Levant Region'),
        ('Levant Pharma Partners','Levant Freight Levant Region'),
        ('Nile Agri Exports','Nile Logistics Upper Egypt'),
        ('Nile Machinery Imports','Nile Logistics Delta Region'),
        ('Med Cargo Auto Unit','Med Cargo Western Hub'),
        ('Med Cargo Electronics Unit','Med Cargo Eastern Hub')
       ) AS v(name, parent_name)
  JOIN customer_groups g ON g.name = v.parent_name;

INSERT INTO customers (customer_code, name, customer_role, country_code, group_id, credit_terms_days, is_active)
WITH p AS (
    SELECT ARRAY['Nile','Delta','Levant','Alexandria','Cairo','Suez','Pharos','Mediterranean','Orient','Crescent',
                 'Red Sea','Sahara','Atlas','Aurora','Beacon','Summit','Harbour','Marina','Pyramid','Oasis',
                 'Cedar','Blue Nile','Golden','Silver','Eastern','Western','Royal','Global','Prime','Cleopatra']::text[] AS a,
           ARRAY['Trading','Logistics','Shipping','Freight','Industries','Textiles','Foods']::text[] AS b,
           (SELECT array_agg(group_id ORDER BY group_id) FROM customer_groups) AS grp,
           ARRAY['consignee','consignee','consignee','consignee','consignee','shipper','shipper','shipper',
                 'freight_forwarder','freight_forwarder','nvocc','haulier']::text[] AS roles
), gen AS (
    SELECT i,
           p.a[(i - 1) % 30 + 1] || ' ' || p.b[(i - 1) % 7 + 1] AS nm,
           p.grp[1 + seed.rnd_int('cust-grp-' || i, 0, array_length(p.grp, 1) - 1)] AS grp_id,
           p.roles[1 + (i * 5) % 12] AS role,
           CASE WHEN seed.rnd('cust-ctry-' || i) < 0.72 THEN 'EG'
                ELSE (ARRAY['GR','IT','ES','TR','LB','SA','AE','NL','MA','TN'])[1 + seed.rnd_int('cust-ctry2-' || i, 0, 9)]
           END AS ctry
      FROM generate_series(1, 180) AS i
      CROSS JOIN p
)
SELECT 'C' || lpad(i::text, 5, '0'),
       nm,
       CASE WHEN i % 37 = 0 THEN 'haulier' ELSE role END,
       ctry,
       CASE WHEN i % 11 = 0 THEN NULL ELSE grp_id END,
       (ARRAY[30,30,30,45,60,15,0])[1 + seed.rnd_int('cust-term-' || i, 0, 6)],
       seed.rnd('cust-active-' || i) > 0.06
  FROM gen;

-- ---------------------------------------------------------------------------
-- Commodities
-- ---------------------------------------------------------------------------
INSERT INTO commodities (hs_code, description, is_dangerous_goods, imdg_class) VALUES
    ('090111','Coffee, not roasted',false,NULL),
    ('100630','Milled rice',false,NULL),
    ('170199','Refined cane sugar',false,NULL),
    ('180690','Chocolate and food preparations',false,NULL),
    ('220421','Wine of fresh grapes',false,NULL),
    ('240220','Cigarettes containing tobacco',false,NULL),
    ('252329','Portland cement',false,NULL),
    ('270900','Crude petroleum oils',true,'3'),
    ('280700','Sulphuric acid',true,'8'),
    ('290511','Methanol',true,'3'),
    ('310210','Urea fertiliser',false,NULL),
    ('390760','Polyethylene terephthalate',false,NULL),
    ('391510','Waste plastics',false,NULL),
    ('392330','Plastic carboys and bottles',false,NULL),
    ('401110','New pneumatic tyres',false,NULL),
    ('481910','Cartons and boxes of paper',false,NULL),
    ('520100','Cotton, not carded or combed',false,NULL),
    ('520942','Denim fabrics',false,NULL),
    ('610910','Cotton t-shirts and vests',false,NULL),
    ('690722','Ceramic tiles',false,NULL),
    ('720839','Flat-rolled steel coil',false,NULL),
    ('730890','Steel structures and parts',false,NULL),
    ('840721','Marine outboard motors',false,NULL),
    ('841510','Air conditioning machines',false,NULL),
    ('845011','Household washing machines',false,NULL),
    ('847130','Portable computers',false,NULL),
    ('850440','Static converters and power supplies',false,NULL),
    ('851712','Mobile phones',false,NULL),
    ('854140','Photosensitive semiconductor devices',false,NULL),
    ('870323','Motor cars, spark-ignition',false,NULL),
    ('870421','Motor vehicles for goods, diesel',false,NULL),
    ('871160','Electric motorcycles and bicycles',true,'9'),
    ('940360','Wooden furniture',false,NULL),
    ('950300','Toys and models',false,NULL),
    ('300490','Medicaments, retail packs',false,NULL),
    ('330499','Cosmetics and skin care',false,NULL),
    ('382200','Diagnostic reagents',true,'8'),
    ('380891','Insecticides',true,'6.1'),
    ('790111','Zinc, unwrought',false,NULL),
    ('740811','Refined copper wire',false,NULL);

-- ---------------------------------------------------------------------------
-- Containers: 8000 physical boxes
-- ---------------------------------------------------------------------------
INSERT INTO containers (container_number, iso_size_type_code, size_ft, container_category, teu_factor, tare_kg, max_gross_kg)
WITH gen AS (
    SELECT i,
           (ARRAY['NILU','DELU','ALXU','LEVU','PHRU','MEDU','SEBU','ORIU','CREU','BLHU',
                  'CAIU','SUZU','TXGU','GLBU','PRMU','HRBU','MRNU','SAHU','RYLU','EAST'])[1 + (i - 1) % 20] AS owner,
           i AS serial,
           seed.rnd('ctr-size-' || i) AS size_r
      FROM generate_series(1, 8000) AS i
), typed AS (
    SELECT i, owner, serial,
           CASE WHEN size_r < 0.35 THEN 20 WHEN size_r < 0.90 THEN 40 ELSE 45 END AS size_ft,
           seed.rnd('ctr-cat-' || i) AS cat_r
      FROM gen
), shaped AS (
    SELECT i, owner, serial, size_ft,
           CASE WHEN cat_r < 0.78 THEN 'dry'
                WHEN cat_r < 0.88 THEN 'reefer'
                WHEN cat_r < 0.92 THEN 'open_top'
                WHEN cat_r < 0.96 THEN 'flat_rack'
                ELSE 'tank' END AS cat
      FROM typed
)
SELECT owner || lpad((300000 + serial * 3)::text, 7, '0'),
       (CASE size_ft WHEN 20 THEN '2' WHEN 40 THEN '4' ELSE 'L' END)
        || (CASE size_ft WHEN 20 THEN '2' WHEN 40 THEN '2' ELSE '5' END)
        || (CASE cat WHEN 'dry' THEN 'G1' WHEN 'reefer' THEN 'R1' WHEN 'open_top' THEN 'U1'
                     WHEN 'flat_rack' THEN 'P1' ELSE 'T1' END),
       size_ft,
       cat,
       CASE size_ft WHEN 20 THEN 1.0 ELSE 2.0 END,
       CASE cat
            WHEN 'reefer'    THEN CASE size_ft WHEN 20 THEN 2950 ELSE 4650 END
            WHEN 'tank'      THEN CASE size_ft WHEN 20 THEN 3600 ELSE 4800 END
            WHEN 'flat_rack' THEN CASE size_ft WHEN 20 THEN 2550 ELSE 4100 END
            ELSE                  CASE size_ft WHEN 20 THEN 2250 ELSE 3750 END
       END,
       CASE size_ft WHEN 20 THEN 30480 WHEN 40 THEN 32500 ELSE 32500 END
  FROM shaped;

-- ---------------------------------------------------------------------------
-- Yard blocks and quay cranes
-- ---------------------------------------------------------------------------
INSERT INTO yard_blocks (terminal_id, code, block_type, capacity_teu)
SELECT t.terminal_id,
       v.prefix || lpad(b.n::text, 2, '0'),
       v.block_type,
       seed.rnd_int('blk-cap-' || t.code || v.prefix || b.n, 900, 4200)
  FROM terminals t
  CROSS JOIN (VALUES ('A','import'),('B','export'),('C','empty'),('D','reefer')) AS v(prefix, block_type)
  CROSS JOIN LATERAL generate_series(1, CASE WHEN t.terminal_type = 'container' THEN 2 ELSE 1 END) AS b(n);

INSERT INTO quay_cranes (terminal_id, code, crane_type, max_lift_tonnes, commissioned_year)
SELECT t.terminal_id, c.code, c.crane_type, c.lift, c.year
  FROM terminals t
  CROSS JOIN LATERAL (
        SELECT 'STS' || lpad(n::text, 2, '0') AS code, 'ship_to_shore' AS crane_type,
               round((45 + seed.rnd('crn-lift-' || t.code || n) * 25)::numeric, 1) AS lift,
               seed.rnd_int('crn-yr-' || t.code || n, 2005, 2025) AS year
          FROM generate_series(1, CASE WHEN t.terminal_type = 'container' THEN 4 ELSE 2 END) AS n
        UNION ALL
        SELECT 'MHC' || lpad(n::text, 2, '0'), 'mobile_harbour',
               round((35 + seed.rnd('mhc-lift-' || t.code || n) * 20)::numeric, 1),
               seed.rnd_int('mhc-yr-' || t.code || n, 2003, 2024)
          FROM generate_series(1, 2) AS n
  ) AS c;

-- ---------------------------------------------------------------------------
-- Pilots
-- ---------------------------------------------------------------------------
INSERT INTO pilots (license_no, full_name, grade, hire_date) VALUES
    ('PLT-01001','Ahmed Samir El-Sayed','A','2009-03-14'),
    ('PLT-01002','Mostafa Kamal Hassan','A','2011-07-02'),
    ('PLT-01003','Youssef Ibrahim Fahmy','A','2008-11-19'),
    ('PLT-01004','Karim Abdel-Rahman','B','2013-05-06'),
    ('PLT-01005','Hisham Mahmoud Ali','B','2014-09-23'),
    ('PLT-01006','Tarek Nabil Shoukry','B','2015-02-11'),
    ('PLT-01007','Omar Farouk Zaki','B','2016-06-30'),
    ('PLT-01008','Sherif Adel Mansour','B','2017-01-16'),
    ('PLT-01009','Wael Gamal Rizk','C','2018-08-05'),
    ('PLT-01010','Amr Salah El-Din','C','2019-04-22'),
    ('PLT-01011','Nader Fouad Amin','C','2020-10-08'),
    ('PLT-01012','Bassem Hany Tawfik','C','2021-03-17'),
    ('PLT-01013','Islam Reda Abdelaziz','C','2022-07-25'),
    ('PLT-01014','Rami Ashraf Zohdy','C','2023-05-12');

-- ---------------------------------------------------------------------------
-- Tariff book, with one mid-project rate revision on three codes
-- ---------------------------------------------------------------------------
INSERT INTO tariff_items (code, description, charge_basis, rate_usd, effective_from, effective_to) VALUES
    ('THC_DIS','Discharge container handling','per_teu',145.00,'2025-01-01',NULL),
    ('THC_LOAD','Load container handling','per_teu',152.00,'2025-01-01',NULL),
    ('RESTOW','Restow on board','per_move',68.00,'2025-01-01',NULL),
    ('YARD_SHIFT','Yard shift','per_move',42.00,'2025-01-01',NULL),
    ('GATE_IN','Gate in transaction','per_container',24.00,'2025-01-01',NULL),
    ('GATE_OUT','Gate out transaction','per_container',26.00,'2025-01-01',NULL),
    ('BERTH_DUES','Berth dues per call','per_visit',1850.00,'2025-01-01',NULL),
    ('PILOTAGE','Pilotage per call','per_visit',640.00,'2025-01-01',NULL),
    ('REEFER_PLUG','Reefer plugging','per_container',95.00,'2025-01-01',NULL),
    ('STORAGE','Yard storage beyond free time','per_container',120.00,'2025-01-01',NULL),
    ('LASHING','Lashing and securing','per_move',18.00,'2025-01-01',NULL),
    ('DG_SURCHARGE','Dangerous goods surcharge','per_container',210.00,'2025-01-01',NULL),
    -- 2026 revision: the 2025 rows are closed and a new version starts.
    ('THC_DIS','Discharge container handling','per_teu',158.00,'2026-01-01',NULL),
    ('THC_LOAD','Load container handling','per_teu',165.00,'2026-01-01',NULL),
    ('STORAGE','Yard storage beyond free time','per_container',132.00,'2026-01-01',NULL);

UPDATE tariff_items SET effective_to = '2026-01-01'
 WHERE code IN ('THC_DIS','THC_LOAD','STORAGE') AND effective_from = '2025-01-01';

COMMIT;
