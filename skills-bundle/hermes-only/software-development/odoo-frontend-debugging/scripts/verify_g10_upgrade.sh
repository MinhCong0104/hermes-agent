#!/bin/bash
# Prove a g10-qms migration script actually runs: install MODULE at OLD_REF, seed data with an
# `odoo shell` script, upgrade to NEW_REF, then run a check script that prints HERMES_VERIFY_OK.
# A plain test run only does a fresh -i, where migrations/<version>/ scripts never execute.
# Usage: verify_g10_upgrade.sh <old-ref> <new-ref> <module> <seed.py> <check.py>
#   verify_g10_upgrade.sh upstream/dev HEAD g10_veston_production /tmp/x/seed.py /tmp/x/check.py
# seed.py must env.cr.commit(); check.py should assert and print HERMES_VERIFY_OK.
# Bump the manifest version in NEW_REF, or the migration folder is ignored.
# ~5 min: run with terminal(background=true, notify_on_complete=true).
set -u
OLD=$1; NEW=$2; MODULE=$3; SEED=$4; CHECK=$5
REPO=${REPO:-/home/doan/PyCharmMiscProject/odoo/g10-qms}
DBC=barett-local-db; NET=barett-local; IMG=odoo-odoo:18; DB=hermes_verify_g10
cd "$REPO"
WAS_RUNNING=$(docker inspect -f '{{.State.Running}}' $DBC)
if [ "$WAS_RUNNING" != true ]; then
  docker start $DBC >/dev/null
  for i in $(seq 20); do docker exec $DBC pg_isready -q && break; sleep 2; done
fi
PW=$(docker exec $DBC printenv POSTGRES_PASSWORD)
d=$(mktemp -d /tmp/hermes-verify-XXXXXX); mkdir -p "$d/old" "$d/new"
git archive "$OLD" | tar -x -C "$d/old"; git archive "$NEW" | tar -x -C "$d/new"
cp "$SEED" "$d/seed.py"; cp "$CHECK" "$d/check.py"; chmod -R a+rX "$d"
# Inner script as a file: avoids nested-quote escaping of $A/$PGPASSWORD through sh -c.
cat > "$d/inner.sh" <<EOF
(apt-get update -qq && apt-get install -y -qq unixodbc >/dev/null) >/dev/null 2>&1
pip install -q --break-system-packages packaging py3o.template==0.10.0 py3o.formats==0.3 xlsx2html==0.4.4 unidecode pandas pyodbc PyJWT docutils 'openpyxl>=3.1.5' >/dev/null 2>&1
B="--db_host $DBC --db_user odoo --db_password \$PGPASSWORD -d $DB"
P=/usr/lib/python3/dist-packages/odoo/addons
odoo \$B --addons-path=\$P,/v/old -i $MODULE --stop-after-init > /tmp/old.log 2>&1
echo old_install_errors=\$(grep -c " ERROR \| CRITICAL " /tmp/old.log)
odoo shell \$B --addons-path=\$P,/v/old --no-http < /v/seed.py 2>&1 | grep -E "SEED|Error"
odoo \$B --addons-path=\$P,/v/new -u $MODULE --stop-after-init > /tmp/new.log 2>&1
echo upgrade_errors=\$(grep -c " ERROR \| CRITICAL " /tmp/new.log)
odoo shell \$B --addons-path=\$P,/v/new --no-http < /v/check.py 2>&1 | grep -E "HERMES_VERIFY_OK|Error"
EOF
docker exec $DBC dropdb -U odoo --if-exists $DB 2>/dev/null
echo "== $MODULE: $OLD ($(git rev-parse --short "$OLD")) -> $NEW ($(git rev-parse --short "$NEW"))"
docker run --rm --name hermes-verify-run --user root --network $NET -e PGPASSWORD="$PW" \
  -v "$d":/v:ro,z --entrypoint sh $IMG /v/inner.sh
docker exec $DBC dropdb -U odoo --if-exists $DB
[ "$WAS_RUNNING" != true ] && docker stop $DBC >/dev/null
rm -rf "$d"; echo "removed $d"
