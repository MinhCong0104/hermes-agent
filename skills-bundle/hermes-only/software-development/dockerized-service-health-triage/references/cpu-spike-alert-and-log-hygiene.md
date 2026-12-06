# CPU-spike watchdog alert on an Odoo host + log rotation for a bind-mounted Odoo log

Trigger: a pushed alert like `🚨 CANH BAO: <host> (dd/mm HH:MM) - CPU 95%` with a "Top CPU" list
(watchdog script on the server, cron */15, posts to Telegram). The alert is a *snapshot*; by the time
you look, the spike is usually gone. The job is: is it still happening, what caused it, is there a
background problem worth fixing. Ends in a numbered menu; no fixes in the same turn.

## 1. Current state first (one SSH call)
```bash
uptime; nproc
ps -eo pid,user,pcpu,pmem,etime,args --sort=-pcpu | head -12 | sed -E 's/--db_password [^ ]+/--db_password ***/' | cut -c1-200
docker stats --no-stream --format "{{.Name}} {{.CPUPerc}} {{.MemUsage}}" | sort -k2 -rn | head
top -bn2 -d1 | grep '^%Cpu' | tail -1          # real instant CPU; ps %cpu is lifetime average
```
- `ps %CPU` = average over the process lifetime. Two odoo procs at ~16% for 10h are the **background
  load**, not the spike. Do not report them as the cause.
- Mask `--db_password` in the same command: Odoo images often pass it on the command line.
- Map the PIDs: `docker top <c> -o pid,ppid,pcpu,etime,args`. The two busy children with the same
  start time as the HTTP workers but a separate role are usually the cron threads (`max_cron_threads`).

## 2. Find the spike in the Odoo log (by timestamp, not by grep for ERROR)
Container logs (`docker logs`) usually contain only entrypoint noise; the real log is `logfile=` in
odoo.conf (`grep -E '^log' /etc/odoo/*.conf` inside the container). Server TZ is usually UTC while
the alert is local (+7): convert before slicing.
```bash
F=/var/log/odoo/server.log; T=$(mktemp)
tail -c 300000000 $F | grep -E "^2026-10-12 19:4[3-8]" > $T      # tail -c: log can be GBs
cut -c12-16 $T | uniq -c | sort -rn | head                         # lines per minute -> spike minute
grep -vE "ir_qweb: Found deprecated" $T | cut -c25-200 | sed "s/[0-9]\{4,\}/N/g" | sort | uniq -c | sort -rn | head
cut -d" " -f3 $T | sort | uniq -c | sort -rn | head                # which worker PIDs logged
```
Signature seen: every worker logging `Missing license key in manifest` + hundreds of
`ir_qweb: Found deprecated directive` in the same second = **all workers reloaded the registry at
once** (module install/upgrade from UI, or a global cache invalidation). Spike lasts ~1 min and clears
by itself. Confirm no module was upgraded: `select name, write_date from ir_module_module where
write_date > now()-interval '8 hours'`.

## 3. Background issues worth listing (each one line in the menu)
- Prod container started with `--dev=xml,qweb` and/or `-u mod1,mod2,...` in its command line
  (`docker inspect` args / `ps`). `--dev` makes views reload from disk; `-u` re-upgrades modules on every
  restart. Fixing = recreate/restart prod → ask for a time window.
- Many crons at 1–3 minute intervals (`select id, cron_name, interval_number, interval_type from
  ir_cron where active and interval_type='minutes'`) = the steady CPU floor.
- `idle in transaction` sessions held for minutes by a cron (`pg_stat_activity`, join the query text
  to `ir_cron_progress where cron_id=N`).
- A webhook controller logging ERROR hundreds of times per day — count per hour with
  `grep webhook ... | cut -c1-13 | uniq -c`.
- A multi-GB `server.log` with no rotation.

psql over SSH: use `bash -s <<'EOF'` heredoc and `sudo -u postgres psql` from `cd /tmp` (avoids the
"could not change directory to /root" noise and quoting hell with `regexp_replace`). Remote hosts
often lack `rg` — use `grep` there.

### 3b. A cron that "holds a transaction for minutes" is usually back-to-back, not stuck
Seen on `vtt-prod` cron 57 (`_cron_create_stage_tasks`, every 3 min). Prove it before calling it a hang:
- `ir_cron_progress where cron_id=N` rows are created every ~3–7 min with ~0 s duration (they record
  the dispatch, not the run) — useless for timing. `lastcall`/`nextcall` frozen while it runs.
- Sample `pg_stat_activity` every 2 s for ~4 min, keep first/last row per pid: the cron pid's
  `xact_start` age climbed 34 s → 178 s inside ONE run → run ≈ interval → the cron thread never idles.
- `pg_stat_user_tables` `seq_scan`/`idx_scan` in the millions/billions on a ~60k-row table = N+1 loop.
Root-cause shape in code: `search()` all in-progress records (44k) then 2–5 `search()` per record
inside the loop, most of which return nothing (count the hit rate in SQL: e.g. only 375/44k leads had a
pending task, 0 had a wrong-user task). Proposed fix pattern (needs user approval — prod code):
prefetch with 2–3 grouped queries before the loop, one bulk UPDATE for the "fix wrong user" branch,
filter out no-op stage types in the domain, and commit per batch via the Odoo 18 cron progress API.
Offer: (1) fix + compare output on a DB copy, (2) stretch the interval as a stopgap (prod write),
(3) audit sibling crons written the same way first.

## 4. Rotating a bind-mounted Odoo log without restarting Odoo
Odoo's `netsvc` uses `WatchedFileHandler` for `logfile=` → it reopens the file when it is renamed.
So host-side logrotate **without `copytruncate`** works and needs no restart.
1. Find the host path: `docker inspect <c> --format '{{range .Mounts}}{{.Source}} -> {{.Destination}}{{"\n"}}{{end}}'`
   (`/opt/.../logs -> /var/log/odoo`).
2. Confirm the handler: `grep -n WatchedFileHandler /usr/lib/python3/dist-packages/odoo/netsvc.py`.
3. `/etc/logrotate.d/<name>`:
   ```
   /opt/<project>/logs/server.log {
       daily
       maxsize 200M
       rotate 14
       compress
       delaycompress
       missingok
       notifempty
       create 0644 root root
       dateext
       dateformat -%Y%m%d-%s
   }
   ```
   `dateformat` with `%s` lets `maxsize` rotate more than once a day without name clashes.
4. `logrotate -d <file>` (dry run) → `logrotate -f <file>` → wait ~90s → verify:
   new `server.log` is growing with fresh timestamps, container `StartedAt` unchanged, `/web/login` 200,
   and `/var/lib/logrotate/status` has the entry. Runs automatically via the host `logrotate.timer`.
The first rotated file stays uncompressed until the next cycle (`delaycompress`); mention it and
offer to gzip now only if disk is tight.
