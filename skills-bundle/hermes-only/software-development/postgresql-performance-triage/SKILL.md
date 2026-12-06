---
name: postgresql-performance-triage
description: Diagnose and fix PostgreSQL slowness/failure reports on shared multi-tenant hosts (Odoo + Metabase + other apps on one PG instance) — connection-slot exhaustion, idle-connection leaks, work_mem/timeouts, and how to change max_connections safely with a one-shot restart. Use when a user says "reports fail", "BI tool errors out", "DB slow when running dashboards", or "too many clients already".
---

# PostgreSQL performance triage (shared host, Odoo + BI tools)

Use when someone reports "báo cáo lỗi", "Metabase/BI fails", "DB slow", "query nhiều nên lỗi" on a
server where ONE PostgreSQL instance serves several Odoo containers plus a BI tool.

**The user's theory is usually wrong.** "Lỗi do query nhiều" almost never means slow queries —
on shared Odoo hosts it means **connection slots ran out**. Check that first; it takes 30 seconds
and closes most cases.

## Triage order (stop as soon as one hits)

1. **Connection slots — the #1 cause**
   ```sql
   SELECT count(*)||' / '||current_setting('max_connections') FROM pg_stat_activity;
   SELECT datname,usename,client_addr,state,count(*) FROM pg_stat_activity
     GROUP BY 1,2,3,4 ORDER BY 5 DESC LIMIT 15;
   ```
   `98/100` or `100/100` = found it. Then confirm in the log:
   ```
   grep -ihE 'too many clients|remaining connection slots|out of memory|temporary file|canceling statement|deadlock' \
     /var/log/postgresql/postgresql-*.log | tail -25
   ```
   Two distinct messages, same root cause:
   - `FATAL: sorry, too many clients already` — normal roles hit the wall.
   - `FATAL: remaining connection slots are reserved for roles with the SUPERUSER attribute` —
     the last `superuser_reserved_connections` (default 3) are held back; non-superuser BI roles
     get this instead. Both mean **max_connections is exhausted**.

2. **Idle-connection leak** (the thing that fills the slots)
   ```sql
   SELECT usename,count(*) FROM pg_stat_activity
    WHERE state='idle' AND now()-state_change > interval '1 hour' GROUP BY 1;
   ```
   BI tools (Metabase) keep a pool open and never release it — 21 idle-over-an-hour sessions
   holding slots while Odoo workers get FATAL'd is the classic shape.
   Note `idle_in_transaction_session_timeout` does **NOT** catch these — those sessions are plain
   `idle`, not `idle in transaction`. You need `idle_session_timeout` (PG 14+).

3. **Over-subscription arithmetic** — the structural bug
   ```
   for c in <containers>; do docker exec $c sh -c 'grep -hE "db_maxconn|^workers|max_cron_threads" /etc/odoo/odoo.conf'; done
   ```
   Sum every app's declared pool and compare to `max_connections`. Real case: 64+100+64+64 = **292
   declared against max_connections=100** — 3× over-subscribed, so whoever connects first wins and
   the rest get FATAL. Odoo needs roughly `workers × 2 + max_cron_threads` in practice, far below
   the configured `db_maxconn`.

4. Only if 1–3 are clean, look at actual query cost: `pg_stat_statements` (check
   `SELECT extname FROM pg_extension` — it may be preloaded in `shared_preload_libraries` but the
   extension never `CREATE EXTENSION`-ed), `log_min_duration_statement`, `work_mem`, temp files.

## Where the real settings live

`postgresql.conf` lies. A previous tuning pass usually wrote `ALTER SYSTEM` values into
`postgresql.auto.conf`, which overrides it (e.g. conf says `shared_buffers = 128MB`, runtime says
2GB). Always resolve the source:
```sql
SELECT name,setting,sourcefile,sourceline FROM pg_settings
 WHERE name IN ('max_connections','shared_buffers','work_mem','statement_timeout');
SHOW config_file;
```
Edit through `ALTER SYSTEM` when `postgresql.auto.conf` is already in play — keeps one source of
truth instead of a third competing file.

## Fix sequence (least disruptive first)

**Step 1 — reclaim slots immediately, zero downtime:**
```sql
SELECT pg_terminate_backend(pid) FROM pg_stat_activity
 WHERE usename='metabase' AND state='idle' AND now()-state_change > interval '1 hour';
```
BI pools reconnect transparently. 100/100 → 79/100 instantly.

