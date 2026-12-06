# Stand up a NEW Odoo instance from a git repo on an existing fleet host

Sibling of the migration flow: no source DB, but same host conventions, DB hardening and approval
pitfalls. Distilled from "check which server can host a new Odoo, then deploy repo X there".

## 1. Capacity survey across every reachable server
- Host list = `~/.ssh/known_hosts` (`awk '{print $1}' | tr ',' '\n' | sort -u`) + hosts in memory
  (some need sshpass). Keys = everything in `~/.ssh/` incl. `keys/`.
- **Never pass all keys at once** with `-i a -i b -i c...`: servers drop you with
  `Too many authentication failures` before the right key is tried. Loop one key per attempt
  (`-o IdentitiesOnly=yes -i ~/.ssh/<k>`), break on first success. Run it via execute_code
  (import `shlex.quote` yourself — `shell_quote` is not always injected).
- Probe per host: `nproc`, `free -m` (use *available*, not free), swap used, `uptime` load,
  `df -h` excluding tmpfs/overlay, `docker ps` names grep odoo.
- Report as one table: CPU | RAM avail/total | disk free | Odoo running | verdict. Rule of thumb
  for a new Odoo 18 prod: ≥4G RAM available, ≥30G disk, swap not already in heavy use. Flag
  unreachable hosts separately with a numbered "how to get in" list.

## 2. Getting the source onto the host
- Test repo access from local first: `git ls-remote` per key via
  `GIT_SSH_COMMAND="ssh -o IdentitiesOnly=yes -i ~/.ssh/<k>"`. HTTPS without creds fails with
  `could not read Username`.
- The target host's own deploy key often belongs to a different GitLab account and gets
  `project ... could not be found`. Don't hunt for keys there: clone locally, then stream
  `tar czf - -C /tmp repo | ssh host 'tar xzf - -C /tmp/stage'`, then `mv` into place and
  `git remote set-url origin https://...` so later pulls are explicit.

## 3. Shape: copy the sibling, don't invent
Pick the most recent sibling on the same host (on .199: `/opt/yolo-lab`), copy `Dockerfile`,
`config/prod/entrypoint.sh` (it hardcodes `-d prod` → sed to new DB name), `odoo.conf`, `compose.yaml`.
Reuse the already-built image (`docker image ls`) instead of building. Change:
container name, host ports (check `ss -ltn` for free pair, e.g. 18076/18077), addons mount,
`dbfilter = ^<db>$`, **`list_db = False`**, random `admin_passwd`, `workers=2`,
`max_cron_threads=1`, sane `limit_memory_*` (siblings carry 20–25G values copied around),
requirements.txt = repo's + sibling's extras (manifest `external_dependencies`).
DB: dedicated role `NOSUPERUSER CREATEDB`, random password generated on the host, `.env` and
conf chmod 600, secrets in `/root/<app>_secrets.txt`. Check pg_hba covers the docker subnet
the new compose network will get (172.17–27/16 on .199).

## 4. Approval gating — keep it small
A single remote setup script (mkdir + clone + createrole + createdb + write confs) was
approval-gated, timed out, and got hard-blocked ("Do NOT retry"). Split into separately
approvable steps: (a) stage files, (b) create role+DB, (c) write config, (d) `docker compose up`,
(e) `-i base` init + `curl -sI :port/web/login`. Then the blocked step is small and the user can
approve it by number. When blocked: stop, report exactly what exists and what doesn't, and give a
numbered menu.

## 4b. Sibling-copy traps (hit on .199, Fertipes)
- Sibling `entrypoint.sh` may pin `-d <sibling-db>` (not `-d prod`) AND `--dev=xml,qweb` →
  `grep -n -- ' -d \|--dev' entrypoint.sh` after sed; fix both. Symptom: `no pg_hba.conf entry ... database "yolo-prod"`.
- Compose networks get `192.168.x.0/20` once 172.16–31 are used → outside PG firewall
  (`172.16.0.0/12`) → `Connection timed out`. Pin in compose:
  `networks: {default: {ipam: {config: [{subnet: 172.16.0.0/24}]}}}` and add pg_hba
  `host <db>,postgres <role> 172.16.0.0/24 scram-sha-256` (wait-for-psql connects to `postgres`).
- Tarred-in repo keeps local uid → git `dubious ownership` → `chown -R root:root`.
- Finish: change admin/admin via `odoo shell` (`env['res.users'].browse(2).write({'password':...})`),
  verify `/web/database/manager` says disabled and XML-RPC auth works with the new password.

## 4c. Rename mid-way (user: "đổi eholding thành Fertipes")
Stop → copy named volume to new project volume + `mv filestore/<old> filestore/<new>` →
`ALTER DATABASE .. RENAME`, `ALTER ROLE .. RENAME` + new password (rename wipes md5/scram) →
pg_hba line → `mv /opt/<old> /opt/<new>`, rename source dir, compose name/container/mount, conf
addons_path/dbfilter, entrypoint `-d`, `.env`, secrets file → `grep -rn <old>` must be empty → up.
Old volume is dropped only on the user's number.

