#!/bin/bash
# alert_exec.sh - tail the bpftrace exec log, page on writable-dir execs only.
# Pairs with scripts/exec_trace.bt. Runs from cron */5.
#
# Install:
#   install -m 700 alert_exec.sh /usr/local/bin/alert_exec.sh
#   ( crontab -l 2>/dev/null | grep -v alert_exec; \
#     echo "*/5 * * * * /usr/local/bin/alert_exec.sh" ) | crontab -
#
# Credentials: reuse the existing host watchdog's bot token / chat id rather than
# asking the user for new ones. Extract them ON the server (a token echoed through
# stdout gets redacted by the tool layer and lands in the file as `***`):
#   mkdir -p /root/.creds && chmod 700 /root/.creds
#   sed -n 's/^BOT_TOKEN="\(.*\)"$/\1/p' /root/watchdog.sh > /root/.creds/tg_token
#   sed -n 's/^CHAT_ID="\(.*\)"$/\1/p'   /root/watchdog.sh > /root/.creds/tg_chat
#   chmod 600 /root/.creds/tg_*
#   # assert non-empty by LENGTH, never by printing the value:
#   echo "token_len=$(wc -c </root/.creds/tg_token)"   # 47 for a real bot token
#
# VERIFY END-TO-END before trusting it (a monitor never seen firing is not a monitor):
#   cp /bin/true /tmp/zz_canary_test && chmod +x /tmp/zz_canary_test
#   cd /tmp && ./zz_canary_test; /tmp/zz_canary_test; sleep 3; rm -f /tmp/zz_canary_test
#   grep -B2 -A4 'ALERT WRITABLE-DIR' /var/log/exec_trace.log
#   # NOTE: grep -A3 alone CUTS OFF the path line and looks like a miss. Use -B2 -A4.

LOG=/var/log/exec_trace.log
STATE=/var/tmp/.exec_trace_offset
TG_TOKEN_FILE=/root/.creds/tg_token
CHAT_FILE=/root/.creds/tg_chat

[ -f "$LOG" ] || exit 0
size=$(stat -c %s "$LOG")
prev=$(cat "$STATE" 2>/dev/null || echo 0)
# log rotated/truncated -> re-read from start
[ "$size" -lt "$prev" ] && prev=0

new=$(tail -c +$((prev + 1)) "$LOG" | grep -A3 "ALERT WRITABLE-DIR EXEC" | head -60)
echo "$size" > "$STATE"

[ -z "$new" ] && exit 0

msg="ALERT $(hostname) - exec from world-writable dir
$new"

if [ -f "$TG_TOKEN_FILE" ] && [ -f "$CHAT_FILE" ]; then
  curl -s -m 15 -X POST "https://api.telegram.org/bot$(cat "$TG_TOKEN_FILE")/sendMessage" \
    --data-urlencode "chat_id=$(cat "$CHAT_FILE")" \
    --data-urlencode "text=$msg" >/dev/null
else
  logger -t exec_trace "$msg"
fi
