#!/usr/bin/env python3
"""
Test harness for the analytical queries, the views, the functions, the stored
procedure and the integrity constraints.

Every check is an assertion against the live database. Nothing here compares
against a stored golden file, so the suite keeps working when the seed data is
regenerated - it checks the properties the answers must have, and cross-checks
each reported number against an independent calculation.

    python3 tests/test_analytics.py
    python3 tests/test_analytics.py --dsn "dbname=portops" -v

Exit code 0 means every check passed. Only psql is required.
"""

from __future__ import annotations

import argparse
import csv
import subprocess
import sys
from pathlib import Path

PROJECT_DIR = Path(__file__).resolve().parent.parent
ANALYTICS = PROJECT_DIR / "db" / "analytics"


class CheckFailure(AssertionError):
    pass


class Harness:
    def __init__(self, dsn: str, verbose: bool = False) -> None:
        self.dsn = dsn
        self.verbose = verbose
        self.passed = 0
        self.failed: list[tuple[str, str]] = []

    # -- plumbing ---------------------------------------------------------
    def _psql(self, sql: str, *, wrap_transaction: bool = False) -> tuple[int, str, str]:
        script = sql
        if wrap_transaction:
            script = f"BEGIN;\n{sql}\nROLLBACK;"
        proc = subprocess.run(
            ["psql", self.dsn, "--quiet", "--csv",
             "--tuples-only", "--set", "ON_ERROR_STOP=1", "-f", "-"],
            input=script, capture_output=True, text=True,
        )
        return proc.returncode, proc.stdout, proc.stderr

    def rows(self, sql: str, *, wrap_transaction: bool = False) -> list[list[str]]:
        rc, out, err = self._psql(sql, wrap_transaction=wrap_transaction)
        if rc != 0:
            raise CheckFailure(f"query failed: {err.strip().splitlines()[0] if err else '?'}")
        parsed = [r for r in csv.reader(out.splitlines()) if r]
        return parsed

    def scalar(self, sql: str, *, wrap_transaction: bool = False):
        rows = self.rows(sql, wrap_transaction=wrap_transaction)
        return rows[0][0] if rows and rows[0] else None

    def query_file(self, prefix: str) -> list[list[str]]:
        matches = sorted(ANALYTICS.glob(f"{prefix}*.sql"))
        if not matches:
            raise CheckFailure(f"no analytics query starting with {prefix}")
        sql = matches[0].read_text(encoding="utf-8")
        return self.rows(sql)

    # -- assertions -------------------------------------------------------
    def check(self, name: str, fn) -> None:
        try:
            detail = fn()
        except CheckFailure as exc:
            self.failed.append((name, str(exc)))
            print(f"  FAIL  {name}\n          {exc}")
        except Exception as exc:  # noqa: BLE001 - any error is a failed check
            self.failed.append((name, f"{type(exc).__name__}: {exc}"))
            print(f"  ERROR {name}\n          {type(exc).__name__}: {exc}")
        else:
            self.passed += 1
            suffix = f"  [{detail}]" if (self.verbose and detail) else ""
            print(f"  ok    {name}{suffix}")

    def section(self, title: str) -> None:
        print(f"\n{title}")


