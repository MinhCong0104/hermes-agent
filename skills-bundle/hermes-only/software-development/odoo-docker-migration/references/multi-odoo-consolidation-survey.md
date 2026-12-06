# Surveying a multi-Odoo host before consolidating it onto a fleet box

Concrete case: move 3 running Odoo (15/18/12, shared PG14) off `tantam5t` (103.214.9.49) onto an
existing fleet host. The move itself follows the main SKILL phase order; this file is the **recon +
access** front half that keeps burning time.

## Access gotchas (settle these first, in one short reply)
- **Same login string, different machine.** The user gave `lx01@host -p 10022 / Lx01/<REDACTED>`. Port
  **10022 ≠ 10422** (the lx01 you already use); it's a *different* box (`.100`, same hostname
  `lx-ubuntu`). And the password is `<REDACTED>` — the `Lx01/` prefix was the username label, not part of
  the secret. Try the bare password when `User/secret` is rejected before asking again.
- **A "chưa có SSH" source may just be firewalled from *you*.** `nc -zv <src> 22` from your laptop timed
  out and the web still answered 200, so it looked unreachable — but `root@src:22` worked fine once the
  user supplied the password, because the block is inbound-from-internet, not a missing service. Also: the
  **target** host could reach the source's SSH over the LAN (`</dev/tcp/src/22` OPEN from `.100`) even
  though you couldn't — that LAN path is the migration's actual data route.
- Before claiming you have/lack a key, actually try: loop every `~/.ssh/*.pub`-paired key × {root, ubuntu,
  <app-names>} with `BatchMode=yes ConnectTimeout=5`. Don't assert "I remember I had access" — probe.

## Recon queries that work on this shape
- `postgres` may not be a role (`FATAL: role "postgres" does not exist`). Get the bootstrap user from the
  container: `docker exec <pg> printenv POSTGRES_USER` (here `odoo`), then query as that.
- DB sizes + live conns: `select datname, pg_size_pretty(pg_database_size(datname)), (select count(*) from
  pg_stat_activity a where a.datname=d.datname) from pg_database d where not datistemplate order by 2 desc`.
- Per-container truth (image, cmd, network, mounts, real db_name/filestore): `docker inspect <c> --format`
  for `.Path/.Args/.NetworkSettings.Networks/.Mounts`, then `docker exec <c> grep -E
  '^(db_host|db_port|db_name|db_user|dbfilter|http_port|workers)' <conf>`. `db_name=False`+`dbfilter=^x$`
  means the DB is selected by host, not pinned — map it via the nginx `server_name`→`proxy_pass` pair.
- **Quote-safe SQL over nested ssh**: write the query to a local `.sql`, `scp` it, `docker cp` into the PG
  container, `psql -f`. Inline `\x27`/`\"` escaping breaks (`syntax error at or near "\"`). Same rule as the
  main skill's remote-exec section.
- **Malware sweep is mandatory before restore** (the dump carries `ir_cron`): loop the
  `ir_act_server.code ILIKE '%COPY%PROGRAM%'/%pgrep%/%/var/tmp/%/%curl%/%wget%` query over each target DB.
  Clean here, but run it anyway.
- Note which source roles are **superuser** (`rolsuper`); recreate them NOSUPERUSER on the target.

## Where the domains actually terminate
nginx for these domains lived **on the source box itself** (`/etc/nginx/sites-enabled/*.conf` →
`proxy_pass 127.0.0.1:<port>`), not on the shared `.98` gateway. So the move needs its own nginx+certbot
story on the target, and `dig` each domain: some point straight at the source IP (certbot-on-host), one is
Cloudflare-fronted, one points at a *third* box via an expired zone. Re-check DNS for the whole set before
proposing repoint-vs-proxy — see the main skill's "Post-cutover: DNS" section.

## Reporting (this user)
One recon table (service | odoo ver | db | db size | filestore | image | domain | port) + the two open
questions (which services? new PG on target y/n) + the phase plan as a numbered list, destructive step
last. Wait for the bare-number/"ok" before touching either host. "ok" that lands after a 2-question reply
answers BOTH — restate what you took it to mean in the next message.
