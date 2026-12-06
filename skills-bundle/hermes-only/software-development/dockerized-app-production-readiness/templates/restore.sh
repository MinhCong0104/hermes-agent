#!/usr/bin/env bash
#   scripts/restore.sh --verify backups/X.dump   restore into scratch DB, compare counts, drop (touches nothing live)
#   scripts/restore.sh backups/X.dump            REPLACE live DB: asks DB name, safety backup, stop api+worker, restore, migrate, start
set -euo pipefail
cd "$(dirname "$0")/.."
verify=0; [[ "${1:-}" == "--verify" ]] && { verify=1; shift; }
file="${1:?usage: scripts/restore.sh [--verify] backups/X.dump}"
[[ -f "$file" ]] || { echo "no such file: $file" >&2; exit 1; }
[[ -f "$file.sha256" ]] && { (cd "$(dirname "$file")" && sha256sum -c --quiet "$(basename "$file").sha256") || { echo "checksum mismatch" >&2; exit 1; }; }

pg() { docker compose exec -T postgres sh -c "$1" < /dev/null; }   # never eat stdin (the prompt below)
restore_into() { docker compose exec -T postgres sh -c "pg_restore -U \"\$POSTGRES_USER\" -d $1 --no-owner --no-acl --exit-on-error --single-transaction"; }
db="$(pg 'printf %s "$POSTGRES_DB"')"
TABLES="users contacts audit_logs _prisma_migrations"   # EDIT: key tables
counts() { for t in $TABLES; do printf '%s %s\n' "$t" "$(pg "psql -U \"\$POSTGRES_USER\" -d $1 -Atc 'select count(*) from public.$t'")"; done; }

if (( verify )); then
  s="${db}_restore_check"
  pg "dropdb -U \"\$POSTGRES_USER\" --if-exists --force $s && createdb -U \"\$POSTGRES_USER\" $s"
  trap 'pg "dropdb -U \"\$POSTGRES_USER\" --if-exists --force $s" || true' EXIT
  restore_into "$s" < "$file"
  paste <(counts "$db") <(counts "$s" | cut -d' ' -f2) | awk '{ printf "%-20s %7s %9s%s\n", $1, $2, $3, ($2 == $3 ? "" : "  (changed since backup)") }'
  echo "restore check ok"; exit 0
fi

echo "This replaces database '$db' with $file."
read -r -p "Type the database name to continue: " answer
[[ "$answer" == "$db" ]] || { echo aborted; exit 1; }
scripts/backup.sh < /dev/null
docker compose stop api worker < /dev/null
pg "dropdb -U \"\$POSTGRES_USER\" --force $db && createdb -U \"\$POSTGRES_USER\" $db"
restore_into "$db" < "$file" || { echo "restore FAILED; api/worker left stopped; newest backups/ file = pre-restore state" >&2; exit 1; }
docker compose run --rm -T migrate < /dev/null      # EDIT: migration service name
docker compose up -d --wait api worker < /dev/null
echo "restore ok"