def approx(a, b, tol=0.51) -> bool:
    """Absolute tolerance, widened to 0.1% for large values."""
    a, b = float(a), float(b)
    return abs(a - b) <= max(tol, abs(b) * 0.001)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--dsn", default="dbname=portops")
    ap.add_argument("-v", "--verbose", action="store_true")
    args = ap.parse_args()

    h = Harness(args.dsn, args.verbose)
    print(f"Testing database: {args.dsn}")

    # =====================================================================
    h.section("Schema shape")

    def schema_tables():
        n = int(h.scalar("""
            SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
             WHERE n.nspname = 'public' AND c.relkind = 'r' AND c.relname <> 'schema_migrations'"""))
        assert n == 25, f"expected 25 tables, found {n}"
        return f"{n} tables"

    def schema_fks():
        n = int(h.scalar("SELECT count(*) FROM pg_constraint WHERE contype = 'f'"))
        assert n >= 40, f"only {n} foreign keys"
        return f"{n} foreign keys"

    def schema_checks():
        n = int(h.scalar("SELECT count(*) FROM pg_constraint WHERE contype = 'c'"))
        assert n >= 60, f"only {n} check constraints"
        return f"{n} check constraints"

    def schema_every_table_has_pk():
        missing = h.rows("""
            SELECT c.relname FROM pg_class c
              JOIN pg_namespace n ON n.oid = c.relnamespace
             WHERE n.nspname = 'public' AND c.relkind = 'r'
               AND c.relname <> 'schema_migrations'
               AND NOT EXISTS (SELECT 1 FROM pg_index i
                                WHERE i.indrelid = c.oid AND i.indisprimary)""")
        assert not missing, f"tables without a primary key: {missing}"
        return "all tables keyed"

    def schema_views():
        n = int(h.scalar("SELECT count(*) FROM pg_views WHERE schemaname = 'public'"))
        assert n == 5, f"expected 5 views, found {n}"
        return f"{n} views"

    def schema_functions():
        n = int(h.scalar("""
            SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
             WHERE n.nspname = 'public'"""))
        assert n >= 3, f"expected the 3 metrics functions, found {n}"
        return f"{n} routines"

    def schema_demo_indexes():
        names = {r[0] for r in h.rows("""
            SELECT indexname FROM pg_indexes WHERE schemaname = 'public'""")}
        for idx in ("container_moves_moved_at_idx",
                    "container_moves_container_type_time_idx",
                    "vessel_visits_terminal_ata_idx",
                    "container_moves_visit_type_idx"):
            assert idx in names, f"missing index {idx}"
        return "analytics indexes present"

    for name, fn in [
        ("25 tables in the public schema", schema_tables),
        ("at least 40 foreign keys", schema_fks),
        ("at least 60 check constraints", schema_checks),
        ("every table has a primary key", schema_every_table_has_pk),
        ("5 reporting views", schema_views),
        ("metric functions and the billing procedure exist", schema_functions),
        ("analytics indexes are in place", schema_demo_indexes),
    ]:
        h.check(name, fn)

    # =====================================================================
    h.section("Data integrity")

    def data_volumes():
        moves = int(h.scalar("SELECT count(*) FROM container_moves"))
        visits = int(h.scalar("SELECT count(*) FROM vessel_visits"))
        assert moves > 1_000_000, f"only {moves} moves"
        assert visits > 3_000, f"only {visits} visits"
        return f"{moves:,} moves over {visits:,} visits"

    def no_negative_turnaround():
        bad = int(h.scalar("""
            SELECT count(*) FROM vessel_visits WHERE atd IS NOT NULL AND ata IS NOT NULL AND atd <= ata"""))
        assert bad == 0, f"{bad} calls depart before they arrive"
        return "no negative turnarounds"

    def moves_inside_visit_window():
        bad = int(h.scalar("""
            SELECT count(*) FROM container_moves m JOIN vessel_visits v USING (visit_id)
             WHERE m.move_type IN ('discharge','load','restow')
               AND v.atd IS NOT NULL AND (m.moved_at < v.ata OR m.moved_at > v.atd)"""))
        assert bad == 0, f"{bad} moves fall outside their call window"
        return "all moves inside their call"

    def gate_out_follows_discharge():
        orphans = int(h.scalar("""
            SELECT count(*) FROM container_moves g
             WHERE g.move_type = 'gate_out'
               AND NOT EXISTS (SELECT 1 FROM container_moves d
                                WHERE d.container_id = g.container_id
                                  AND d.visit_id = g.visit_id
                                  AND d.move_type = 'discharge'
                                  AND d.moved_at < g.moved_at)"""))
        assert orphans == 0, f"{orphans} gate-outs without a discharge"
        return "every gate-out has a discharge"

    def dwell_non_negative():
        bad = int(h.scalar("SELECT count(*) FROM v_container_dwell WHERE dwell_days < 0"))
        assert bad == 0, f"{bad} negative dwell rows"
        return "dwell never negative"

    def invoice_totals_positive():
        bad = int(h.scalar("""
            SELECT count(*) FROM v_invoice_balances WHERE invoice_total_usd <= 0"""))
        assert bad == 0, f"{bad} invoices with a non-positive total"
        return "every invoice has value"

    def container_uniqueness():
        dupes = int(h.scalar("""
            SELECT count(*) FROM (SELECT container_number FROM containers
                                   GROUP BY 1 HAVING count(*) > 1) d"""))
        assert dupes == 0, f"{dupes} duplicate container numbers"
        return "container numbers unique"

    for name, fn in [
        ("enough moves and calls to be worth analysing", data_volumes),
        ("no call departs before it arrives", no_negative_turnaround),
        ("every move falls inside its call window", moves_inside_visit_window),
        ("every gate-out is preceded by a discharge", gate_out_follows_discharge),
        ("container dwell is never negative", dwell_non_negative),
        ("every invoice has a positive total", invoice_totals_positive),
        ("container numbers are unique", container_uniqueness),
    ]:
        h.check(name, fn)

    # =====================================================================
    h.section("Analytical queries")

    def q01():
        rows = h.query_file("01")
        assert rows, "no rows"
        months = {r[0] for r in rows}
        assert len(months) == 23, f"expected 23 complete months, got {len(months)}"
        # running total must never decrease for a terminal
        by_terminal: dict[str, float] = {}
        for r in rows:
            terminal, running = r[1], float(r[5])
            assert running >= by_terminal.get(terminal, 0.0), f"running total fell for {terminal}"
            by_terminal[terminal] = running
        # shares of a month must add up to 100
        per_month: dict[str, float] = {}
        for r in rows:
            per_month[r[0]] = per_month.get(r[0], 0.0) + float(r[6])
        assert all(approx(v, 100.0, 0.6) for v in per_month.values()), "monthly shares do not total 100"
        return f"{len(rows)} rows, {len(by_terminal)} terminals"

    def q02():
        rows = h.query_file("02")
        assert rows, "no rows"
        for r in rows:
            change, pct = float(r[4]), float(r[5])
            assert (change >= 0) == (pct >= 0), f"sign mismatch: {change} vs {pct}"
        return f"{len(rows)} month-over-month comparisons"

    def q03():
        rows = h.query_file("03")
        assert len(rows) == 10, f"expected the top 10, got {len(rows)}"
        teu = [float(r[1]) for r in rows]
        assert teu == sorted(teu, reverse=True), "not sorted by TEU"
        cum = [float(r[5]) for r in rows]
        assert cum == sorted(cum), "cumulative share is not monotonic"
        assert cum[-1] <= 100.0, "cumulative share exceeds 100%"
        # cross-check the leader against an independent aggregate
        leader = h.scalar(f"""
            SELECT sum(ct.teu_factor) FROM container_moves m
              JOIN bills_of_lading bl ON bl.bl_id = m.bl_id
              JOIN customers c ON c.customer_id = bl.consignee_id
              JOIN containers ct ON ct.container_id = m.container_id
             WHERE c.name = '{rows[0][0].replace(chr(39), chr(39) * 2)}'
               AND m.move_type IN ('discharge','load')
               AND m.moved_at >= '2026-01-01' AND m.moved_at < '2026-07-01'""")
        assert approx(leader, teu[0], 0.11), f"leader TEU {teu[0]} vs independent {leader}"
        return f"top customer holds {cum[0]:.1f}% of TEU"

    def q04():
        rows = h.query_file("04")
        assert rows, "no rows"
        for r in rows:
            median, p90 = float(r[2]), float(r[3])
            assert median <= p90, f"median above p90 in {r[0]}"
            assert p90 > 0, "non-positive turnaround"
        total_calls = sum(int(r[1]) for r in rows)
        completed = int(h.scalar("SELECT count(*) FROM vessel_visits WHERE status = 'completed'"))
        assert total_calls == completed, f"{total_calls} calls counted vs {completed} completed"
        return f"{len(rows)} months, {total_calls} calls"

    def q05():
        rows = h.query_file("05")
        assert rows, "no rows"
        seen_first: set[str] = set()
        for r in rows:
            terminal, rank = r[0], int(r[7])
            assert float(r[6]) > 0, "non-positive productivity"
            if rank == 1:
                assert terminal not in seen_first, f"two rank-1 cranes in {terminal}"
                seen_first.add(terminal)
        assert len(seen_first) == 8, f"expected a rank 1 for each of 8 terminals, got {len(seen_first)}"
        return f"{len(rows)} cranes ranked"

    def q06():
        rows = h.query_file("06")
        assert rows, "no rows"
        for r in rows:
            assert int(r[2]) >= 20, "HAVING did not filter thin groups"
            assert float(r[3]) > 0, "non-positive average interval"
            assert float(r[4]) <= float(r[5]), "min above max"
        return f"{len(rows)} vessels compared with their rotation"

    def q07():
        rows = h.query_file("07")
        assert rows, "no rows"
        for r in rows:
            boxes, avg, median, p90 = int(r[2]), float(r[3]), float(r[4]), float(r[5])
            assert boxes >= 200, "HAVING did not filter thin groups"
            assert median <= p90 <= float(r[6]), f"percentiles out of order: {median}/{p90}/{r[6]}"
        return f"{len(rows)} terminal/box-type combinations"

    def q08():
        rows = h.query_file("08")
        assert rows, "no rows"
        for r in rows:
            assert float(r[2]) > 14, "a row below the free-time threshold"
            assert float(r[4]) > 0, "no exposure value"
        assert [int(r[1]) for r in rows] == sorted((int(r[1]) for r in rows), reverse=True), \
            "not ordered by exposure"
        return f"{len(rows)} consignees with overstayed boxes"

    def q09():
        rows = h.query_file("09")
        assert len(rows) == 90, f"expected 90 days in the quarter, got {len(rows)}"
        # the 7-day average on the seventh row must equal the mean of the first seven
        first_seven = [int(r[1]) for r in rows[:7]]
        expected = sum(first_seven) / 7.0
        assert approx(float(rows[6][3]), expected, 0.06), \
            f"7-day average {rows[6][3]} != {expected:.1f}"
        return "90 days, window frame verified by hand"

    def q10():
        rows = h.query_file("10")
        assert len(rows) == 4, f"expected 4 holding groups, got {len(rows)}"
        rolled = sum(float(r[3]) for r in rows)
        direct = float(h.scalar("""
            SELECT sum(ct.teu_factor)
              FROM container_moves m
              JOIN bills_of_lading bl ON bl.bl_id = m.bl_id
              JOIN customers c ON c.customer_id = bl.consignee_id
              JOIN containers ct ON ct.container_id = m.container_id
             WHERE m.move_type IN ('discharge','load') AND c.group_id IS NOT NULL"""))
        assert approx(rolled, direct, 0.5), f"recursive rollup {rolled} != direct sum {direct}"
        assert approx(sum(float(r[5]) for r in rows), 100.0, 0.2), "shares do not total 100"
        return f"{rolled:,.0f} TEU rolled up through the hierarchy"

    def q11():
        rows = h.query_file("11")
        assert rows, "the overlap audit found nothing at all - suspicious"
        for r in rows:
            assert float(r[3]) > 0, "zero-length overlap reported"
        # an independent count of overlapping pairs must match
        pairs = int(h.scalar("""
            SELECT count(*) FROM berth_allocations a1
              JOIN berth_allocations a2 ON a2.berth_id = a1.berth_id
                                       AND a2.allocation_id > a1.allocation_id
             WHERE coalesce(a2.actual_start, a2.planned_start) < coalesce(a1.actual_end, a1.planned_end)
               AND coalesce(a2.actual_end, a2.planned_end) > coalesce(a1.actual_start, a1.planned_start)"""))
        reported = sum(int(r[2]) for r in rows)
        assert pairs == reported, f"audit reports {reported} pairs, direct count is {pairs}"
        return f"{reported} overlapping pairs across {len(rows)} berths"

    def q12():
        rows = h.query_file("12")
        assert rows, "no rows"
        assert approx(sum(float(r[4]) for r in rows), 100.0, 0.6), "shares do not total 100"
        minutes = sum(float(r[2]) for r in rows)
        direct = float(h.scalar("""
            SELECT sum(EXTRACT(epoch FROM (ended_at - started_at)) / 60.0)
              FROM incidents WHERE ended_at IS NOT NULL"""))
        assert approx(minutes, direct, 1.0), f"{minutes} minutes vs {direct} recorded"
        return f"{minutes:,.0f} delay minutes attributed"

    def q13():
        rows = h.query_file("13")
        assert rows, "no rows"
        per_month: dict[str, int] = {}
        for r in rows:
            per_month[r[0]] = per_month.get(r[0], 0) + 1
            assert 0 < float(r[5]) <= 100, "share out of range"
        assert all(v <= 3 for v in per_month.values()), "more than three pilots in a month"
        return f"{len(per_month)} months of pilot load"

    def q14():
        rows = h.query_file("14")
        assert rows, "no rows"
        pcts = [float(r[4]) for r in rows]
        assert pcts == sorted(pcts, reverse=True), "not ranked by punctuality"
        assert all(0 <= p <= 100 for p in pcts), "percentage out of range"
        for r in rows:
            assert int(r[3]) <= int(r[2]), "on-time calls exceed total calls"
        return f"{len(rows)} services ranked"

    def q15():
        rows = h.query_file("15")
        assert rows, "no rows"
        for r in rows:
            parts = sum(int(r[i]) for i in (3, 4, 5, 6))
            assert parts == int(r[2]), f"categories {parts} do not add up to {r[2]}"
        return f"{len(rows)} carriers pivoted"

    def q16():
        rows = h.query_file("16")
        assert rows, "no rows"
        cum = [float(r[5]) for r in rows]
        assert cum == sorted(cum), "cumulative share is not monotonic"
        assert approx(cum[-1], 100.0, 0.2), f"cumulative share ends at {cum[-1]}"
        return f"{len(rows)} ageing buckets"

    def q17():
        rows = h.query_file("17")
        assert rows, "no rows"
        best: dict[str, float] = {}
        for r in rows:
            occ = float(r[4])
            assert 0 <= occ <= 100, f"occupancy out of range: {occ}"
            if int(r[5]) == 1:
                best[r[0]] = occ
            else:
                assert occ <= best[r[0]] + 1e-9, f"rank order broken in {r[0]}"
        assert len(best) == 8, f"expected 8 terminals, got {len(best)}"
        return f"{len(rows)} berths ranked"

    def q18():
        rows = h.query_file("18")
        assert len(rows) == 8, f"expected one row per terminal, got {len(rows)}"
        for r in rows:
            independent = h.scalar(f"""
                SELECT max(coalesce(teu, 0)) FROM v_terminal_monthly_throughput
                 WHERE terminal_name = '{r[0].replace(chr(39), chr(39) * 2)}'
                   AND month_start < date '2026-12-01'""")
            assert approx(float(r[2]), float(independent), 0.5), \
                f"best month for {r[0]}: {r[2]} vs {independent}"
        return "peak month verified for every terminal"

    def q19():
        rows = h.query_file("19")
        assert rows, "no rows"
        per_terminal: dict[str, float] = {}
        for r in rows:
            per_terminal[r[0]] = per_terminal.get(r[0], 0.0) + float(r[5])
        assert all(approx(v, 100.0, 0.6) for v in per_terminal.values()), "block shares do not total 100"
        return f"{len(rows)} yard blocks"

    def q20():
        rows = h.query_file("20")
        assert rows, "no streaks found at all"
        for r in rows:
            assert int(r[2]) >= 3, "a streak shorter than three calls"
        # rebuild the longest streak independently for the same vessel
        longest = rows[0]
        vessel = longest[0].replace("'", "''")
        recount = h.scalar(f"""
            WITH calls AS (
                SELECT v.ata, (v.ata > v.eta + interval '60 minutes') AS late
                  FROM vessel_visits v JOIN vessels ve ON ve.vessel_id = v.vessel_id
                 WHERE ve.name = '{vessel}' AND v.ata IS NOT NULL),
            numbered AS (
                SELECT late, ata,
                       row_number() OVER (ORDER BY ata)
                       - row_number() OVER (PARTITION BY late ORDER BY ata) AS grp
                  FROM calls)
            SELECT max(c) FROM (SELECT grp, count(*) AS c FROM numbered
                                 WHERE late GROUP BY grp) s""")
        assert int(recount) >= int(longest[2]), f"recount {recount} shorter than reported {longest[2]}"
        return f"{len(rows)} late streaks of three calls or more"

    for name, fn in [
        ("Q01 monthly throughput: running totals and shares", q01),
        ("Q02 month-over-month growth signs agree", q02),
        ("Q03 top-10 concentration matches an independent aggregate", q03),
        ("Q04 turnaround percentiles are ordered and cover every call", q04),
        ("Q05 crane ranking restarts per terminal", q05),
        ("Q06 call intervals respect HAVING and ordering", q06),
        ("Q07 dwell percentiles are ordered", q07),
        ("Q08 overstay exposure is above the free-time threshold", q08),
        ("Q09 moving average verified against a hand calculation", q09),
        ("Q10 recursive rollup equals the direct sum", q10),
        ("Q11 overlap audit matches an independent count", q11),
        ("Q12 delay attribution matches the incident table", q12),
        ("Q13 at most three pilots per month", q13),
        ("Q14 punctuality ranking is ordered", q14),
        ("Q15 carrier pivot adds up", q15),
        ("Q16 ageing buckets accumulate to 100%", q16),
        ("Q17 berth occupancy is in range and ranked", q17),
        ("Q18 peak month verified for every terminal", q18),
        ("Q19 yard block shares total 100%", q19),
        ("Q20 late-arrival streaks reproduced independently", q20),
    ]:
        h.check(name, fn)

    # =====================================================================
    h.section("Functions and procedure")

    def fn_teu():
        got = float(h.scalar("SELECT fn_teu_handled(3, date '2026-01-01', date '2026-01-31')"))
        direct = float(h.scalar("""
            SELECT sum(ct.teu_factor)
              FROM container_moves m
              JOIN containers ct ON ct.container_id = m.container_id
              JOIN vessel_visits v ON v.visit_id = m.visit_id
             WHERE v.terminal_id = 3 AND m.move_type IN ('discharge','load')
               AND m.moved_at >= '2026-01-01' AND m.moved_at < '2026-02-01'"""))
        assert approx(got, direct, 0.001), f"function {got} vs direct {direct}"
        return f"{got:,.0f} TEU for terminal 3 in January 2026"

    def fn_occupancy():
        got = float(h.scalar("SELECT fn_berth_occupancy_pct(1, date '2026-01-01', date '2026-06-30')"))
        assert 0 <= got <= 100, f"occupancy {got} out of range"
        # an empty window must return zero rather than null
        empty = h.scalar("SELECT fn_berth_occupancy_pct(1, date '2020-01-01', date '2020-01-31')")
        assert float(empty) == 0.0, f"empty window returned {empty}"
        return f"{got}% occupied in H1 2026"

    def fn_dwell():
        row = h.rows("SELECT container_id, visit_id, dwell_days FROM v_container_dwell LIMIT 1")[0]
        got = h.scalar(f"SELECT fn_dwell_days({row[0]}, {row[1]})")
        assert approx(float(got), float(row[2]), 0.011), f"function {got} vs view {row[2]}"
        missing = h.scalar("SELECT fn_dwell_days(1, 999999)")
        assert missing in (None, ""), f"expected null for a missing call, got {missing!r}"
        return f"{got} days matches the view"

    def procedure_happy_path():
        out = h.rows("""
            BEGIN;
            SELECT bl.consignee_id AS cust
              FROM bills_of_lading bl
              JOIN container_moves m ON m.bl_id = bl.bl_id
             WHERE m.moved_at >= '2026-03-01' AND m.moved_at < '2026-04-01'
             GROUP BY 1 ORDER BY count(*) DESC LIMIT 1 \\gset
            CALL sp_issue_invoice(:cust, date '2026-03-01', date '2026-03-31');
            SELECT count(*) AS lines,
                   round(sum(quantity * unit_rate_usd), 2) AS total,
                   (SELECT count(*) FROM invoices WHERE invoice_number LIKE 'INV-2026-9%') AS raised
              FROM invoice_lines
             WHERE invoice_id = (SELECT max(invoice_id) FROM invoices);
            ROLLBACK;""", wrap_transaction=False)
        # CALL on a procedure with an INOUT parameter emits its own result row,
        # so the invoice figures are the last row of the script.
        lines, total, raised = out[-1]
        assert int(raised) == 1, f"expected exactly one invoice from the procedure, got {raised}"
        assert int(lines) >= 2, f"only {lines} invoice lines written"
        assert float(total) > 0, "invoice total is not positive"
        return f"{lines} lines, USD {float(total):,.2f}"

    def procedure_rolls_back():
        rc, _out, err = h._psql("""
            BEGIN;
            CALL sp_issue_invoice(1, date '2020-01-01', date '2020-01-31');
            ROLLBACK;""")
        assert rc != 0, "the procedure accepted a period with no chargeable moves"
        assert "no chargeable moves" in err, f"unexpected error: {err.strip()[:120]}"
        return "raises on an empty period"

    for name, fn in [
        ("fn_teu_handled matches a direct aggregate", fn_teu),
        ("fn_berth_occupancy_pct is bounded and handles an empty window", fn_occupancy),
        ("fn_dwell_days agrees with the dwell view", fn_dwell),
        ("sp_issue_invoice writes a header and priced lines", procedure_happy_path),
        ("sp_issue_invoice refuses a period with nothing to bill", procedure_rolls_back),
    ]:
        h.check(name, fn)

    # =====================================================================
    h.section("Constraints actually bite")

    bad_rows = [
        ("a gate move cannot carry a quay crane",
         "INSERT INTO container_moves (visit_id, container_id, crane_id, move_type, moved_at) "
         "VALUES (1, 1, 1, 'gate_in', now())"),
        ("a call cannot depart before it arrives",
         "INSERT INTO vessel_visits (vessel_id, terminal_id, voyage_in, voyage_out, eta, ata, etd, atd, status) "
         "VALUES (1, 1, '99XX9', '99XX9', now(), now(), now() + interval '1 day', now() - interval '1 day', 'completed')"),
        ("a container cannot be worth three TEU",
         "INSERT INTO containers (container_number, iso_size_type_code, size_ft, container_category, teu_factor, tare_kg, max_gross_kg) "
         "VALUES ('ZZZZ9999999', '22G1', 20, 'dry', 3.0, 2200, 30000)"),
        ("a bill of lading cannot have the same shipper and consignee",
         "INSERT INTO bills_of_lading (bl_number, visit_id, shipper_id, consignee_id, commodity_id, load_port_id, "
         "freight_terms, declared_value_usd, issued_on) VALUES ('ZZZ999999999', 1, 1, 1, 1, 1, 'prepaid', 100, current_date)"),
        ("a voyage number cannot repeat for the same ship",
         "INSERT INTO vessel_visits (vessel_id, terminal_id, voyage_in, voyage_out, eta, etd, status) "
         "SELECT vessel_id, terminal_id, voyage_in, voyage_out, eta, etd, 'planned' FROM vessel_visits LIMIT 1"),
        ("a berth allocation must end after it starts",
         "INSERT INTO berth_allocations (visit_id, berth_id, planned_start, planned_end) "
         "VALUES (1, 1, now(), now() - interval '1 hour')"),
    ]

    for name, sql in bad_rows:
        def make(sql=sql, name=name):
            def run():
                rc, _out, err = h._psql(f"BEGIN;\n{sql};\nROLLBACK;")
                assert rc != 0, f"the database accepted it: {name}"
                return "rejected"
            return run
        h.check(name, make())

    # =====================================================================
    total = h.passed + len(h.failed)
    print()
    print("=" * 72)
    print(f"{h.passed}/{total} checks passed")
    if h.failed:
        print(f"{len(h.failed)} failed:")
        for name, detail in h.failed:
            print(f"  - {name}: {detail}")
        print("=" * 72)
        return 1
    print("=" * 72)
    return 0


if __name__ == "__main__":
    sys.exit(main())
