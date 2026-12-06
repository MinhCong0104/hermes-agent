---
name: odoo-docker-migration
description: Migrate Dockerized Odoo apps (container + PostgreSQL DB + filestore) between Linux servers with minimal downtime, or stand up a new Odoo from a git repo on an existing fleet host (capacity survey, sibling-copied compose). Covers pg_dump/pg_restore across PG versions, installing a second PG cluster side-by-side (e.g. PG14 next to PG17), non-public DB binding for Docker containers, cutover order, and rollback windows. Also applies to any Docker app + Postgres + data-dir move.
---

# Odoo/Docker app + DB migration between servers

## When to use
Moving one or more Dockerized Odoo instances (or any Docker app with Postgres + a data directory) from server A → server B, including the database.

**Recon + access front half of a multi-app consolidation** (several Odoo on a shared PG, source
firewalled from you but reachable from the target over the LAN, `POSTGRES_USER` discovery instead of a
`postgres` role, same-login-different-box trap, quote-safe remote SQL, domains terminating on the
source's own nginx): `references/multi-odoo-consolidation-survey.md`.

## Phase order (proven)
1. **Prep (source, non-destructive)**: backup configs, verify roles/DBs/sizes, `pg_dump -Fc` each DB while apps run (no read lock).
2. **Target DB**: install PG cluster on target, create roles (NOSUPERUSER!) + DBs, `pg_restore -O --no-owner`, verify row counts vs source (`res_partner`, `sale_order`).
3. **Move data**: `docker save`/`docker load` image, rsync filestore (round 1 while apps run, delta round right before cutover), rewrite odoo.conf.
4. **Cutover per app**: stop old container → final dump + restore → rsync delta (**re-apply config edits after; see pitfall**) → start new container (replicate old container's command) → verify `curl -sI :port/web/login` = 200 + logs have 0 auth/FATAL errors + `numbackends > 0` → **update `web.base.url` to new IP:port** → restart. One app at a time. NEVER run two instances against one DB (double-cron).
5. **Finalize after ≥1 week stable**: drop source DBs, delete old containers/dumps. After this, rollback is impossible — mandate periodic backups on target first.

## New instance on a fleet host (no source DB) — quick traps
Full flow in `references/new-instance-on-existing-host.md` (§4b–4d). Most costly:
- Sibling `entrypoint.sh` pins `-d <sibling-db>` + `--dev=xml,qweb`; new compose network lands on `192.168.x.0/20` outside the PG firewall → pin `172.16.0.0/24` + pg_hba `<db>,postgres`.
- Fresh `-i` of a repo that only ever ran upgraded hits source bugs (missing depends, report SQL views reading later-module columns, menu.xml order). Take the module list from the prod running the same code.
- Before dropping a module the user "doesn't need", list its dependents and ask (voip → erpx_eholding).

## Rollback window
Until Phase 5, rollback = `docker start <old>` on source (its DB is untouched). Document this window explicitly for the user.

## Pitfalls (all hit in practice)
- **PGDG `apt install postgresql-N` may NOT create a cluster** when another major version already runs. `pg_lsclusters` shows nothing new. Fix: `pg_createcluster --port 5433 --start 14 main`. Port auto-assignment isn't guaranteed either — pass `--port` explicitly.
- **`sudo -u postgres` from /root** → "could not change directory to /root: Permission denied" noise, and pg_dump can't write to /root. Do `cd /tmp` first, dump into /tmp, then `mv` to /root as root.
- **Non-public DB that containers can still reach**: `listen_addresses = '127.0.0.1,172.17.0.1'` (loopback + docker bridge — pure localhost is NOT reachable from containers using bridge networking). Then firewall: `iptables -I INPUT -p tcp --dport 5433 -s 172.16.0.0/12 -j ACCEPT`, `-I ... -i lo -j ACCEPT`, `-A ... -j DROP`. App conf: `db_host = 172.17.0.1`.
- **`pg_restore -O --no-owner`** always — source roles were often superuser/miscreated; avoids owner-mismatch errors. Create target roles as NOSUPERUSER (superuser DB roles enable `COPY TO PROGRAM` cryptomining, seen in the wild).
- **`-O --no-owner` leaves every object owned by `postgres`, so the app role hits `permission denied` — fix ownership after EVERY restore (including the final cutover one).** This is the worst delayed-blast-radius pitfall because it hides well: container is Up, `curl` returns 200/302, `numbackends > 0`, `docker logs` looks clean — but the browser shows **Internal Server Error**. The real errors live in the path `logfile` points to (e.g. `/root/odoo/<app>/config/odoo.log`), NOT `docker logs`: `ERROR: permission denied for table ir_module_module`, `Failed to load registry`, `WorkerCron ... psycopg2.errors.InsufficientPrivilege`. Run `scripts/fix-db-owner.sh` (loops tables/sequences/views + `ALTER SCHEMA public OWNER`), then restart containers. `REASSIGN OWNED BY postgres TO <role>` does NOT work — Postgres refuses (`objects owned by role postgres ... required by the database system`). Verify: `SELECT tableowner FROM pg_tables WHERE tablename='ir_module_module'` = app role.
- **`docker logs` is useless when odoo.conf sets `logfile`** — Odoo writes to that file and `docker logs` shows only `Running as user 'root' is a security risk.` spam. Always `tail` the configured `logfile` on the host before concluding "0 errors".
- **`pkill -HUP dockerd` / `docker daemon reload` are not needed for Odoo config changes** — restart the container, not Docker itself.
- **Restore as the `postgres` OS user needs read access to dump files** — `chown postgres /tmp/dump_*.dump` after copying.
- **Final rsync delta CLOBBERS the edited odoo.conf** — the delta round copies source `config/odoo.conf` over your target edits (db_host/port/pass), silently reverting to the OLD DB → all apps land on `/web/database/selector` (Odoo can't find DB, connections=0). Fix: after the final rsync, re-apply config edits, or rsync with `--exclude config/odoo.conf`. Verify with `SELECT datname, numbackends FROM pg_stat_database` — 0 backends = config reverted.
- **`web.base.url` redirect breaks after IP change** — apps redirect to the OLD IP (or `localhost`) → user sees Internal Server Error via the new IP. Fix: `UPDATE ir_config_parameter SET value='http://NEWIP:PORT' WHERE key='web.base.url'` per DB + restart containers. Test redirects with `curl -H "Host: NEWIP:PORT"` — plain curl via 127.0.0.1 legitimately redirects to 127.0.0.1 and misleads you.
- **Replicate the source container's command** — some Odoo images have entrypoint `bash`; `docker run` without the command exits 0 instantly (restart loop, empty logs). Inspect source first: `docker inspect <old> --format '{{.Path}} {{.Args}}'`, then pass the same (`python3.8 /odoo-15/odoo15/odoo-bin -c /odoo-15/config/odoo.conf`). Ports/mounts/restart from `docker inspect` too.
- **Malware rides along in the dump.** `ir_cron` rows live in the DB, so a compromised source DB carries its implant to the brand-new host — payload files reappeared in `/var/tmp` on the target hours after cutover. Before (or right after) every restore, sweep each restored DB:
  ```sql
  SELECT c.id, c.active, substring(s.code,1,60)
  FROM ir_cron c JOIN ir_act_server s ON s.id = c.ir_actions_server_id
  WHERE s.code ILIKE '%COPY%PROGRAM%' OR s.code ILIKE '%pgrep%' OR s.code ILIKE '%/var/tmp/%';
  ```
  Neutralize with `UPDATE ir_cron SET active=false` + `UPDATE ir_act_server SET code='pass'`, then `rm` the dropped payloads. Creating target roles **NOSUPERUSER** is what saves you: PG refuses `COPY FROM PROGRAM` (`must be superuser or a member of pg_execute_server_program`), so the miner downloads but never executes. See `cryptojacking-incident-response`.
- **Connection-slot exhaustion after consolidating apps onto one cluster.** Symptom looks exactly like a credential/owner problem — app redirects to `/web/database/selector` — but the real error (in the configured `logfile`, not `docker logs`) is `FATAL: remaining connection slots are reserved for non-replication superuser connections`. Math: each Odoo app burns roughly `workers + max_cron_threads` processes × several conns ≈ 36 conns at `workers=5, max_cron_threads=8`; three apps ≈ 108 > default `max_connections=100`. First-arriving apps grab the slots, the last one starves at 1 conn and can't load its registry. **Prefer trimming the apps over raising `max_connections`** when target RAM is tight (`free -h` available < ~2G): `workers=3`, `max_cron_threads=1` (8 cron threads is absurd; Odoo wants 1–2) drops usage to ~23/100 and frees >1G RAM — no PG restart needed, just restart containers. Verify with `SELECT datname, count(*) FROM pg_stat_activity GROUP BY 1 ORDER BY 2 DESC`.
  **Same failure with `workers=0` (threaded) apps — it's the idle pool, not process count.** `.100` pg14 (2026-11-30): alphacenter 56 + ikalab 37 connections, almost all `state=idle`, 103/100. Odoo keeps up to `db_maxconn` (default **64**) pooled connections per process; two apps × 64 = 128 > 97 usable. Group by state to see it:
  `select datname, usename, state, count(*), max(now()-state_change) from pg_stat_activity group by 1,2,3 order by 4 desc`.
  Symptoms differ per app, same cause: alphacenter (has `dbfilter`) → 500, FATAL traceback via `db_monodb → db_list` in its logfile; ikalab (no `dbfilter`/`db_name`) → 303 to `/web/database/selector`, because each request opens an extra conn just to list DBs. Fix without PG restart: set `db_maxconn` per app so Σ < `max_connections − superuser_reserved_connections` with headroom for apps still to move (e.g. 30 + 30 of 97), add `dbfilter = ^<db>$` where missing, restart app containers one at a time, verify from outside + recount. Raising `max_connections` (pg restart = all apps blip together) is the fallback option. Offer both as a numbered menu; don't apply before the digit.
  User picked "both" here. Recipe that worked: back up each app conf (`.bak.<ts>`), `sed` `db_maxconn`/append `dbfilter`, `diff` vs backup; then run ONE remote script under `nohup … &` (the `:10022` NAT SSH resets mid-command) that does `ALTER SYSTEM SET max_connections = 200` → `docker restart pg14` → `pg_isready` loop → `show max_connections` → restart app containers one by one with a pause → count `pg_stat_activity`; poll its log. Verify from outside 3× per domain (200, no selector redirect). ERRORs stamped the same second as the PG restart (bus loop, one bad query) are in-flight requests, not new faults — say so. Rollback: `ALTER SYSTEM RESET max_connections` + restart.
- **`docker rm` + `docker run` DESTROYS the writable layer — `docker restart` does not.** Recreating a container to add `--cpus`/`--memory`/`--restart` feels as routine as restarting it, and is not: any file written into the container after creation (a hand-copied jar, a patched script, a pip install) lives only in that layer and silently reverts to the image's version. Real outage on this fleet: a Metabase container running a hand-copied **v0.63.1** jar was recreated from an image shipping **v0.56.3**; the app DB was already at schema v63 and refused to boot (`ERROR: Downgrade detected`), 12 minutes down on a container that had been healthy 60 seconds earlier. Before any `rm`: `docker diff <c> | grep -vE '^C /(tmp|var/log|proc|run|dev)'` (C/A lines under `/app`, `/opt`, `/usr/local` = runtime edits that will be lost) and `docker inspect <c> > /root/<c>_inspect_$(date +%F_%H%M%S).json`. Note the compose file named in `.Config.Labels` is often already deleted, so `docker inspect` is your only reconstruction source. Pre-flight checklist, recovery procedure, the JVM CPU-alert triage that led into it, and the post-recovery hardening pass (bake the runtime file into a Dockerfile-built image; migrate an H2 app DB to Postgres via `load-from-h2`) : `references/container-recreate-safety.md`.
- **After a batch `docker restart`, re-check `docker ps -a`, not `docker ps`.** One container came back `Exited (0)` ("Stopping gracefully" — no crash, no OOM, `RestartCount=0`) and stayed down unnoticed for 21 hours because the other two were healthy. `docker start <name>` is the whole fix, but only if you look.
- **`docker pull` of a public image can fail on the target** (`pull access denied for minio/minio, repository does not exist or may require 'docker login'` — vendor changed its Docker Hub policy). `docker pull hello-world` still succeeding proves the daemon/registry path is fine, so don't chase login/mirror config: the source host already runs the exact image. Stream it across, no intermediate file:
  ```bash
  docker images <repo> --format '{{.Repository}}:{{.Tag}} {{.Size}}'   # on source, confirm tag
  ssh src "docker save minio/minio:latest | gzip -1" | ssh -p PORT dst "gunzip | docker load"
  ```
- **Node/Next.js apps need TWO symlinks when installing the runtime on the target.** Untar `node-v22.x-linux-x64` → `/usr/local/node-v22` + `ln -s .../bin/node /usr/local/bin/node22` gets `node22 -v` working, but `npm`/`npx` die with `/usr/bin/env: 'node': No such file or directory` — their shebang is `#!/usr/bin/env node` and needs the *unsuffixed* name on PATH. Add `ln -sf /usr/local/node-v22/bin/node /usr/local/bin/node` too. Match the source's exact version (`node22 -v` there) so the copied lockfile/`.next` stay valid. Recreate the service account with the SAME uid (`useradd -r -u 1500 ...`); the gid may differ on the target and that's harmless as long as files are chown'd by name.
- **Long transfers**: run on the target via `nohup bash script.sh > log 2>&1 &`, then poll the log. Pull from target (`sshpass -e scp/rsync root@source:...`) beats push when source only has plink.
- **Two servers with no key between them → hop through the local machine** (`scp src:/tmp/x .` then `scp x dst:`). Those commands trip the security scan (raw-IP URLs) and need user approval, so **keep each transfer as its own short command**. A chained `ssh tar && scp && scp && echo OK` sat waiting for approval, timed out, and got hard-blocked mid-migration (`Do NOT retry ... Silence is not consent`) — losing the whole step. One artifact per approval-gated call, and run the `tar`/`pg_dump` packing as a separate unapproved call first.
- **Free target disk BEFORE moving filestores.** Filestores dwarf DBs (17.4G of files vs 25MB of dumps here) and the target hit 96% mid-transfer. Reclaim safely with `docker system df` → `docker builder prune -f` (build cache is usually the biggest single win), `docker volume prune -f`, `journalctl --vacuum-size=50M`, `apt-get clean`, and removing images no container references. **Before deleting any image, map containers → images** (`docker ps -a --format '{{.Names}} {{.Image}}'`): "unused" from `docker system df` counts stopped/dangling only, and the user will (correctly) call out an image that a running container uses. Also delete the transfer artifacts (`/tmp/<image>.tar`, dumps) right after `docker load`/`pg_restore`.

## Post-cutover: DNS / reverse proxy
Moving the app does NOT move its public entry point. Before declaring done, find how users actually reach the app on the OLD server and tell the user the two options:
```bash
# on source: which domain maps to which port
grep -rhE "server_name|proxy_pass" /etc/nginx/sites-enabled/ /etc/nginx/conf.d/
dig +short <domain> A        # confirm DNS still points at the old IP
```
Options: (a) repoint DNS to the new IP (then the new host must expose those app ports publicly — check its firewall), or (b) keep DNS and change the old host's `proxy_pass` to `http://NEWIP:PORT`. Note a domain may be fronted by Cloudflare (`dig` returns 104.x/172.67.x), in which case the origin is set in the CF dashboard, not DNS.

**The target host usually already has vhosts for SOME of the moved domains** (it's an existing prod box). `ls /etc/nginx/sites-enabled/` on the target before writing anything: here 2 of 3 domains already had conf files and only one needed creating. Copy the shape of a sibling conf on that same host rather than inventing one — it already carries the house style (`proxy_read_timeout 720s`, `X-Forwarded-*`, `location /longpolling → :PORT+1`).

Sequence, once the user confirms DNS moved:
1. `dig +short <domain> @8.8.8.8` → must return the NEW IP (check every domain, including `www.`).
2. `curl -s -o /dev/null -w "%{http_code}" -L http://<domain>/web/login` from your own machine (real internet path, not the server's loopback).
3. `certbot --nginx -d <domain> --non-interactive --agree-tos --register-unsafely-without-email --redirect` — drop any `-d` name with no DNS record or the whole request fails.
4. Re-verify the remaining domains too; DNS for all of them may already have been moved without anyone saying so.

**Re-check DNS for the whole set before proposing a cutover plan.** Twice now the answer to "should
we repoint DNS or proxy from the old host?" was moot — the user had already moved every A record and
just hadn't mentioned it. `dig +short <each domain> @8.8.8.8` costs one call and can turn a two-option
proposal into "done, here are the 200s". Also `dig` the `www.` name separately: `certbot -d a -d www.a`
fails **entirely** if `www.` has no record, so drop it from the `-d` list rather than losing the cert.

**"Domain X chưa có SSL" after a move: find the host DNS actually lands on first.** DNS may point
at a NAT gateway / shared reverse proxy (here `.98` app2 fronting LAN host `.100`), not at the app
host. That proxy got an HTTP-only vhost (`listen 80` + `proxy_pass LANIP:PORT`), so :443 falls to
`default`'s self-signed/expired cert. Symptom: `openssl s_client` shows an unrelated self-signed CN +
`certificate has expired`, while http works. Fix on the proxy host:
1. `dig +short D @8.8.8.8`, then `sudo nginx -T | grep -n D` to find the file really serving it.
   `ls sites-enabled` can lie: some `nginx.conf` also `include sites-available/*.conf`.
2. Back up the conf, `nginx -t`, `certbot --nginx -d D --non-interactive --agree-tos --register-unsafely-without-email --redirect`.
3. Verify from outside: issuer Let's Encrypt, https 200, http 301, `systemctl is-active certbot.timer`.
   `certbot renew --dry-run` can hang >2 min; don't chain it into the verify call.

**certbot with no matching vhost puts the cert on the catch-all `return 444` block.** If the
vhost copy failed (the user ran it as root, so `~/x.conf` meant `/root/x.conf`),
`certbot --nginx -d D` still prints "Congratulations". It writes `server_name D` plus the cert
into `sites-enabled/default`, whose body is `return 444`, so clients get an empty reply and
curl shows `000`.

Fix:
1. Restore `default` without the block certbot added.
2. Ship a full vhost: 80 → 301, plus 443 with the `live/D` cert,
   `include /etc/letsencrypt/options-ssl-nginx.conf` and `proxy_pass`.

Give the user commands with **absolute paths**, never `~`. A `curl` in the same command line as
`reload` can race the reload and show `000`, so test again before calling it failed.

**`scp` lands nginx confs mode 600 → silent 404.** The symlink exists, `nginx -t` passes, reload
succeeds, and the vhost still doesn't serve (requests fall through to another server block) because
worker processes can't read the file. `chmod 644 /etc/nginx/sites-available/<conf>` then reload.
Suspect this whenever a brand-new vhost 404s while `nginx -t` is happy.
See `nginx-reverse-proxy` for the vhost mechanics.

## Post-cutover watch (the migration is not done at HTTP 200)
`curl` returning 200 on cutover day does NOT mean stable. Failures surfaced hours later, all user-reported:
| User says | Real cause | Check |
|---|---|---|
| "redirects to `/web/database/selector`" | config clobbered by rsync **or** connection slots exhausted | `numbackends` per DB; `grep FATAL` in the configured `logfile` |
| "Internal Server Error" | `web.base.url` still the old IP, or object ownership left at `postgres` | `curl -H "Host: NEWIP:PORT"`; `SELECT tableowner FROM pg_tables WHERE tablename='ir_module_module'` |
| "service X is down" | one container `Exited (0)` after a batch restart | `docker ps -a` |
| "still shows database selector after you 'fixed' it" | you fixed the *previous* cause; a second, different FATAL is now first | re-read the `logfile` **after each fix** — do not reuse the earlier diagnosis |

For a vague post-migration *"service X hình như bị lỗi"* with no concrete symptom, use
`dockerized-service-health-triage` — it covers proving the public path still works before touching
anything, telling scanner-noise 404s apart from real internal failures, and catching a container
whose config still points at the pre-migration host.
Diagnose from the **configured `logfile`** first — it names the actual FATAL. Do not guess at owner/password when the log says `remaining connection slots`.

**The user's words name the symptom, not the cause.** "check owner hoặc password" arrived while the real log line was `remaining connection slots are reserved` — an unrelated failure. Read the log before adopting the user's hypothesis; the same visible symptom (`/web/database/selector`) had three distinct causes across one week (clobbered config → wrong owner → exhausted slots).

## Audit the host you moved ONTO — your new cluster being clean proves nothing
The target is an existing prod box with its own history, and consolidating apps onto it parks your
freshly-hardened DBs next to whatever was already running. Do this before calling the migration done:

- **Every listening PG port, not just yours.** Here the new PG14 on 5433 was firewalled with
  NOSUPERUSER roles and held perfectly (the migrated implant failed on every cron tick), while the
  legacy PG17 on 5432 **had no iptables rule at all** and role `odoo` was SUPERUSER — a miner had
  been running at 786% CPU for a day.
  ```bash
  ss -lntp | grep -E 'postgres|:54[0-9][0-9]'
  iptables -S INPUT | grep -- '--dport <port>'   # EMPTY output = genuinely open to the internet
  sudo -u postgres psql -p <port> -tAc "SELECT rolname FROM pg_roles WHERE rolsuper;"
  ```
- **Close it with iptables, never `listen_addresses`.** Rebinding needs a PG restart and kills every
  live session; firewall rules are instant and lossless. Allow `127.0.0.1` + `172.16.0.0/12` +
  your VPN range, then `-A INPUT ... -j DROP`. Confirm the live connection count is unchanged
  afterwards (`ss -tn | grep -c :5432`, 90 → 90 here) and that app endpoints still return 200.
  Verify from OUTSIDE with `nc -zv <public-ip> <port>` → TIMEOUT.
- **`ALTER ROLE <app> NOSUPERUSER CREATEDB CREATEROLE`** — keeps Odoo functional, kills `COPY FROM PROGRAM`.
- **Sweep the target's OTHER Odoo DBs** for the implant, not only the ones you restored: same
  `ir_act_server` query looped over `SELECT datname FROM pg_database WHERE datistemplate=false`.
- Odoo launched as `odoo --db_password <plaintext>` leaks the password to every user via `ps aux` —
  move it into the conf file.

Full hunt/cleanup procedure: `cryptojacking-incident-response`.

**Persist the firewall rules you just added.** `iptables -I` is runtime-only; with
`iptables-persistent` installed the saved file is often months stale, so a reboot silently reopens
the port you closed during the migration. `cp /etc/iptables/rules.v4{,.bak-$(date +%F)}` →
`netfilter-persistent save` → `grep` the file to assert the new rules landed.

**Prove NOSUPERUSER blocks the exploit** rather than re-reading `rolsuper` — run the attacker's own
primitive as that role over `-h 127.0.0.1` with the leaked password:
`PGPASSWORD=... psql -U <app-role> -h 127.0.0.1 -tAc "COPY (SELECT 1) TO PROGRAM 'id > /tmp/pwn_test';"`
→ `permission denied to COPY to or from an external program`, and no file created.

**Container-default superusers are not findings.** The bootstrap role inside each `postgres:*`
container (`POSTGRES_USER=...`) is that image's own superuser, scoped to one DB behind `DOCKER-USER`.
Mark it *keep, with reason* in the audit table — downgrading breaks DB/extension creation and gains
nothing, and leaving it unexplained makes the user think there's outstanding work.

**Attribute infections by artifact mtime before blaming the dump.** A migrated `ir_cron` implant and
a pre-existing hole on the destination look identical at a glance but need different fixes; here the
dumped implant was inert (NOSUPERUSER held) while the target's own legacy PG cluster was the live
compromise six days post-move. Timestamps separate them in one `stat`.

## "Server báo full RAM, thêm swap đi" — add swap, then fix the actual cause
Swap is the 30-second relief, not the fix. Do both, in that order, and show the user the difference.

**Adding swap when one already exists** (a second file is fine; priorities keep them ordered):
```bash
free -h; swapon --show; df -h /            # confirm existing swap + that disk can spare it
fallocate -l 8G /swapfile2 && chmod 600 /swapfile2 && mkswap /swapfile2 && swapon -p 5 /swapfile2
```
Then persist it — **`/etc/fstab` edits are approval-gated**, so expect a prompt and don't bury it in
a larger command: `cp /etc/fstab /etc/fstab.bak-$(date +%F)` then append
`/swapfile2 none swap sw,pri=5 0 0`. Without that line the swap vanishes at reboot; say so explicitly
if the approval doesn't land.

**Then find the real consumer — for Odoo it is almost always `workers`.** The config is inside the
container, so find it through the mount rather than searching the host:
```bash
docker inspect <c> --format '{{range .Mounts}}{{if eq .Destination "/etc/odoo"}}{{.Source}}{{end}}{{end}}'
docker exec <c> grep -E '^(workers|max_cron_threads|limit_memory)' /etc/odoo/odoo.conf
```
Here three Odoo 18 containers each ran `workers = 8` on a 9.8G box — ~33 processes at ~320 MB each.
Sizing that worked: **prod 4, dev 2, `max_cron_threads = 1`** (8 cron threads is never right).
Result: RAM used 9.3G → 7.1G, available 523 MB → 2.6 GB, swap in use 3.6G → 914 MB, and the swap
addition became a safety margin rather than a crutch.

Sequence it prod-last so a mistake hits a dev instance first: back up all three confs
(`cp odoo.conf odoo.conf.bak-$(date +%Y%m%d)`), edit + restart the dev containers, confirm `Up`,
then do prod. Verify with `free -h` and `ps aux | grep bin/odoo | grep -oE '\-d [a-z0-9_-]+' | sort | uniq -c`
— the per-DB process count should drop to roughly `workers + 2`.

Note the same Odoo may appear as several *host* processes without a `workers` line at all when it is
launched purely from CLI args; check `tr '\0' ' ' < /proc/<pid>/cmdline` before assuming the conf you
found is the one in force.

## Decommission ("tắt các service odoo X")
Stopping is not enough. A stopped container with `restart=always` comes back on the next reboot or
dockerd restart.
1. Find every instance on **every** fleet host, not only the one in memory. Match by name and image
   (`docker ps -a --format '{{.Names}} {{.Image}} {{.Ports}} {{.Status}}' | grep -iE 'dfl|mining'`).
   A second copy (`o_odoo12_dflmining` on .199) had no vhost and 0 hits in 72 h, but was still running.
2. Check the vhosts first (`grep -rl ':PORT' /etc/nginx/`) and recent traffic (`docker logs --since 72h | grep -c HTTP/1`).
   Then list in the report what is served where.
3. `docker update --restart=no <c>` **and then** `docker stop <c>`. Containers that are already
   `Exited` still need the `update`. Read `.HostConfig.RestartPolicy.Name` back.
4. Verify from outside (`curl` each domain → 000/502) and check the port is closed (`ss -ltn`).
5. Don't `rm` the containers, volumes or DBs. Tell the user the revert is `docker start <c>`.
On a jump host where the login user lacks the docker group but has sudo, pipe the password on
stdin (`printf '%s\n' "$P" | ssh ... 'sudo -S -p "" docker ...'`). This is approval-gated, so keep
each call short.

## Cleanup at the end
User expects transfer scaffolding gone once the move lands: delete the local `.sh` helpers, and on both hosts the `/tmp/*.sh` scripts, `/tmp/dump_*.dump`, and the `docker save` tar. Leave unrelated files alone and mention anything unfamiliar rather than deleting it.

## Remote-exec quoting (recurring failure)
Complex one-liners with nested quotes over `ssh`/`plink` break constantly (`unexpected EOF while looking for matching '`). Rule: **any remote command with loops, `$()`, or nested quotes → write a local .sh, scp it over, run `bash /tmp/x.sh`**. For plink use `-m script.sh` (inline commands get quote-mangled). First plink connection: `echo y | plink ...` to accept host key; after that use `-batch`.

Generate role passwords on the target itself (`openssl rand -base64 18 | tr -d "/+="`), store in `/root/pg14_roles.txt` chmod 600 — never in chat/local files.

## "Check tiến độ": probe live state, never trust the transcript
Steps often continue in other sessions or by hand. The user said "at step 2"; live state was all 3
apps on target, DNS already moved, and one app silently `Exited (0)` for 37 h. In one pass:
- target: `docker ps -a`, `ls ~/migrate` (`stepN.log` tails show how far scripts got);
- each domain: `dig +short @8.8.8.8`, `curl -w '%{http_code}' https://D/web/login`, cert issuer;
- any `Exited` app: `docker inspect --format '{{.State.FinishedAt}} exit={{.State.ExitCode}} oom={{.State.OOMKilled}}'`.
Report a per-service table (runs where / domain path / status). Don't restart an exited app while the
source copy may still run on the same DB (double cron). Check source first, offer it as a numbered option.

**Pull a running prod app's code to local for feature work** ("lấy code về để phát triển, viết hướng
dẫn"): locate via gateway vhost, read root-owned `.git` plumbing files (dubious-ownership), tar third-party
repos you can't clone, official-image dev compose (conf must be chmod 644), README, and the real-DB
cron/mail warning — `references/pull-prod-code-to-local-dev.md`.

## Reporting style for a migration (this user)
One step per reply, ending in a short **numbered** menu of what's next — the user answers with a bare
number (`3`, `1 đã xong`, `2. đã đổi dns vniedu.vn`). Keep options mutually exclusive, put the
destructive one last, and never auto-select it: stopping/deleting the old stack waits for that number.
Inventory and verification go in a compact Markdown table (part / where / size, or check / result),
not prose, and the rollback path gets restated at every stage.

**Fresh deploy (no source DB) on a fleet host** — "server nào đủ tài nguyên cài Odoo mới" then
"dựng repo X": see `references/new-instance-on-existing-host.md` (capacity survey that avoids
`Too many authentication failures`, pushing a repo the host's key can't clone, copying a sibling
instance's shape with `list_db=False`, splitting approval-gated setup into small steps, `pwn_*` DB red flag). Source host dead
and the user wants it "dựng chung với <site>" on a host running other docker stacks: §4e there +
`templates/odoo-on-shared-docker-host.sh` (own PG container, external `proxy` network, uid-100 conf chown).
Restoring it from a backup zip the user shares (Google Drive link, `dump.sql` + `manifest.json` +
`filestore/`): §4f there — Drive confirm/uuid download onto the target, manifest-module diff against
`origin/main`, cron/mail off before first boot, filestore-vs-`ir_attachment` check, gateway + DNS wiring.

See `references/nextjs-app-move.md` for the non-Odoo variant (Next.js + Postgres + MinIO + systemd unit + nginx `/uploads/` rewrite — inventory checklist, keep-ports-identical rule, parallel-run shape, DNS-name-mismatch handling, parity check that can skip the final re-dump, post-cutover curl probe set, final cutover + decommission order), `references/three-app-move-2026-08.md` for the concrete 3-app move this was distilled from, `scripts/fix-db-owner.sh` for the post-restore ownership fix (run it after every `pg_restore`), and `scripts/post-cutover-check.sh` for the one-shot health probe to run on the target whenever the user reports the app is broken after cutover (containers, slots, ownership, real logfile FATALs, malware cron, payload files).