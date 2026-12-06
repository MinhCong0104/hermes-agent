#!/bin/bash
# ON-HOST watchdog — install a templated copy on EACH server, run from that server's own crontab.
# This is the layer that measures resources. Never measure CPU/RAM over SSH from elsewhere:
# a remote probe bills its own login to the host and reports garbage (see host_watchdog notes below).
#
# Install:
#   sed -e "s|__BOT_TOKEN__|$TOKEN|" -e "s|__CHAT_ID__|$CHAT|" -e "s|__SRV_NAME__|web01|" \
#       host_watchdog.sh > /tmp/wd_web01.sh
#   scp /tmp/wd_web01.sh root@host:/root/watchdog.sh
#   ssh root@host 'chmod 700 /root/watchdog.sh &&
#     (crontab -l 2>/dev/null | grep -v watchdog.sh; echo "*/15 * * * * /root/watchdog.sh >/dev/null 2>&1") | crontab -'
#
# PROVE the delivery path once, or you have not deployed a watchdog:
#   ssh root@host 'rm -f /var/tmp/.wd_state; sed "s/^CPU_MAX=85/CPU_MAX=0/" /root/watchdog.sh > /tmp/t.sh; bash /tmp/t.sh; rm -f /tmp/t.sh /var/tmp/.wd_state'
#
# PROVE the process sweep with live bait after ANY change to the filter below. Silence is what a
# broken detector produces too, so absence of alerts is not evidence:
#   mkdir -p /dev/shm/wdt && cp /bin/sleep /dev/shm/wdt/x && setsid nohup /dev/shm/wdt/x 45 &
#   cp /bin/sleep /root/fkd && setsid nohup /root/fkd 45 & sleep 2; rm -f /root/fkd
#   /root/watchdog.sh          # must report BOTH: TMP-EXEC .../wdt/x and DELETED-EXE /root/fkd
#   kill <the two pids>; rm -rf /dev/shm/wdt; ls -Ad /dev/shm/wdt 2>/dev/null || echo CLEAN
# Clean the bait up with kill <pid> — NOT `pkill -f`, which through an ssh payload also matches the
# shell running your command and kills your own session (exit 255, cleanup half-done).
#
# Silence == healthy. Prints/sends nothing when everything is under threshold.

BOT_TOKEN="__BOT_TOKEN__"
CHAT_ID="__CHAT_ID__"
NAME="__SRV_NAME__"

# Baseline these against the host's real steady state BEFORE scheduling.
# A box that idles at 93% RAM needs RAM_MAX above 93, or it pages you forever about a constant.
CPU_MAX=85
RAM_MAX=95
DISK_MAX=85
LOAD_RATIO=2.0                 # alert when load1 > cores * this
STATE=/var/tmp/.wd_state       # dedupe: same alert at most once per DEDUPE_SECS
DEDUPE_SECS=7200

CORES=$(nproc)
LOAD1=$(cut -d' ' -f1 /proc/loadavg)
CPU_IDLE=$(top -bn2 -d0.5 | grep -i '^%Cpu' | tail -1 | sed -E 's/.*[, ]([0-9.]+) id.*/\1/')
RAM_PCT=$(free | awk '/^Mem:/{printf "%.0f", $3/$2*100}')
DISK_PCT=$(df -P / | awk 'NR==2{gsub(/%/,""); print $5}')
CPU_USED=$(awk -v i="${CPU_IDLE:-100}" 'BEGIN{printf "%.0f", 100-i}')
LOAD_HI=$(awk -v l="${LOAD1:-0}" -v c="${CORES:-1}" -v r="$LOAD_RATIO" 'BEGIN{print (l>c*r)?1:0}')

