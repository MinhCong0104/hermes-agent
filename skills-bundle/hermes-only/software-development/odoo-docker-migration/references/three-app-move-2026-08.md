# Concrete migration: 3 Odoo15 Docker apps, .239 → .175 (2026-08)

Session-specific record backing the umbrella skill. Full runbook: `/home/doan/guide_move_odoo15_v2.md` on local machine.

## Topology
- Source `.239` (103.214.9.239, plink root, port 22): host PG14 :5432, 3 containers `cholessennew15` / `greenlifepharma15` / `37_rovajsc`, image `pmt/odoo15:v1` (2.19GB), filestores under `/root/odoo/odoo15_<app>` (6.9G + 7.0G + 3.5G).
- Target `.175` (103.253.20.175, ssh port 9996 root): already ran PG17 :5432 (other Odoo containers). New PG14 cluster :5433 via `pg_createcluster --port 5433 --start 14 main` (apt install alone didn't create it — PGDG on Ubuntu 22.04).

## App ↔ role ↔ DB ↔ domain map
| App | DB user | DB name | Ports | Public domain (nginx on .239) |
|---|---|---|---|---|
| cholessennew15 | enmed | enmed | 1101/1102 | cholessennew.com |
| greenlifepharma15 | greenlifepharma | greenlifepharma | 1108/1109 | greenlifepharma.vn |
| 37_rovajsc | taisan15 | rovajsc | 9001/9002 | rovajsc.vn (+ assetstc.viete.one via Cloudflare) |

DBs were tiny (7–10MB dumps) despite 17.4G filestores — dump/restore took seconds, filestore rsync dominated.

## Container command (needed for `docker run` on target)
Image entrypoint is `bash`, so the command must be passed explicitly:
`python3.8 /odoo-15/odoo15/odoo-bin -c /odoo-15/config/odoo.conf`
Mount `-v /root/odoo/odoo15_<app>:/odoo-15`, `--restart unless-stopped`.

## Verification used
Row counts matched exactly both sides: enmed partner=6/so=0, greenlifepharma 8/7, rovajsc 2097/89.

## Config rewrite (each /root/odoo/<app>/config/odoo.conf, backup .bak-239)
```
db_host = 172.17.0.1
db_port = 5433
db_user = <role>
db_password = <from /root/pg14_roles.txt on .175>
```

## Security context (why NOSUPERUSER matters here)
Both servers had prior cryptojacking via superuser PG roles + `COPY TO PROGRAM` (see cryptojacking-incident-response skill). New PG14 roles created NOSUPERUSER, listen 127.0.0.1+172.17.0.1 only, iptables DROP :5433 except 172.16.0.0/12 + lo.

## Three bugs that surfaced only at cutover (in the order they bit)
1. **Config clobbered by delta rsync** → all 3 apps showed `/web/database/selector`, `numbackends = 0`. Fixed by re-running the config-rewrite script + restart.
2. **`web.base.url` still pointed at old host** (`http://103.214.9.239:1102`, and `http://localhost:9001` for rovajsc) → Internal Server Error via the new IP. Fixed with `UPDATE ir_config_parameter` per DB + restart.
3. **`pg_restore -O --no-owner` left all objects owned by `postgres`** → `permission denied for table ir_module_module`, `Failed to load registry`, WorkerCron crashing. Only visible in `/root/odoo/<app>/config/odoo.log` (the `logfile` target), NOT `docker logs`. Fixed with `scripts/fix-db-owner.sh`; after that all 3 returned HTTP 200.

## Disk pressure on target
After filestore transfer .175 hit 96% (4.4G free). Reclaimed ~20G → 76% with: `docker builder prune -f` (15.8G, the big one), removing 3 unreferenced images, `docker volume prune -f`, `journalctl --vacuum-size=50M`, `apt-get clean`, plus deleting the transferred `odoo15_v1.tar` and dump files. Map containers→images first — the user correctly flagged that `luan/mrpig_v2` was in use by container `mrvinh` when the naive "unused images" read suggested otherwise.

## State at handoff
Phases 1–4 complete: all 3 apps serving HTTP 200 from `.175` against PG14 :5433. Phase 5 (drop `.239` DBs + dumps + old containers, NOSUPERUSER the 7 legacy roles on `.239`) pending ≥1 week of stability. **DNS not yet moved** — the 3 domains still resolve to `.239`, so the user must either repoint DNS to `.175` (and open those app ports there) or change `proxy_pass` in the `.239` nginx vhosts to `http://103.253.20.175:<port>`.
