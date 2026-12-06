#!/bin/bash
# Post-cutover health probe for migrated Odoo/Docker apps.
# Run ON THE TARGET HOST. Answers, in one shot, every question that came up
# repeatedly after cutover: is it up, does it reach the DB, what does the REAL
# log say, are slots exhausted, did malware ride along in the dump.
#
# Usage: bash post-cutover-check.sh <pgport> "<container>:<httpport>:<db>:<confdir>" ...
#   bash post-cutover-check.sh 5433 \
#     cholessennew15:1101:enmed:/root/odoo/odoo15_enmed \
#     greenlifepharma15:1108:greenlifepharma:/root/odoo/odoo15_greenlifepharma \
#     37_rovajsc:9001:rovajsc:/root/odoo/odoo15_rovajsc

PGPORT="${1:?pg port required}"; shift
[ $# -eq 0 ] && { echo "no app specs given"; exit 1; }

echo "=== containers (ps -a: catches Exited(0) after a batch restart) ==="
docker ps -a --format '{{.Names}} | {{.Status}}' | grep -E "$(echo "$@" | tr ' ' '\n' | cut -d: -f1 | paste -sd'|')"

echo
echo "=== connection slots ==="
used=$(sudo -u postgres psql -p "$PGPORT" -tA -c "SELECT count(*) FROM pg_stat_activity")
max=$(sudo -u postgres psql -p "$PGPORT" -tA -c "SHOW max_connections")
echo "in use: $used / $max"
[ "$used" -gt $(( max * 80 / 100 )) ] && echo "!! >80% of slots used - expect 'remaining connection slots are reserved'"
sudo -u postgres psql -p "$PGPORT" -tA -c \
  "SELECT datname||' -> '||count(*) FROM pg_stat_activity WHERE datname IS NOT NULL GROUP BY 1 ORDER BY count(*) DESC"

for spec in "$@"; do
  IFS=: read -r cont port db confdir <<< "$spec"
  echo
  echo "=== $cont (port $port, db $db) ==="

  # HTTP via the public Host header - plain 127.0.0.1 curl misleads on web.base.url
  ip=$(hostname -I | awk '{print $1}')
  code=$(curl -s -o /dev/null -w '%{http_code}' -L --max-redirs 5 --max-time 20 \
         -H "Host: ${ip}:${port}" "http://127.0.0.1:${port}/web/login")
  echo "http: $code   (200/303/302 ok; 000 = container down)"

  # object ownership - the -O --no-owner aftermath
  owner=$(sudo -u postgres psql -p "$PGPORT" -d "$db" -tA -c \
          "SELECT tableowner FROM pg_tables WHERE tablename='ir_module_module'" 2>/dev/null)
  echo "ir_module_module owner: ${owner:-<unreadable>}   (must NOT be 'postgres')"

  # real errors live in the configured logfile, not docker logs
  logfile=$(grep -E '^logfile' "$confdir/config/odoo.conf" 2>/dev/null | cut -d= -f2 | tr -d ' ')
  hostlog="$confdir/config/$(basename "$logfile")"
  if [ -f "$hostlog" ]; then
    echo "--- last FATAL/permission/slot errors in $hostlog ---"
    grep -iE 'FATAL|permission denied|InsufficientPrivilege|remaining connection slots' "$hostlog" \
      | tail -3 || echo "(none)"
  else
    echo "(no host-side logfile found; falling back to docker logs)"
    docker logs --since 10m "$cont" 2>&1 | grep -v "Running as user" | tail -3
  fi

  # malware cron that rode along inside the dump
  bad=$(sudo -u postgres psql -p "$PGPORT" -d "$db" -tA -c \
    "SELECT count(*) FROM ir_cron c JOIN ir_act_server s ON s.id=c.ir_actions_server_id
     WHERE c.active=true AND (s.code ILIKE '%COPY%PROGRAM%' OR s.code ILIKE '%pgrep%'
        OR s.code ILIKE '%/var/tmp/%')" 2>/dev/null)
  echo "active malware-shaped ir_cron rows: ${bad:-?}   (must be 0)"
done

echo
echo "=== dropped payloads (miner rides along in the dump) ==="
ls -la /var/tmp/ 2>/dev/null | grep -E '\.odoo_pg|\.bg_|rsyslogd|\.wp-client' || echo "clean"
echo
echo "=== host ==="
uptime; free -h | head -2; df -h / | tail -1
