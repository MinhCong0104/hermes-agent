# Odoo DB manager abuse: attacker-created `pwn_<hex>` database (seen on .199, 2026)

## Signature
- An unknown DB such as `pwn_b222712e`, owned by an app role (`odoo`). Its age comes from
  `(pg_stat_file('base/'||oid||'/PG_VERSION')).modification`.
- It contains a fresh Odoo install (base, web, auth_totp). The attacker holds admin there.
- The PG log shows `COPY _prog_out FROM PROGRAM 'echo <base64>|...'` with
  `must be superuser or a member of pg_execute_server_program`, which means NOSUPERUSER held.
  Decoded payloads:
  - a competitor-miner kill loop (`pkill -f /tmp/ … /dev/shm/`);
  - a pool-config rewriter (`"url": "<host>:53535"`);
  - `/dev/shm/.pg_health.json` holding a Monero pool config (`pool.hashvault.pro`).
- The same attacker also hits **real DBs** through other Odoo containers (backup/dev/prod
  DBs). Count per db/role:
  `zgrep -ahE "STATEMENT:  COPY .* PROGRAM" /var/log/postgresql/*.log* | grep -oE "\] [a-z_0-9-]+@[a-z_0-9-]+" | sort | uniq -c`
- Map the client IP from the PG log (`host=172.x`) to a container with
  `docker inspect … NetworkSettings`.

## Entry point
`list_db=True` plus `dbfilter=''` on an internet-exposed Odoo:
- `/web/database/create` POST bursts appear in `docker logs <odoo>` (IP + timestamp);
- XML-RPC from the attacker IP shows up as `INFO pwn_<hex> werkzeug: <IP> … POST /xmlrpc/2/object`.

Check every Odoo port with
`curl -s :PORT/web/database/manager | grep -oiE "has been disabled|Create Database"`.

## Containment (reversible first, done in this order)
1. Evidence: `pg_dump -Fc` the pwn DB, copy the `.pg_health.json`, and `iptables-save` into
   `/root/incident-<ts>/`.
2. Block attacker IPs in **both** `DOCKER-USER` (published container ports) and `INPUT`.
3. `ALTER DATABASE pwn_x ALLOW_CONNECTIONS false` plus `pg_terminate_backend`. This is
   reversible; dropping is the later, irreversible step.
4. Remove the `/dev/shm` payload. Re-curl every Odoo `/web/login`. A 303 to
   `/web/database/selector` on an instance without `dbfilter` is expected, not breakage.

## Hardening (one container restart each, the user approves per step)
- Set `list_db = False` and a strict `dbfilter` per instance.
- Rotate the role password, keep the role NOSUPERUSER, and move `--db_password` out of the
  command line (it is visible in `ps`).
