#!/usr/bin/env python3
"""
Generate the ERD from the live database catalog.

Reads tables, columns and foreign keys out of the system catalog, so the
diagram cannot drift away from the schema. Writes docs/erd.dot and renders
docs/erd.png with Graphviz.

    python3 scripts/generate_erd.py --dsn "dbname=portops"
    python3 scripts/generate_erd.py --dsn "dbname=portops" --png docs/erd.png
"""

from __future__ import annotations

import argparse
import subprocess
import sys
from collections import defaultdict

DOMAINS = [
    ("Reference data", "reference",
     ["countries", "ports", "terminals", "berths", "shipping_lines", "vessels",
      "services", "customer_groups", "customers", "commodities"]),
    ("Operations", "operations",
     ["vessel_visits", "berth_allocations", "quay_cranes", "crane_assignments",
      "pilots", "pilot_assignments", "incidents", "containers", "yard_blocks",
      "bills_of_lading", "container_moves", "gate_transactions"]),
    ("Commercial", "commercial",
     ["tariff_items", "invoices", "invoice_lines"]),
]

QUERY = """
SELECT c.relname AS table_name,
       a.attname AS column_name,
       format_type(a.atttypid, a.atttypmod) AS data_type,
       a.attnotnull AS not_null,
       coalesce((SELECT true FROM pg_index i
                  WHERE i.indrelid = c.oid AND i.indisprimary
                    AND a.attnum = ANY (i.indkey)), false) AS is_pk
  FROM pg_class c
  JOIN pg_namespace n ON n.oid = c.relnamespace
  JOIN pg_attribute a ON a.attrelid = c.oid
 WHERE n.nspname = 'public'
   AND c.relkind = 'r'
   AND a.attnum > 0
   AND NOT a.attisdropped
   AND c.relname <> 'schema_migrations'
 ORDER BY c.relname, a.attnum;
"""

FK_QUERY = """
SELECT con.conname,
       src.relname AS src_table,
       (SELECT a.attname FROM pg_attribute a
         WHERE a.attrelid = con.conrelid AND a.attnum = con.conkey[1]) AS src_column,
       tgt.relname AS tgt_table,
       con.conrelid::regclass::text AS src,
       con.confrelid::regclass::text AS tgt
  FROM pg_constraint con
  JOIN pg_class src ON src.oid = con.conrelid
  JOIN pg_class tgt ON tgt.oid = con.confrelid
 WHERE con.contype = 'f'
 ORDER BY src.relname, con.conname;
"""


def psql(dsn: str, sql: str) -> list[list[str]]:
    out = subprocess.run(
        ["psql", dsn, "--quiet", "--csv", "--tuples-only", "-c", sql],
        check=True, capture_output=True, text=True,
    ).stdout
    rows = []
    for line in out.splitlines():
        if line.strip():
            rows.append(next(iter(__import__("csv").reader([line]))))
    return rows


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--dsn", default="dbname=portops")
    ap.add_argument("--dot", default="docs/erd.dot")
    ap.add_argument("--png", default="docs/erd.png")
    args = ap.parse_args()

    columns = psql(args.dsn, QUERY)
    fks = psql(args.dsn, FK_QUERY)

    fk_cols = {(r[1], r[2]) for r in fks}
    by_table: dict[str, list[tuple[str, str, bool, bool]]] = defaultdict(list)
    for table, column, dtype, notnull, is_pk in columns:
        by_table[table].append((column, dtype, notnull == "t", is_pk == "t"))

    lines: list[str] = [
        "digraph erd {",
        '  graph [rankdir=LR, splines=ortho, nodesep=0.35, ranksep=1.1,',
        '         fontname="Helvetica", fontsize=10, bgcolor="white",',
        '         labelloc="t", label=<<B>container-terminal-analytics</B><BR/>'
        '<FONT POINT-SIZE="9">Entity relationship diagram, generated from the catalog'
        '</FONT>>, fontsize=20];',
        '  node [shape=plaintext, fontname="Helvetica", fontsize=9];',
        '  edge [color="#5a6b7b", penwidth=0.9, arrowsize=0.7];',
    ]

    placed = set()
    for title, cluster_name, tables in DOMAINS:
        lines.append(f"  subgraph cluster_{cluster_name} {{")
        lines.append(f'    label=<<B>{title}</B>>; fontsize=13; style="rounded"; '
                     f'color="#9aa7b4"; bgcolor="#f7f9fb"; margin=12;')
        for table in tables:
            if table not in by_table:
                continue
            placed.add(table)
            rows = []
            for column, dtype, notnull, is_pk in by_table[table]:
                badge = "PK" if is_pk else ("FK" if (table, column) in fk_cols else "")
                badge_colour = "#b8860b" if is_pk else "#1f6feb"
                mark = f'<FONT COLOR="{badge_colour}"><B>{badge:>2}</B></FONT>' if badge else "  "
                nullable = "" if notnull else "?"
                rows.append(
                    f'<TR><TD ALIGN="LEFT">{mark}</TD>'
                    f'<TD ALIGN="LEFT"><FONT FACE="Courier">{column}{nullable}</FONT></TD>'
                    f'<TD ALIGN="LEFT"><FONT COLOR="#6a737d" POINT-SIZE="8">{dtype}</FONT></TD></TR>'
                )
            label = (
                f'<<TABLE BORDER="0" CELLBORDER="1" CELLSPACING="0" CELLPADDING="3" BGCOLOR="white">'
                f'<TR><TD COLSPAN="3" BGCOLOR="#e8eef4" ALIGN="LEFT">'
                f'<B>{table}</B></TD></TR>{"".join(rows)}</TABLE>>'
            )
            lines.append(f'    "{table}" [label={label}];')
        lines.append("  }")

    leftovers = [t for t in by_table if t not in placed]
    for table in leftovers:
        rows = "".join(
            f'<TR><TD ALIGN="LEFT">{column}</TD></TR>' for column, _d, _n, _p in by_table[table]
        )
        lines.append(f'  "{table}" [label=<<TABLE BORDER="1" CELLBORDER="0">'
                     f'<TR><TD BGCOLOR="#e8eef4"><B>{table}</B></TD></TR>{rows}</TABLE>>];')

    for conname, src, src_col, tgt, _s, _t in fks:
        # crow's foot: "many" at the referencing table, "one" at the referenced table
        lines.append(
            f'  "{src}" -> "{tgt}" [dir=both, arrowtail=crow, arrowhead=tee, '
            f'tooltip="{conname} ({src_col})"];'
        )

    lines.append("}")
    dot_source = "\n".join(lines) + "\n"

    import os
    os.makedirs(os.path.dirname(args.dot) or ".", exist_ok=True)
    with open(args.dot, "w", encoding="utf-8") as fh:
        fh.write(dot_source)

    if args.png:
        os.makedirs(os.path.dirname(args.png) or ".", exist_ok=True)
        subprocess.run(["dot", "-Tpng", "-Gdpi=110", args.dot, "-o", args.png], check=True)
        print(f"wrote {args.dot} and {args.png} "
              f"({len(by_table)} tables, {len(fks)} foreign keys)")
    else:
        print(f"wrote {args.dot} ({len(by_table)} tables, {len(fks)} foreign keys)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
