#!/usr/bin/env bash
#
# Build the database from scratch: schema migrations, then seed data, then
# fresh statistics. Safe to run repeatedly; migrations are recorded in
# schema_migrations and skipped once applied.
#
#   ./scripts/build_db.sh                 # build (or bring up to date)
#   ./scripts/build_db.sh --recreate      # drop the database first
#
# Connection comes from the usual libpq environment variables:
#   PGHOST PGPORT PGUSER PGPASSWORD DB_NAME
#
set -euo pipefail

DB_NAME="${DB_NAME:-portops}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
PSQL=(psql --quiet -v ON_ERROR_STOP=1)

recreate=false
[[ "${1:-}" == "--recreate" ]] && recreate=true

echo "== database: $DB_NAME (host ${PGHOST:-local socket})"

if [[ "$recreate" == true ]]; then
    echo "-- dropping $DB_NAME"
    "${PSQL[@]}" -d postgres -c "DROP DATABASE IF EXISTS \"$DB_NAME\" WITH (FORCE);"
fi

if ! "${PSQL[@]}" -d postgres -tAc \
     "SELECT 1 FROM pg_database WHERE datname = '$DB_NAME';" | grep -q 1; then
    echo "-- creating $DB_NAME"
    "${PSQL[@]}" -d postgres -c "CREATE DATABASE \"$DB_NAME\";"
fi

"${PSQL[@]}" -d "$DB_NAME" -c "
    CREATE TABLE IF NOT EXISTS schema_migrations (
        version    text        PRIMARY KEY,
        applied_at timestamptz NOT NULL DEFAULT now()
    );"

echo "-- migrations"
for file in "$PROJECT_DIR"/db/migrations/*.sql; do
    version="$(basename "$file" .sql)"
    applied="$("${PSQL[@]}" -d "$DB_NAME" -tAc \
        "SELECT 1 FROM schema_migrations WHERE version = '$version';")"
    if [[ "$applied" == "1" ]]; then
        echo "   skip  $version"
        continue
    fi
    echo "   apply $version"
    "${PSQL[@]}" -d "$DB_NAME" -f "$file"
    "${PSQL[@]}" -d "$DB_NAME" -c \
        "INSERT INTO schema_migrations (version) VALUES ('$version');"
done

echo "-- seeds"
for file in "$PROJECT_DIR"/db/seeds/*.sql; do
    echo "   load  $(basename "$file")"
    "${PSQL[@]}" -d "$DB_NAME" -f "$file"
done

echo "-- row counts"
"${PSQL[@]}" -d "$DB_NAME" -c "
    SELECT 'vessel_visits'     AS table_name, count(*) FROM vessel_visits
    UNION ALL SELECT 'container_moves', count(*) FROM container_moves
    UNION ALL SELECT 'bills_of_lading', count(*) FROM bills_of_lading
    UNION ALL SELECT 'gate_transactions', count(*) FROM gate_transactions
    UNION ALL SELECT 'invoices', count(*) FROM invoices
    UNION ALL SELECT 'invoice_lines', count(*) FROM invoice_lines
    UNION ALL SELECT 'incidents', count(*) FROM incidents;"

echo "== done"
