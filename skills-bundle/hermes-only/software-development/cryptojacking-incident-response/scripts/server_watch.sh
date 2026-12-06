#!/bin/bash
# REMOTE LIVENESS layer — runs on the OPERATOR's machine. Answers exactly one question:
# "does this host still answer SSH?"  Nothing is installed on the hosts.
#
# This is deliberately NOT a resource monitor. Measuring CPU/RAM over SSH reports the login
# itself: an idle box (load 0.12 / 4 cores, 99.3% idle) alerted at "CPU 88%" because
# `top -bn2 -d0.5` sampled shell startup + the probe pipeline saturating one core — the alert
# body even named `ps` as the top process at 100%. Resource thresholds belong on the host
# (scripts/host_watchdog.sh); this layer exists only because a host that dies completely
# cannot page you from inside itself.
#
# Wire to a Hermes cron with no_agent=true (stdout delivered verbatim; empty stdout = silent):
#   cronjob(action='create', schedule='*/30 * * * *', script='server_watch.sh', no_agent=true)
# NOTE: Hermes requires the script under ~/.hermes/scripts/ referenced by BARE FILENAME.

# name|host|port|auth      auth = password, OR a path to a private key file
SERVERS='
app1|10.0.0.1|22|CHANGEME
app2|10.0.0.2|9996|CHANGEME
keyhost|10.0.0.3|9996|/home/user/.ssh/keys/id_ed25519_keyhost
'

check() {  # name host port auth
  local host=$2 port=$3 auth=$4
  if [ -f "$auth" ]; then
    timeout 25 ssh -i "$auth" -o StrictHostKeyChecking=no -o ConnectTimeout=15 \
      -o BatchMode=yes -p "$port" "root@$host" 'echo alive' 2>/dev/null
  else
    timeout 25 sshpass -p "$auth" ssh -o StrictHostKeyChecking=no -o ConnectTimeout=15 \
      -p "$port" "root@$host" 'echo alive' 2>/dev/null
  fi
}

DOWN=""
for s in $SERVERS; do
  [ -z "$s" ] && continue
  IFS='|' read -r n h p a <<< "$s"

  # Retry once after a pause: a single flaky link must not page anyone at 03:00.
  r=$(check "$n" "$h" "$p" "$a")
  [ "$r" = "alive" ] || { sleep 20; r=$(check "$n" "$h" "$p" "$a"); }
  [ "$r" = "alive" ] || DOWN="${DOWN}- **$n** ($h) not responding
"
done

# Silence == every host answered.
[ -n "$DOWN" ] && { echo "SERVERS NOT RESPONDING — $(date '+%d/%m %H:%M')"; echo; echo "$DOWN"; }
exit 0