## 4d. Module install on a fresh DB (repos that only ever ran upgraded)
Target list = `select name from ir_module_module where state='installed'` on the prod running the
same codebase, minus Odoo core. Run `odoo -i <list> --stop-after-init --logfile ...` via `nohup`
with a DONE marker (5–10 min per round); read errors with
`grep -nE '^psycopg2|Error: |File "/mnt|while parsing' install.log`. Source bugs seen:
| Error | Cause | Fix |
|---|---|---|
| `External ID not found: crm.crm_menu_root` | module uses CRM menu, `crm` missing from depends | install `crm` first |
| `column so.<x> does not exist` in report `init()` | SQL view reads columns of a module that loads later (circular) | pre-create columns (`ADD COLUMN IF NOT EXISTS`, types from prod `information_schema`) |
| `External ID not found: <mod>.menu_board_root` | manifest loads `menu.xml` after files using it | move it earlier in `data`; report the uncommitted `git diff` |
Avoid one 5-min round per missing column: parse `FROM/JOIN <table> <alias>` + `<alias>.<col>`
in the module's `.py` and diff against `information_schema.columns` once.
`odoo.schema: unable to set NOT NULL` lines are non-fatal.

**Dropping a module on request**: before acting on "không cần X", list dependents
(`grep -l "'X'" */__manifest__.py`) and ask. Removing `voip` took the core `erpx_eholding` with it
and the user had to say "thế thì phải cài lại voip" — a wasted round.

## 4e. Rebuild a dead instance next to an unrelated stack ("vni122 đóng, dựng chung với tintuc")
Source host gone (all ports closed: probe 22/80/443/<pg>/<odoo> with `/dev/tcp`), user picks a LAN host
that already runs other docker stacks (lx01 `.104`: Next.js, MySQL, Jenkins, nginx container on net `proxy`).
1. Capacity first, per host, in one table (CPU, RAM *available*, disk free, what runs there, verdict).
   "Dựng chung với <site>" = find which host serves that site (gateway vhost → LAN ip) and survey THAT host;
   note the shared-blast-radius risk and offer the alternative host once.
2. Login without docker: ask for `sudo usermod -aG docker <user>`. Confirm with `id` (`docker` group
   listed) — "đã thêm docker vào sudo" usually means this; `sudo -n` still failing is fine. New SSH session needed.
3. Everything in one dir (`~/vni-erp`): `rsync -az --delete --exclude .git --exclude logs` the local repo
   (incl. vendored Enterprise `ET-18`) — `mkdir -p` the remote dir first or rsync exits 11. ~780 MB → run in
   background with notify.
4. Own PG container (`postgres:16`, internal network only, healthcheck) — never share the site's DB or an
   existing cluster (connection-slot exhaustion, see SKILL.md). Odoo image = `FROM odoo:<ver>` + repo
   `requirements.txt`; conf derived from the repo's dev conf with `sed`: addons_path, `db_host=db`,
   `dbfilter=^<db>$`, `list_db=False`, `workers=4`, `db_maxconn=32`, random secrets in `.env` (600).
   Join the existing reverse-proxy network as `external: true` so the LAN nginx can reach `<container>:8069`.
   Template: `templates/odoo-on-shared-docker-host.sh`.
5. **Conf mode 600 owned by the login user ⇒ container `odoo` (uid 100) can't read it** (`Permission denied`,
   Odoo silently uses defaults). Fix without sudo: `docker run --rm -v $PWD/conf:/c -v $PWD/logs:/l alpine
   chown 100:101 /c/odoo.conf /l && chmod 640`. Verify with `docker compose run --rm --no-deps odoo sh -c
   'head -1 /etc/odoo/odoo.conf && touch /var/log/odoo/t && python3 -c "import <deps>"'`.
