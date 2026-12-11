#!/usr/bin/env bash
#
# Run every analytical query in db/analytics and print the result set.
#
#   ./scripts/run_queries.sh              # all queries
#   ./scripts/run_queries.sh 03 17        # just the ones whose file name starts with 03 or 17
#
set -euo pipefail

DB_NAME="${DB_NAME:-portops}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"

if [[ $# -gt 0 ]]; then
    files=()
    for prefix in "$@"; do
        files+=("$PROJECT_DIR"/db/analytics/"$prefix"*.sql)
    done
else
    files=("$PROJECT_DIR"/db/analytics/*.sql)
fi

for file in "${files[@]}"; do
    echo
    echo "================================================================================"
    echo "$(basename "$file")"
    echo "================================================================================"
    psql --quiet -v ON_ERROR_STOP=1 -d "$DB_NAME" -f "$file"
done
