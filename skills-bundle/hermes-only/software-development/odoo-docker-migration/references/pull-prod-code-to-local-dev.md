# Pull a running prod Odoo's code to local for development (mrpig case, Odoo 12, 2026-11)

Ask: "lấy code của <app> về để phát triển thêm tính năng, viết hướng dẫn".

## 1. Locate
- Domain → gateway vhost (`app2:/etc/nginx/sites-available/<app>.conf`) → `proxy_pass <lan-ip>:<port>`.
- On the LAN host: `ss -ltn | grep :<port>`; `version_info` via
  `curl -X POST -H 'Content-Type: application/json' -d '{"jsonrpc":"2.0","params":{}}' :<port>/web/webclient/version_info`.
- App dir (.129 fleet: `/home/odoo/luan/<app>`): `docker-compose.yml` (command, `-u` flags, ports),
  `Dockerfile`, `conf/odoo.conf` → `addons_path` lists exactly which repos matter. Mask passwords when printing.

## 2. Inventory each addons dir
`find . -maxdepth 4 -name .git`. Dirs are root-owned, SSH user is not root, so git says
`detected dubious ownership` — and `-c safe.directory=*` / exact path did NOT help on git 2.34 here.
Read the plumbing files directly instead (no git needed):
```bash
cat <repo>/.git/HEAD                                   # ref: refs/heads/<branch>
cat <repo>/.git/refs/heads/<branch> || grep " refs/heads/<branch>" <repo>/.git/packed-refs
grep -A2 'remote "origin"' <repo>/.git/config | sed -E 's#//[^@/]+@#//***@#'   # mask tokens
find <repo> -path <repo>/.git -prune -o -type f ! -name '*.pyc' -newermt <date> -printf '%TY-%Tm-%Td %p\n'
```
Then compare with the local clone: `git cat-file -t <sha>` + `git merge-base --is-ancestor <server-sha> HEAD`.
Report "local ahead by N commits, not deployed" when true — the user cares.

## 3. Get what you can't clone
`git ls-remote` with your key fails for third-party repos (`remote:` empty / permission denied) → stream from
the server, excluding bytecode, in ONE call:
```bash
ssh host 'tar czf - --exclude="*.pyc" --exclude=__pycache__ -C <addons> repoA repoB -C <app> requirements.txt Dockerfile docker-compose.yml' > src.tgz
```
The `.git` comes along, so history + exact commit are preserved. After extracting, `git status` shows only
deleted `.pyc` (they were tracked) → `git checkout -- .` and confirm dirty = 0 non-pyc ⇒ prod has no hand edits.
Don't pull `file_data/` (filestore) or the 400 MB `odoo.log`.

## 4. Local dev env (sibling dir `<repo>_env/`)
- `docker-compose.dev.yml`: official `odoo:<ver>.0` + `postgres:<prod-major>`, mount every addons dir + a dev conf.
  Prod's custom image (Debian buster, pip pins) is unnecessary for dev unless a module needs an extra lib.
- `odoo.dev.conf`: addons_path = core + mounts, `workers=0`, `max_cron_threads=0`, `list_db=True`.
- **`write_file` creates the conf mode 600** → container user `odoo` can't read it, Odoo silently ignores the
  conf (log shows only core addons paths). `chmod 644`, restart, confirm the `addons paths:` log line lists the mounts.
- Verify `/web/database/selector` = 200.
- README: repo table (remote, prod branch), run, branch-from-prod-branch flow, `-u` upgrade command, restore
  real DB, deploy steps (server dir root-owned → `sudo git pull`, container restart, note any `-u` baked into
  the compose command).

## 5. Real data warning
Restoring the prod DB locally: disable `ir_cron` + `ir_mail_server` BEFORE starting Odoo, or the local copy
sends real SMS / mail / e-invoices. Put the SQL in the README and say it in the reply.

## Jump-host rate limit
The .98 NAT resets SSH (`kex_exchange_identification: Connection reset by peer`) after several quick calls.
`sleep 10–25` before retrying and batch more work per call; it is not an outage.

## Next: building the feature
Tracing the existing methods, batch wrapper with per-record savepoint + row lock, mocked external-API tests,
seed + browser check, report shape: skill `odoo-local-feature-development`.
