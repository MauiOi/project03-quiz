#!/usr/bin/env bash
# Builds the whole database from an empty one. Run from the project root:  ./build.sh
# Connection settings can be overridden, e.g.:  PGPORT=5432 ./build.sh
# On Windows (Git Bash) point PSQL at psql.exe, e.g.:
#   PSQL="/c/Program Files/PostgreSQL/17/bin/psql.exe" ./build.sh
set -euo pipefail
cd "$(dirname "$0")"

export PGHOST="${PGHOST:-localhost}"
export PGPORT="${PGPORT:-5433}"
export PGUSER="${PGUSER:-postgres}"
export PGDATABASE="${PGDATABASE:-quiz_platform}"
PSQL="${PSQL:-psql}"

# Dependency order. More files are added here as they are written.
FILES=(
  sql/00_reset.sql
  sql/01_schema.sql
  sql/02_roles.sql
  sql/04_views.sql
  sql/06_seed.sql
  sql/08_seed_checks.sql
  sql/09_view_demo.sql
  sql/11_functions.sql
  sql/12_triggers.sql
  sql/13_procedures.sql
  sql/14_security.sql
)

for f in "${FILES[@]}"; do
  echo "==> $f"
  "$PSQL" -X -q -v ON_ERROR_STOP=1 -f "$f"
done
echo "Build finished."
