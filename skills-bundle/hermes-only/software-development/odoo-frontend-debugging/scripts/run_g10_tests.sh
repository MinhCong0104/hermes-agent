#!/bin/bash
# Run g10-qms Odoo tests on the exact content of a git ref, in a throwaway container + DB.
# Usage: [MODULE=<addon>] run_g10_tests.sh <git-ref> <test-tags> [full]
#   run_g10_tests.sh origin/fix/x /g10_stock full                         # whole g10_stock suite
#   run_g10_tests.sh origin/fix/x-prod /g10_stock:TestFoo                 # one class only
#   MODULE=g10_veston_production run_g10_tests.sh HEAD /g10_veston_production full
# "full" installs MODULE with demo, then g10_miti_synchronization in a second -i (old tests use
# product.id_miti). Takes ~6-10 min: run with terminal(background=true, notify_on_complete=true),
# never inside execute_code (300 s cap).
# The local DB container is often stopped (all containers off after a reboot): it is started if
# needed and stopped again afterwards, so the user's machine is left as it was.
set -u
REF=$1; TAGS=$2; FULL=${3:-}
MODULE=${MODULE:-g10_stock}
REPO=${REPO:-/home/doan/PyCharmMiscProject/odoo/g10-qms}
DBC=barett-local-db; NET=barett-local; IMG=odoo-odoo:18; DB=hermes_verify_g10
cd "$REPO"
WAS_RUNNING=$(docker inspect -f '{{.State.Running}}' $DBC)
if [ "$WAS_RUNNING" != true ]; then
  docker start $DBC >/dev/null
  for i in $(seq 20); do docker exec $DBC pg_isready -q && break; sleep 2; done
fi
export PGPASSWORD=$(docker exec $DBC printenv POSTGRES_PASSWORD)
d=$(mktemp -d /tmp/hermes-verify-XXXXXX)
git archive "$REF" | tar -x -C "$d" && chmod -R a+rX "$d"
docker exec $DBC dropdb -U odoo --if-exists $DB 2>/dev/null
# Install order matters for "full": MODULE WITH demo first, then g10_miti_synchronization.
# Installing both in one -i, or miti without demo, breaks on product_template_id_miti_uniq.
if [ -n "$FULL" ]; then INSTALL="echo install_errors=\$(odoo \$A -i $MODULE --without-demo=False --stop-after-init 2>&1 | grep -c ' ERROR '); echo miti_errors=\$(odoo \$A -i g10_miti_synchronization --stop-after-init 2>&1 | grep -c ' ERROR ')"
else INSTALL="echo install_errors=\$(odoo \$A -i $MODULE --stop-after-init 2>&1 | grep -c ' ERROR ')"; fi
echo "== $REF ($(git rev-parse --short "$REF")) module=$MODULE tags=$TAGS"
docker run --rm --name hermes-verify-run --user root --network $NET -v "$d":/mnt/g10:ro,z --entrypoint sh $IMG -c "
  (apt-get update -qq && apt-get install -y -qq unixodbc >/dev/null) >/dev/null 2>&1
  pip install -q --break-system-packages packaging py3o.template==0.10.0 py3o.formats==0.3 xlsx2html==0.4.4 unidecode pandas pyodbc PyJWT docutils 'openpyxl>=3.1.5' >/dev/null 2>&1
  A='--db_host $DBC --db_user odoo --db_password $PGPASSWORD -d $DB --addons-path=/usr/lib/python3/dist-packages/odoo/addons,/mnt/g10'
  $INSTALL
  odoo \$A -u $MODULE --test-enable --test-tags $TAGS --stop-after-init 2>&1 | grep -E 'FAIL:|ERROR:|AssertionError|tests when loading' | tail -8"
docker exec $DBC dropdb -U odoo --if-exists $DB
[ "$WAS_RUNNING" != true ] && docker stop $DBC >/dev/null
rm -rf "$d"; echo "removed $d"
