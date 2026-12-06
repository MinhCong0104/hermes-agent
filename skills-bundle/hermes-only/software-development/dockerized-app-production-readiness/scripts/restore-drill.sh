#!/usr/bin/env bash
# Full restore drill on an ISOLATED stack (own project name, volumes, port). Never touches the dev stack.
# Edit SRC and the seed SQL. Expects: images already built (contacthub-api:local etc.), scripts/{backup,restore}.sh.
set -euo pipefail
SRC=${SRC:?path to the repo}
D=/tmp/app-drill
rm -rf "$D"; mkdir -p "$D"
cp -r "$SRC/scripts" "$SRC/docker-compose.yml" "$SRC/infra" "$D/"
cat > "$D/.env" <<EOF
COMPOSE_PROJECT_NAME=appdrill
POSTGRES_PASSWORD=$(openssl rand -hex 16)
HTTP_PORT=18080
SEED_ADMIN_EMAIL=drill@example.com
SEED_ADMIN_PASSWORD=drill-password-123
EOF
cd "$D"
q() { docker compose exec -T postgres sh -c "psql -U \"\$POSTGRES_USER\" -d \"\$POSTGRES_DB\" -Atc \"$1\"" < /dev/null; }
docker compose up -d --wait postgres redis >/dev/null 2>&1
docker compose run --rm migrate >/dev/null 2>&1
docker compose up -d --wait --no-build api worker >/dev/null 2>&1
org=$(q "select id from organizations limit 1")
seed() { q "insert into contacts (id, organization_id, display_name, source, created_at, updated_at) select gen_random_uuid(), '$org', '$1 '||g, 'manual', now(), now() from generate_series(1,$2) g" >/dev/null; }
seed before 50; echo "before backup: $(q 'select count(*) from contacts')"
scripts/backup.sh
dump=$(ls -t backups/*.dump | head -1)
seed after 7; echo "after writes: $(q 'select count(*) from contacts')"
db=$(docker compose exec -T postgres sh -c 'printf %s "$POSTGRES_DB"' < /dev/null)
echo "$db" | scripts/restore.sh "$dump" 2>&1 | tail -2
echo "after restore: $(q 'select count(*) from contacts') (want 50), 'after' rows: $(q "select count(*) from contacts where display_name like 'after%'") (want 0)"
docker compose exec -T api node -e "fetch('http://127.0.0.1:3000/api/v1/ready').then(r=>r.text()).then(console.log)" < /dev/null
docker compose down -v >/dev/null 2>&1; rm -rf "$D"