**Step 2 — raise the ceiling (needs restart):**
```sql
ALTER SYSTEM SET max_connections = 200;
```
Sanity-check RAM before doubling: worst case ≈ `max_connections × work_mem` on top of
`shared_buffers`. 200 × 12MB = 2.4GB on an 11GB box is fine.

**Step 3 — scope timeouts to the offending role, NEVER globally.**
A global `statement_timeout` will kill Odoo cron jobs, module installs and long migrations. Do:
```sql
ALTER ROLE metabase SET statement_timeout = '300s';
ALTER ROLE metabase SET idle_session_timeout = '15min';
```
Verify with `SELECT rolname,rolconfig FROM pg_roles WHERE rolname='metabase';`
(If you already set them via `ALTER SYSTEM`, undo with `ALTER SYSTEM RESET <param>` before restart.)

**Step 4 — restart, with an explicit warning first.**
`max_connections` requires a restart. Back up both files, then:
```
cp $(psql -tAc 'SHOW config_file') <same>.bak-YYYYMMDD
cp /var/lib/postgresql/<ver>/main/postgresql.auto.conf /root/postgresql.auto.conf.bak-YYYYMMDD
systemctl restart postgresql@<ver>-main
```
Downtime is ~2 seconds; Odoo containers reconnect on their own and do **not** need restarting.

**Step 5 — verify (all of these, not just the first):**
```
systemctl is-active postgresql@<ver>-main
psql -tAc "SELECT count(*)||' / '||current_setting('max_connections') FROM pg_stat_activity;"
docker ps --format '{{.Names}}|{{.Status}}'
for c in <containers>; do docker logs --since 2m $c 2>&1 | grep -icE 'OperationalError|could not connect'; done
```
All app-log counts must be `0`. Wait ~20s before checking — connection counts right after restart
look artificially low until the pools warm back up.

**Step 6 (optional, later)** — lower each app's `db_maxconn` so the sum fits under
`max_connections`. Requires restarting each container, so schedule it; it is prevention, not a fix.

## Pitfalls

- **Announce the restart before doing it, in plain prose, and get an explicit OK.** This is an
  irreversible-ish production interruption: name the affected apps, the expected 2–5s outage, and
  the backups taken. Terse style off for that paragraph.
- **Quoting through SSH is where these sessions burn time.** Nested `'...'` inside
  `ssh host '...'` breaks on every SQL string literal. Use double quotes for the outer SSH command
  and `\"...\"` / `\x27` for the inner SQL, or put `psql -tA -F'|'` output through a heredoc-free
  one-liner. `||` string concat inside a single-quoted SSH payload is a common failure —
  `psql -tA -F'|' -c "SELECT name,setting FROM ..."` avoids concat entirely.
- `docker exec <c> sh -c '...'` may need approval on some setups; batch the per-container greps
  into a single call instead of one call per container.
- Don't confuse Odoo's `db_maxconn` (per-app pool ceiling) with PG's `max_connections`
  (server-wide). Fixing only one side leaves the bug.
- A BI tool showing dozens of `SET SESSION CHARACTERISTICS AS TRANSACTION ISOLATION LEVEL READ
  COMMITTED` / `select current_catalog` as its `query` with hours of duration is **not** a slow
  query — that's the last statement a pooled, idle connection ran. Read `state`, not `query`.
- **A BI tool has TWO kinds of DB identity — don't conflate them.** `metabase` (the role reading
  Odoo DBs as a *data source*) and the role backing its own *application* DB are different things
  with different blast radius. Before touching a role named after the tool, check what it is
  actually connected to: `SELECT usename,datname,count(*) FROM pg_stat_activity GROUP BY 1,2;` —
  `metabase | fata-prod | 4` means that role serves dashboards, so `ALTER ROLE` / password changes
  there break reporting. When adding an app DB (e.g. migrating Metabase off H2), create a **separate**
  role+DB (`metabase_app`) rather than reusing it. Procedure, including the `pg_hba.conf` per-role
  line for the docker bridge range and `pg_reload_conf()` (reload, not restart):
  `odoo-docker-migration` → `references/container-recreate-safety.md`.
- **A BI tool on H2 is a CPU consumer that never shows up in `pg_stat_activity`.** If the tool's own
  app DB is a file (`MVStore` thread burning CPU, `WARNING: Using Metabase with an H2 application
  database is not recommended`), no amount of PG tuning touches it — the work isn't happening in
  Postgres. Check the tool's storage backend before spending the session on cluster settings.
