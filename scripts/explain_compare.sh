#!/usr/bin/env bash
#
# Before/after index comparison.
#
# Two queries are measured with EXPLAIN (ANALYZE, BUFFERS) twice: once with the
# analytics indexes in place, and once with the three demo indexes dropped.
# The indexes are recreated afterwards, so the database is left exactly as it
# was found.
#
#   ./scripts/explain_compare.sh            # print both plans
#   ./scripts/explain_compare.sh > out.txt  # save the evidence
#
set -euo pipefail

DB_NAME="${DB_NAME:-portops}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
PSQL=(psql --quiet -v ON_ERROR_STOP=1 -d "$DB_NAME")

DEMO_INDEXES=(
    container_moves_moved_at_idx
    container_moves_container_type_time_idx
    vessel_visits_terminal_ata_idx
)

QUERIES=(
    "Q09 daily cargo moves and 7-day moving average|$PROJECT_DIR/db/analytics/09_daily_moves_moving_average.sql"
    "Selective lookup: one terminal, one month of discharge moves|$PROJECT_DIR/docs/index_demo_query.sql"
)

run_plan() {
    local label="$1" file="$2"
    echo "---- $label"
    # The query file may end with a semicolon; EXPLAIN wants a statement, so the
    # trailing semicolon is stripped and the plan is run as a single statement.
    "${PSQL[@]}" -c "EXPLAIN (ANALYZE, BUFFERS, TIMING) $(sed -e 's/;[[:space:]]*$//' "$file")" \
        | sed -e 's/[[:space:]]*$//'
    echo
}

echo "=============================================================================="
echo "EXPLAIN (ANALYZE, BUFFERS) before and after the analytics indexes"
echo "database: $DB_NAME"
echo "=============================================================================="

for entry in "${QUERIES[@]}"; do
    name="${entry%%|*}"
    file="${entry##*|}"
    echo
    echo "##############################################################################"
    echo "# $name"
    echo "##############################################################################"
    run_plan "AFTER: with indexes" "$file"

    for idx in "${DEMO_INDEXES[@]}"; do
        "${PSQL[@]}" -c "DROP INDEX IF EXISTS $idx;"
    done
    run_plan "BEFORE: demo indexes dropped" "$file"

    echo "---- recreating the dropped indexes"
    "${PSQL[@]}" -f "$PROJECT_DIR/db/migrations/004_analytics_indexes.sql" >/dev/null
    "${PSQL[@]}" -c "ANALYZE container_moves; ANALYZE vessel_visits;"
    echo
done

echo "All demo indexes are back in place."