# The two families actually seen in this fleet:
#   1. fileless — binary unlinked from disk but still executing
#   2. /tmp-resident — anything running out of a world-writable dir
SUSPECT=""
for p in $(ls /proc 2>/dev/null | grep -E '^[0-9]+$'); do
  t=$(readlink /proc/$p/exe 2>/dev/null) || continue
  case "$t" in
    *"(deleted)"*)
      # Ownership test beats a name whitelist: a package upgrade legitimately leaves a running
      # binary on a deleted inode, and dpkg/rpm still owns that path. A miner never does.
      # (A name whitelist is both leaky — a miner called `python3` walks through — and lossy:
      #  `*/systemd*` does not cover /usr/bin/systemctl, which cost a daily false positive.)
      # usrmerge trap: dpkg records /sbin/agetty while the kernel reports /usr/sbin/agetty,
      # so ALWAYS try the /usr-stripped form too or every agetty/util-linux upgrade pages you.
      bp="${t% (deleted)}"
      if dpkg -S "$bp" >/dev/null 2>&1 || dpkg -S "${bp#/usr}" >/dev/null 2>&1; then :
      elif command -v rpm >/dev/null 2>&1 && { rpm -qf "$bp" >/dev/null 2>&1 || rpm -qf "${bp#/usr}" >/dev/null 2>&1; }; then :
      else
        SUSPECT="${SUSPECT}DELETED-EXE pid=$p $t cmd=$(tr '\0' ' ' < /proc/$p/cmdline 2>/dev/null | head -c 50)
"
      fi ;;
    /tmp/*|/var/tmp/*|/dev/shm/*)
      SUSPECT="${SUSPECT}TMP-EXEC pid=$p $t cmd=$(tr '\0' ' ' < /proc/$p/cmdline 2>/dev/null | head -c 50)
" ;;
  esac
done

MSGS=""
[ "${CPU_USED:-0}"  -ge "$CPU_MAX" ]  2>/dev/null && MSGS="${MSGS}- CPU ${CPU_USED}%
"
[ "$LOAD_HI" = "1" ]                              && MSGS="${MSGS}- load ${LOAD1} (${CORES} cores)
"
[ "${RAM_PCT:-0}"   -ge "$RAM_MAX" ]  2>/dev/null && MSGS="${MSGS}- RAM ${RAM_PCT}%
"
[ "${DISK_PCT:-0}"  -ge "$DISK_MAX" ] 2>/dev/null && MSGS="${MSGS}- Disk / ${DISK_PCT}%
"
[ -n "$SUSPECT" ]                                 && MSGS="${MSGS}- SUSPICIOUS PROCESSES:
${SUSPECT}"

# Healthy: clear dedupe state so a NEW occurrence alerts immediately, and stay silent.
[ -z "$MSGS" ] && { rm -f "$STATE"; exit 0; }

# Re-send only if the alert content changed, or DEDUPE_SECS elapsed.
SIG=$(printf '%s' "$MSGS" | md5sum | cut -c1-16)
NOW=$(date +%s)
if [ -f "$STATE" ]; then
  OLD_SIG=$(cut -d' ' -f1 "$STATE"); OLD_TS=$(cut -d' ' -f2 "$STATE")
  [ "$SIG" = "$OLD_SIG" ] && [ $((NOW - OLD_TS)) -lt "$DEDUPE_SECS" ] && exit 0
fi
echo "$SIG $NOW" > "$STATE"

TOP=$(ps -eo pcpu=,pmem=,user=,comm= --sort=-pcpu | head -3 \
      | awk '{printf "%s%% cpu %s%% ram %s %s\n", $1, $2, $3, $4}')

# Reading the alert: if the top process is ps/top/sshd/bash, you are looking at the collector,
# not an intruder. Verify on the box before acting.
TEXT="ALERT: ${NAME}  ($(date '+%d/%m %H:%M'))

${MSGS}
Top CPU:
${TOP}"

curl -s --max-time 20 -X POST \
  "https://api.telegram.org/bot${BOT_TOKEN}/sendMessage" \
  --data-urlencode "chat_id=${CHAT_ID}" \
  --data-urlencode "text=${TEXT}" \
  -o /dev/null
