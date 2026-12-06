---
name: dockerized-app-production-readiness
description: "Take a Docker Compose app (API + worker + Postgres + Redis + nginx) to production-ready: pg_dump backup + verified restore scripts with a real restore drill, internal-only Prometheus metrics, a route-sweep security test (auth/CSRF/tenant/RBAC/secrets on every route), edge hardening checked with real requests, README deploy/backup/troubleshooting. Use for 'phase production readiness', 'làm backup/restore', 'monitoring', 'security test', 'rà bảo mật'."
version: 1.0.0
metadata:
  hermes:
    tags: [docker, compose, postgres, backup, restore, monitoring, prometheus, security, tenant-isolation, e2e, nginx]
---

# Dockerized app: production readiness

## User stance (doan)
- Picks work by number ("234"); do exactly those items, report back as a short numbered list.
- Verify with real runs: actual backup + restore drill, real requests from outside (LAN port probe,
  tunnel URL, attacker-style paths) before claiming anything is closed. No security theatre.
- Don't edit `.env`; list what the user must change there (Swagger on, perms 644, missing keys).
- Never touch the live dev DB destructively. Destructive restore is drilled on an isolated stack.

## Steps
1. **Backup** — `templates/backup.sh`: `docker compose exec -T postgres pg_dump -Fc` (no host client,
   creds stay in container) → `.partial` → `pg_restore --list` proves archive complete → mv →
   `.sha256` → prune by age. `backups/` chmod 700, umask 077, git-ignored.
   Not in dump: `.env`/encryption keys (store apart), Redis (rebuilt from DB rows), temp exports.
2. **Restore** — `templates/restore.sh`: `--verify` restores into `<db>_restore_check`, compares row
   counts per table, drops it (safe, schedule it). Full mode: type DB name, safety backup, stop
   api+worker, dropdb/createdb, `pg_restore --single-transaction --exit-on-error`, run migrate, start.
   On failure leave services stopped and say where the pre-restore dump is.
3. **Restore drill** — `scripts/restore-drill.sh`: copies compose + scripts to /tmp with its own
   `COMPOSE_PROJECT_NAME`, port and password; seed N rows → backup → write M more → restore → expect N,
   api `/ready` ok → `down -v`. Also test truncated dump and bad checksum are refused.
4. **Monitoring** — public `health` (liveness) + `ready` (DB+Redis); `metrics` in Prometheus text:
   queue counts per state (BullMQ `getJobCounts`), job/lookup/account counts by status via Prisma
   `groupBy`. Counts only, no ids/names/phones. nginx: `location = /api/v1/metrics { return 404; }`;
   scrape on the compose network. Document alert rules in README.
5. **Security sweep test** — `references/route-sweep-test.md`: enumerate Express routes from the
   running app, then for every route: anonymous → 401; non-GET with no / foreign-session CSRF → 403;
   other org → 400/404 only (after a control that each filled id returns <400 for its owner);
   lowest role → 403 on all writes; no GET body matches hash/token/ciphertext/qr. New endpoints are
   covered automatically.
6. **Edge audit with real requests** — from LAN IP: only nginx port open (`</dev/tcp/$IP/$p`);
   through the public URL: `/.env`, `/../.env`, `/assets/../../etc/passwd`, `/api/docs`, metrics,
   login burst until 429. SPA `try_files` fallback makes `/.env` return 200 index.html → add
   `location ~ /\. { return 404; }`. DB: credentials ciphertext has no plaintext markers; logs grep 0.
7. **README**: Backups and restore, Monitoring (+alerts), Tests, Production checklist
   (COOKIE_SECURE, SWAGGER off, keys set, chmod 600 .env, TLS in front, `TRUST_PROXY_HOPS` = proxies
   in front of the api incl. nginx), Troubleshooting table.

## Pitfalls
- **`docker compose exec -T` eats the script's stdin.** A later `read -p` confirmation gets EOF and
  the script exits 1 silently. Give every exec that doesn't consume input `< /dev/null` (also
  `compose stop/run -T/up`, nested `backup.sh`); only the pg_restore exec reads the dump on stdin.
- Restore prompt expects the DB name (`$POSTGRES_DB`), not the compose project name.
- `docker compose up` recreating api/worker drops env vars that were only passed inline (e.g. an
  encryption key not yet in `.env`) → accounts can't connect. Before recreating, save the running
  values: `docker inspect <ctr> --format '{{range .Config.Env}}{{println .}}{{end}}' | rg '^KEY=' > /tmp/x.env`
  (umask 077), then `set -a; . /tmp/x.env; set +a; docker compose up -d --no-build ...`. Tell the user.
- `TRUST_PROXY_HOPS` hardcoded 1 behind a tunnel/TLS proxy → login rate limit keys on proxy IP;
  make it an env var with default 1. With a Cloudflare Tunnel container in front of nginx, keep it at 1
  and fix the IP in nginx instead: `set_real_ip_from 172.16.0.0/12; real_ip_header CF-Connecting-IP;`.
  To verify, your own `curl ifconfig.me` IP must show up in the nginx access log.
- Sweep test: supertest agent methods by name `agent[method.toLowerCase()](url)`; exclude routes that
  legitimately return secrets to authorized users (QR endpoint) and assert them separately.
- POST that creates a job may return 201 not 202 — read the controller before asserting.
- **Schema change on a DB with data** (later feature work on the same stack): `scripts/backup.sh`
  first, check a hand-written migration for drift on a throwaway `postgres` container
  (`prisma migrate deploy` + `prisma migrate diff --from-url <tmp> --to-schema-datamodel schema.prisma
  --exit-code`, 0 = none), then `docker compose run --rm -T migrate < /dev/null` before recreating api/worker.
- A test that passes first try: mutate one assertion, confirm it fails, revert. Report that it was done.
- Hermes terminal refuses foreground commands containing `docker compose up`/`vite`/`dev`; run with
  `background=true, notify_on_complete=true` and write output to a log file.

## Verify
`pnpm run typecheck && pnpm run build && pnpm run test` (sweep test in the suite), restore drill,
`restore.sh --verify` on the dev dump, edge requests, e2e browser run (see `web-ui-build-and-verify`).

## Files
- `references/deploy-to-lan-host.md`: "deploy lên <ip> port N" behind a NAT gateway. Find where the
  public port really lands (raw TCP banner), pick a host with disk and docker, `git archive` + scp,
  generate `.env` secrets on the server, verify each hop, and give router options when the port is
  already SSH. Section 5 covers HTTPS with no router change: `cloudflared tunnel create` + `route dns`,
  a compose service under profile `tunnel`, `COOKIE_SECURE=true`, and the real client IP read from
  `CF-Connecting-IP`.
- `templates/backup.sh`, `templates/restore.sh` — copy to `scripts/`, adjust TABLES list.
- `scripts/restore-drill.sh` — isolated-stack drill; edit SRC path and seed SQL.
- `references/route-sweep-test.md` — vitest/supertest skeleton for the route sweep.
