#!/bin/bash
# ir_cron / ir_act_server dropper sweep across every DB on every PG cluster (host + docker),
# plus superuser audit and a LIVE COPY TO PROGRAM exploit test.
#
# Usage:  ssh root@host 'bash -s' < ir_cron_dropper_scan.sh
# Edit the CONFIG block for the target host. Read-only except the exploit probe,
# which tries to create /tmp/pwn_test_probe and is expected to FAIL.
#
# Why a script and not an inline ssh one-liner: nested quotes in the SQL break through
# `ssh '...'`, and a big inline grep/loop blows the 60s foreground timeout.

# ---------------- CONFIG ----------------
HOST_PORT=5433                       # host PG cluster port ('' to skip)
HOST_DBS=""                          # blank = auto-enumerate
DOCKER_PGS="odoo-db vni-postgres"    # postgres container names ('' to skip)
APP_ROLE=odoo                        # role to exploit-test
APP_PASS="${APP_PASS:-}"             # export APP_PASS=... to enable the exploit probe
# ----------------------------------------

# Predicates for a shell/exec dropper hidden in a server action.
# NOTE: %base64% matches Odoo's boilerplate comment on EVERY code action -> always
# print create_uid/write_date/full code before believing a hit.
PAT="s.code ILIKE '%COPY%PROGRAM%' OR s.code ILIKE '%pgrep%' OR s.code ILIKE '%curl%'
  OR s.code ILIKE '%wget%' OR s.code ILIKE '%/tmp/%' OR s.code ILIKE '%/var/tmp/%'
  OR s.code ILIKE '%/dev/shm%' OR s.code ILIKE '%nohup%' OR s.code ILIKE '%base64%'
  OR s.code ILIKE '%os.system%' OR s.code ILIKE '%subprocess%' OR s.code ILIKE '%__import__%'"

SQL_CRON="SELECT c.id||'|'||c.cron_name||'|active='||c.active||'|'||replace(substring(s.code,1,120),chr(10),' ')
 FROM ir_cron c JOIN ir_act_server s ON s.id=c.ir_actions_server_id WHERE $PAT;"

# Server actions NOT attached to a cron - Campaign A also hides here.
SQL_ACT="SELECT s.id||'|'||coalesce(s.name::text,'?')||'|uid='||s.create_uid||'|'||s.write_date||'|'||replace(substring(s.code,1,120),chr(10),' ')
 FROM ir_act_server s WHERE $PAT;"

SQL_SUPER="SELECT rolname FROM pg_roles WHERE rolsuper;"
SQL_DBS="SELECT datname FROM pg_database WHERE NOT datistemplate;"

verdict() { # $1=label $2=output
  if   echo "$2" | grep -q "does not exist"; then echo "  $1: ir_cron=none (non-Odoo DB, clean result)"
  elif [ -z "$2" ];                          then echo "  $1: CLEAN"
  else echo "  $1: !!! REVIEW"; echo "$2" | sed 's/^/        /'; fi
}

echo "===== CLUSTERS ====="
ss -lntp 2>/dev/null | grep -E 'postgres|docker-proxy' | grep -oE ':(54[0-9]{2}) ' | sort -u

if [ -n "$HOST_PORT" ]; then
  echo "===== HOST CLUSTER :$HOST_PORT ====="
  [ -z "$HOST_DBS" ] && HOST_DBS=$(sudo -u postgres psql -p "$HOST_PORT" -d postgres -tAc "$SQL_DBS" 2>/dev/null | grep -v '^postgres$')
  for db in $HOST_DBS; do
    verdict "$HOST_PORT/$db cron" "$(sudo -u postgres psql -p "$HOST_PORT" -d "$db" -tAc "$SQL_CRON" 2>&1)"
    verdict "$HOST_PORT/$db act " "$(sudo -u postgres psql -p "$HOST_PORT" -d "$db" -tAc "$SQL_ACT"  2>&1)"
  done
  echo "  superusers: $(sudo -u postgres psql -p "$HOST_PORT" -d postgres -tAc "$SQL_SUPER" 2>&1 | tr '\n' ' ')"
  echo "  pg_execute_server_program members: $(sudo -u postgres psql -p "$HOST_PORT" -d postgres -tAc \
      "SELECT m.rolname FROM pg_auth_members am JOIN pg_roles r ON r.oid=am.roleid JOIN pg_roles m ON m.oid=am.member WHERE r.rolname='pg_execute_server_program';" 2>&1 | tr '\n' ' ')"
fi

for c in $DOCKER_PGS; do
  echo "===== CONTAINER $c ====="
  # These images rename the bootstrap user; psql -U postgres fails. -d postgres is mandatory.
  u=$(docker exec "$c" env 2>/dev/null | grep -oP 'POSTGRES_USER=\K.*')
  [ -z "$u" ] && { echo "  (cannot read POSTGRES_USER - container down?)"; continue; }
  for db in $(docker exec "$c" psql -U "$u" -d postgres -tAc "$SQL_DBS" 2>/dev/null | grep -v '^postgres$'); do
    verdict "$c/$db cron" "$(docker exec "$c" psql -U "$u" -d "$db" -tAc "$SQL_CRON" 2>&1)"
    verdict "$c/$db act " "$(docker exec "$c" psql -U "$u" -d "$db" -tAc "$SQL_ACT"  2>&1)"
  done
  # Bootstrap superuser per container is EXPECTED - keep, don't "fix".
  echo "  superusers (bootstrap role expected): $(docker exec "$c" psql -U "$u" -d postgres -tAc "$SQL_SUPER" 2>&1 | tr '\n' ' ')"
done

echo "===== PG LOG: COPY TO PROGRAM evidence ====="
grep -ihE 'cannot open|COPY.*PROGRAM|pg_execute_server_program' /var/log/postgresql/*.log 2>/dev/null | tail -10 \
  || echo "  no host pg log hits"

echo "===== LIVE EXPLOIT PROBE (expected: permission denied) ====="
if [ -n "$APP_PASS" ] && [ -n "$HOST_PORT" ]; then
  PGPASSWORD="$APP_PASS" psql -h 127.0.0.1 -p "$HOST_PORT" -U "$APP_ROLE" -d postgres \
    -tAc "COPY (SELECT 1) TO PROGRAM 'id > /tmp/pwn_test_probe';" 2>&1 | head -2
  if [ -f /tmp/pwn_test_probe ]; then
    echo "  !!! FILE CREATED = ROLE $APP_ROLE CAN STILL EXECUTE. Fix: ALTER ROLE $APP_ROLE NOSUPERUSER;"
    rm -f /tmp/pwn_test_probe
  else
    echo "  NO FILE = BLOCKED"
  fi
else
  echo "  skipped (export APP_PASS=... to run). Reading rolsuper is NOT equivalent - run the real probe."
fi
