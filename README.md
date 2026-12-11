# container-terminal-analytics

A relational database for a container terminal operator, built to answer the
questions an operations or commercial team actually asks: which berths are
full, which cranes are slow, which customers overstay in the yard, which
services arrive late, and how much money is past due.

![The schema, queries and test suite running against PostgreSQL](docs/preview.gif)

**[Full demo (MP4)](docs/demo.mp4)**

Not a CRUD API. There is no application layer here on purpose. The deliverable
is the schema, the data, the twenty analytical queries, the views, the stored
procedure, the indexes with their measured effect, and a test suite that
checks the answers against independent calculations.

**Verified on PostgreSQL 16.2.** Every number in this README, every query
result and every plan in `docs/explain_comparison.txt` came from a real run
against a real PostgreSQL server. The data is synthetic (see
[Data](#data)), the runs are not.

---

## What is in the database

25 tables in 3NF, 40 foreign keys, 82 check constraints, 5 views, 3 functions,
1 stored procedure, 73 indexes.

| Domain | Tables |
| --- | --- |
| Reference | `countries`, `ports`, `terminals`, `berths`, `shipping_lines`, `vessels`, `services`, `customer_groups`, `customers`, `commodities` |
| Operations | `vessel_visits`, `berth_allocations`, `quay_cranes`, `crane_assignments`, `pilots`, `pilot_assignments`, `incidents`, `containers`, `yard_blocks`, `bills_of_lading`, `container_moves`, `gate_transactions` |
| Commercial | `tariff_items`, `invoices`, `invoice_lines` |

![Entity relationship diagram](docs/erd.png)

The ERD is generated from the live catalog by `scripts/generate_erd.py`, so it
cannot drift away from the schema. `docs/erd.dot` is the Graphviz source.

### The shape of the model

A **port call** (`vessel_visits`) is the centre of the operational world: one
row per ship, per visit, with estimated and actual arrival and departure. The
gap between actual arrival and actual departure is the turnaround every
carrier argues about.

A call consumes **berth windows** (`berth_allocations`, more than one per call
when the ship shifts berth), **quay cranes** (`crane_assignments`, each tied to
a berth window) and **pilots** (`pilot_assignments`, one inbound and one
outbound movement).

**Cargo** hangs off the call in two layers: the commercial document
(`bills_of_lading`, with shipper, consignee, commodity and load port) and the
physical handover (`container_moves`, one row per box handled, waterside or
landside). `container_moves` is the fact table, 2.4 million rows in the seeded
build, and every analytical query reads it.

**Money** is `tariff_items` (with rate history), `invoices` and `invoice_lines`.

### Normalisation decisions worth pointing at

* **No stored invoice total.** The total is the sum of `invoice_lines`, so
  `v_invoice_balances` computes it. A stored total is a derived value that can
  silently disagree with its own lines.
* **TEU lives on the container, not on the move.** `containers.teu_factor` is
  an attribute of the physical box, so it is stored once and joined, never
  copied onto 2.4 million move rows.
* **Tariff rates have history.** `tariff_items` is unique on
  `(code, effective_from)` rather than on `code`, so a re-pricing closes the
  old row and opens a new one. `v_current_tariff` picks the rate in force
  today, and the 2026 revision in the seed data is visible in the numbers.
* **Invoice lines snapshot the rate.** `invoice_lines.unit_rate_usd` is copied
  from the tariff at billing time on purpose: a later tariff change must not
  rewrite an invoice that has already been issued.
* **`customer_groups` is self-referencing.** Three levels: holding group,
  sub-group, trading unit. Customers point at the leaf. Rolling volume up to
  the ultimate parent needs a recursive query (Q10).

### Constraints that carry meaning

82 check constraints, and the test suite proves six of them reject bad data.
A few that earn their keep:

```sql
-- a gate move has no quay crane; a waterside move must have one
CHECK (  (move_type IN ('discharge','load','restow') AND crane_id IS NOT NULL)
      OR (move_type IN ('gate_in','gate_out')          AND crane_id IS NULL)
      OR (move_type = 'yard_shift'))

-- a completed call must have both actual times
CHECK (status <> 'completed' OR (ata IS NOT NULL AND atd IS NOT NULL))

-- dangerous goods must carry an IMDG class
CHECK (NOT is_dangerous_goods OR imdg_class IS NOT NULL)
```

---

## Data

All synthetic. Carrier names, ship names, customer names and people are
invented. No real operator's data is used anywhere.

Generated deterministically from `md5()` of each row's own key
(`db/seeds/000_seed_helpers.sql`), so the same seed files produce the same
database on any machine, and the test suite can cross-check aggregates instead
of comparing against a stored golden file.

| | |
| --- | --- |
| Period | 2025-01-01 to 2026-11-30 |
| Port calls | 3,500 across 8 terminals, 3 Egyptian ports |
| Container moves | 2,422,917 (1,609,091 waterside, 813,826 landside) |
| TEU handled | 2,621,852 |
| Bills of lading | 27,169 |
| Vessels / carriers / services | 110 / 10 / 22 |
| Containers | 8,000 boxes, 5 categories, 20/40/45 ft |
| Customers | 180 across 22 corporate groups |
| Invoices / lines | 1,400 / 4,100 |
| Incidents | 1,016 |
| Pilot / crane assignments | 6,822 / 8,757 |

Volume is proportional to terminal capacity, so a 520k TEU terminal takes
proportionally more calls than an 80k TEU one and utilisation stays in a
believable range. Customer volume follows a power law, which is why the top
consignee holds about 17% of the book rather than 0.6%.

---

## Running it

Needs PostgreSQL 13 or later and `psql` on the PATH. Nothing else.

```bash
createdb portops                      # or let the script do it

export PGHOST=localhost PGUSER=postgres
./scripts/build_db.sh --recreate      # schema, then seeds, then statistics
```

A full build takes about 80 seconds on a laptop and produces a 650 MB
database. Migrations are recorded in `schema_migrations` and skipped on
subsequent runs, so `./scripts/build_db.sh` without `--recreate` is the
"bring me up to date" command.

Then:

```bash
./scripts/run_queries.sh              # all 20 queries
./scripts/run_queries.sh 03 17        # just those two
python3 tests/test_analytics.py       # 45 assertions
./scripts/explain_compare.sh          # before/after plans
python3 scripts/generate_erd.py       # rebuild the ERD from the catalog
```

### Layout

```
db/migrations/     001-006, applied in order, each a single transaction
db/seeds/          000 helpers, 001 reference data, 002 operations,
                   003 cargo and moves, 004 commercial, 005 statistics
db/analytics/      the 20 business queries, one file each
docs/              ERD, explain comparison, test run, screenshots
scripts/           build_db, run_queries, explain_compare, generate_erd,
                   capture_session
tests/             test_analytics.py
```

---

## The twenty queries

Each file opens with the business question it answers and the SQL techniques
it uses. All twenty run against the seeded database and all twenty are
asserted by the test suite.

| # | Question | Techniques |
| --- | --- | --- |
| 01 | Monthly TEU per terminal, running total and share of the port | CTE, `SUM() OVER (PARTITION BY ...)`, cumulative frame |
| 02 | Which terminals are growing and which are sliding | `LAG()`, null-safe percentage change |
| 03 | Top ten consignees and how concentrated the book is | multi-table join, `RANK()`, share of total, cumulative share |
| 04 | Is the port getting faster at turning ships around | `percentile_cont`, `FILTER` on aggregates |
| 05 | Which cranes earn their keep | time-window join, two aggregate CTEs, `RANK() PARTITION BY` |
| 06 | Are ships keeping to their rotation | `LAG()` per vessel, `HAVING`, join to the service master |
| 07 | How long do import boxes sit in each yard | view reuse, `percentile_cont`, `HAVING` |
| 08 | Where storage revenue comes from and who is exposed | CTE filter, aggregate with `HAVING`, tariff lookup, `RANK()` |
| 09 | Daily work rate with the weekend noise smoothed | `generate_series` calendar, gap fill, `ROWS BETWEEN 6 PRECEDING` |
| 10 | Volume rolled up to each ultimate parent group | **`WITH RECURSIVE`**, depth tracking, share of total |
| 11 | Are we promising the same berth to two ships | interval-overlap self-join, `least`/`greatest` |
| 12 | What is actually costing us berth time | computed intervals, ratio to total |
| 13 | Who is carrying the pilot roster | two-level aggregation, `ROW_NUMBER() PARTITION BY` |
| 14 | Which liner services arrive on time | `FILTER` inside `count`, `HAVING`, `RANK()` on a ratio |
| 15 | What each carrier moves, split by box type | conditional aggregation pivot |
| 16 | How old is the money we are owed | `CASE` bucketing, cumulative window, view totals |
| 17 | Which berths are the bottleneck | `fn_berth_occupancy_pct()` per berth, window `RANK`/`AVG` |
| 18 | Each terminal's best month and its headroom | rank inside a partition, capacity ratio |
| 19 | How the yard is being used | aggregate inside a window function |
| 20 | Which ships have a reliability problem | **gaps and islands** with two row numbers |

### What they produce

![Q03 top consignees](docs/screenshots/01_top_consignees.png)

![Q10 recursive rollup](docs/screenshots/02_recursive_rollup.png)

![Q04 turnaround percentiles](docs/screenshots/03_turnaround.png)

![Q11 berth double booking](docs/screenshots/05_berth_conflicts.png)

Screenshots are captures of real `psql` sessions, rendered to images by
`scripts/capture_session.py`. The command and its output are recorded together
in the same run, so nothing in the picture is typed in by hand.

---

## Views, functions and the procedure

**Views**

* `v_vessel_visit_kpi`: one row per call with turnaround, berth hours, moves,
  TEU, crane count and moves per berth hour.
* `v_terminal_monthly_throughput`: TEU, moves, restows and calls per terminal
  per month.
* `v_container_dwell`: one row per discharged import box that has left the
  gate, with dwell in days. Set-based, not a correlated subquery per row.
* `v_invoice_balances`: invoice header with the total computed from its lines
  and the days past due.
* `v_current_tariff`: the tariff rate in force today, one row per code.

**Functions**

* `fn_teu_handled(terminal_id, from, to)`: waterside TEU in a date range.
* `fn_berth_occupancy_pct(berth_id, from, to)`: percentage of wall-clock hours
  the berth was occupied, with allocations clipped to the window so a call
  that started before it does not inflate the number.
* `fn_dwell_days(container_id, visit_id)`: discharge to the next gate-out.

**Stored procedure**

```sql
CALL sp_issue_invoice(customer_id, period_start, period_end);
```

Raises one invoice for a customer's discharge, load and restow handling in an
inclusive date range. It writes the header, derives the lines from the moves
through the bill of lading, prices them from `v_current_tariff`, reports the
total, and raises (rolling the whole thing back) if there is nothing to bill
rather than writing an empty invoice.

---

## Indexes and what they bought

`db/migrations/004_analytics_indexes.sql` holds the indexes that exist for
reporting rather than for lookups by id. Three of them are marked `[DEMO]` and
`scripts/explain_compare.sh` drops exactly those three, re-runs two queries,
and puts them back, so the comparison is reproducible anywhere.

Measured on this build, `EXPLAIN (ANALYZE, BUFFERS)`:

| Query | Without the index | With the index | Change |
| --- | --- | --- | --- |
| Q09 daily moves, 7-day moving average | Parallel Seq Scan, 296.1 ms | Index Only Scan on `container_moves_moved_at_idx`, 93.1 ms | **3.2x faster** |
| One terminal, one month of discharge moves | Parallel Seq Scan, 144.0 ms | Index Only Scan on `container_moves_moved_at_idx`, 13.8 ms | **10.5x faster** |

The interesting part is not only the timing. The plan changes shape: the
`INCLUDE (visit_id, container_id, move_type, crane_id)` clause lets the planner
answer from the index alone, so it never touches the heap.

Full plans, including buffer counts, are in
[`docs/explain_comparison.txt`](docs/explain_comparison.txt).

---

## Testing

```
45/45 checks passed
```

`tests/test_analytics.py` needs only `psql`. It is not a golden-file diff.
Every check is a property the answer must have, or a cross-check of a reported
number against an independent calculation:

* schema shape: table count, foreign keys, check constraints, every table
  keyed, views and routines present, analytics indexes in place
* data integrity: no call departs before it arrives, every waterside move
  falls inside its call window, every gate-out has a preceding discharge,
  dwell is never negative, every invoice has a positive total
* each of the twenty queries: ordering, ranges, `HAVING` actually filtering,
  cumulative shares reaching 100%, and for Q03, Q10, Q11, Q12, Q18 and Q20 an
  independent recomputation of the same number
* functions: `fn_teu_handled` against a direct aggregate, occupancy bounded
  and zero on an empty window, `fn_dwell_days` against the view
* the procedure: writes a header and priced lines inside a rolled-back
  transaction, and raises on a period with nothing to bill
* constraints: six deliberate bad inserts that the database must reject

The full output of the last run is in [`docs/test_run.txt`](docs/test_run.txt).

![test run](docs/screenshots/04_tests.png)

---

## Limitations, stated plainly

* The data is synthetic. It is shaped like a terminal operator's book, not
  copied from one.
* The dataset is smaller than a real terminal's year, so absolute productivity
  figures per crane are lower than a live terminal would show. The comparisons
  between cranes, terminals and months are the point, not the absolute level.
* There is no application layer, no ORM and no HTTP surface. That is the
  design, not an omission.
* Bulk and ro-ro terminals appear as reference data only. The analytics are
  about container operations.
* `EXPLAIN` timings depend on hardware and cache state. The plan shapes and
  the buffer counts are the reproducible part.

## License

MIT. See [LICENSE](LICENSE).
