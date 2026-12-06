# Entry vector: exposed Odoo database manager → attacker-owned DB → COPY FROM PROGRAM

Seen on .199 (Oct 2026). No miner running; attack still live and blocked only by NOSUPERUSER.

## Tell
`SELECT datname FROM pg_database` shows `pwn_<hex>` (Odoo 18 skeleton, ~23 MB, only base modules,
users `__system__/admin/default/public/portaltemplate` all created the same second), owned by the
shared app role (`odoo`). Live `pg_stat_activity` rows for it from a container IP.

## Attribution in 4 queries
1. Creation time: `pg_stat_file('base/'||oid||'/PG_VERSION')` → modification.
2. Which container: map client IP → `docker inspect ... NetworkSettings.Networks` (here `toyota_odoo18`,
   `dbfilter=''`, `list_db=True`).
3. Odoo access log (`docker logs <c> | grep -a "<db> werkzeug"`; use `grep -a`, logs contain binary):
   `/web/database/create` bursts + `POST /xmlrpc/2/object` from attacker IPs.
4. PG log: `zgrep -ah "PROGRAM" /var/log/postgresql/*.log*` → `COPY _prog_out FROM PROGRAM 'echo <b64>'`
   failing with `must be superuser or a member of pg_execute_server_program`. Decode payloads:
   `grep -oE "FROM PROGRAM 'echo [A-Za-z0-9+/=]+" | awk '{print $NF}' | sort -u | base64 -d`.
   Payloads seen: kill competing miners (`pkill -f /tmp/ /dev/shm/ dns-filter ksmd ...`), rewrite
   pool configs to `<host>:53535`, find+kill procs in `~/.pki ~/.thumbnails ~/.dbus ~/.gnupg`.
Leftover config `/dev/shm/.pg_health.json` (pool.hashvault.pro) owned by postgres = earlier successful run.

## Why it works
Odoo DB manager creates a DB owned by the app role and makes the attacker its admin; the master
password check is passed (weak/known or set via `Set Master Password` on fresh instances). With
`dbfilter=''` the attacker then reaches that DB over HTTP/XML-RPC and runs SQL as the app role.
NOSUPERUSER is the only remaining barrier.

## Fleet check (all Odoo on host)
```bash
for p in <ports>; do printf "$p: "; curl -s -m5 http://127.0.0.1:$p/web/database/manager \
  | grep -oiE "has been disabled|Create Database" | sort -u | tr '\n' ' '; echo; done
```
`Create Database` without `has been disabled` = exposed. Also flag: `--db_password` in `ps` args,
`--dev`/`-u` baked into prod entrypoints, stray listeners (`face_recognize` :8989 with deleted exe).

## Remediation menu offered (each needs approval; prod one container at a time, verify 200)
1. Block attacker IPs; dump pwn DB for evidence, drop it; rm `/dev/shm/.pg_health.json`.
2. Offending Odoo: `dbfilter=^<db>$`, `list_db=False`, rotate app-role password.
3. `list_db=False` on every other Odoo.
4. Move DB passwords from CLI args into conf; drop `--dev`/`-u` from prod.
Report shape: timeline table (time UTC / event / evidence), "checked clean" list, open holes, numbered menu.