6. Bring up only `db`; leave Odoo + vhost off until the DB dump + filestore exist (dump/filestore are the
   blockers — say so, numbered: reopen source / user's backup path / fresh empty DB).
7. Re-check neighbours: every site on the host still 200 from outside, `docker ps` for anything restarting
   (pre-existing crash loops are not yours — note when you first saw them).

## 4f. Restore from an Odoo backup zip (user sends a Google Drive link)
Proven on vni3 → `.104` (2026-11-30), ~2 min end to end for 340 MB.
1. **Download straight onto the target, not via the laptop.** Drive >100 MB returns a "virus scan
   warning" HTML page. `curl -sL "https://drive.google.com/uc?export=download&id=<ID>"`, pull
   `name="uuid" value="..."` (and the file name/size from `uc-name-size`) out of that page, then on the
   host: `curl -sL "https://drive.usercontent.google.com/download?id=<ID>&export=download&confirm=t&uuid=<UUID>" -o x.zip`.
   Check `file x.zip` = Zip and `unzip -l` shows `dump.sql`, `manifest.json`, `filestore/…`.
2. **Read `manifest.json` before restoring**: `db_name`, `version` (18.0+e), `pg_version`, and `modules`.
   Diff `modules` against core addons in the image (`docker run --rm --entrypoint ls <img> /usr/lib/python3/dist-packages/odoo/addons`)
   + every dir with `__manifest__.py` in the addons paths. Missing ones were (a) in a repo subdir not yet
   on `addons_path` (`hrm/` → add it), (b) only on `origin/main`, not the user's checked-out branch.
   Check with `git ls-tree -r --name-only origin/main | grep __manifest__` → must be 0 missing, then ship
   `git archive origin/main | gzip` (don't touch the user's working branch) and swap `src` atomically
   (`src.new` → `mv src src.old && mv src.new src`).
3. Restore script (`createdb -T template0` → `unzip -p x.zip dump.sql | docker exec -i <pg> psql -q -d <db>`,
   refuse if DB exists). pg_dump 18 → PG16 gives exactly one `unrecognized configuration parameter
   "transaction_timeout"` — harmless, say so.
4. **Before Odoo starts**: `UPDATE ir_cron SET active=false; UPDATE ir_mail_server SET active=false;` —
   the old host may come back and double-send. Re-enable only on the user's number once the new host is final.
5. Filestore into the named volume: `unzip 'filestore/*'` → `docker run --rm -v <proj>_filestore:/data -v
   $PWD/fs/filestore:/src:ro alpine sh -c 'mkdir -p /data/filestore/<db> && cp -a /src/. /data/filestore/<db>/ && chown -R 100:101 /data'`.
   Verify: `comm -23` of `select distinct store_fname from ir_attachment` vs `find` in the volume → 0 missing.
6. Report counts (users, sale_order, newest `create_date` = the backup's real cut-off) and that anything
   entered on the old host after that date is not there.
7. `docker compose up -d odoo`; `docker exec` curl `/web/login` = 200. Logfile is in the container's
   volume (host dir owned by uid 100) — read it via `docker exec <c> grep ...`. Auth check through the
   gateway without DNS: `curl -H "Host: <d>" http://<gateway-ip>/web/session/authenticate` with JSON
   `{"params":{"db","login","password"}}` → uid + `server_version`.
8. Wiring on the .98 fleet: LAN nginx `conf.d/<app>.conf` (upstreams `<container>:8069` / `:8072`
   for `/websocket`, `X-Forwarded-Proto https`, `client_max_body_size 200m`; `nginx -t` in the container,
   delete the file if it fails, `nginx -s reload`) + gateway `sites-available/<app>_vni.conf` `listen 80`
   → `proxy_pass http://<lan-ip>:80` (refuse if it exists). **Check `dig` first: the app's domain may point
   straight at the dead host, not the gateway** (erp.vni.edu.vn → 101.99.3.122). Then certbot is blocked
   on the user changing the A record — hand them the exact record, plus an `/etc/hosts` line to test now.

## 5. Pre-flight security glance on the host
`SELECT datname FROM pg_database` — a DB named like `pwn_<hex>` owned by the shared `odoo` role
means someone created it through the Odoo database manager (`list_db=True` on some exposed
sibling). Report it as a choice before deploying; follow `cryptojacking-incident-response` if the user
wants it investigated (check `ps --sort=-pcpu`, `/tmp` `/var/tmp` `/dev/shm`, `ir_cron` sweep).

Investigation recipe that settled it on .199 (read-only, one script):
- Find the entry container from `pg_stat_activity.client_addr` of the pwn DB, then run
  `docker logs <c> | grep -a '/web/database/create'`. The werkzeug lines give the attacker IPs.
- Map the reach: `zgrep -ahE 'STATEMENT:  COPY .* PROGRAM' /var/log/postgresql/*.log* | grep -oE '\] [a-z_0-9-]+@[a-z_0-9-]+' | sort | uniq -c`.
  The attacker also hit REAL DBs (`vtt@backup-vtt-prod`, `odoo@toyota2`), not only their own.
- Decode the `echo <base64>` payloads to get the C2 hosts and the miner pool.
- Contain without touching any app:
  1. `pg_dump` the pwn DB and copy the payload files into `/root/incident-<ts>/`, plus `iptables-save`.
  2. DROP the attacker IPs in `DOCKER-USER` and in `INPUT`.
  3. `ALTER DATABASE <pwn> ALLOW_CONNECTIONS false`, then terminate its backends.
  4. curl every Odoo port.
- An Odoo with no dbfilter answering 303 to `/web/database/selector` is normal, not breakage.
