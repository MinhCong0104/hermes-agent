# Campaign C — `supervisor --keepalive` (postgres-user, on-disk binary)

Third distinct family seen on this fleet, confirmed 2026-08-18 on a host that already ran
Campaign A's dropper. Distinct from A (`.odoo_pg_health` / `dns-filter`) and B (Armada fileless
root). Same entry vector as A: PostgreSQL superuser + `COPY ... TO PROGRAM`.

## Process signature
```
postgres 3432584 786% 17.5% /var/lib/postgresql/supervisor -o 193.41.68.194:53535 --keepalive
```
- Name `supervisor` — deliberately plausible next to a real process-manager binary.
- `-o <ip>:<port>` is the XMRig-style pool arg. Port **53535** (not 3333/8029/33333).
- `--keepalive` flag; two simultaneous ESTAB sockets to the same C2.
- **`PPid=1`** (setsid-reparented) — parent gives you nothing.
- ~2.1 GB RSS, 786% CPU, load average ~8.5 on the host.

## Filesystem
| Path | Note |
|---|---|
| `/var/lib/postgresql/supervisor` | the miner, **still on disk** (unlike Campaign B), `-rwx------ postgres postgres`, ~9.8 MB |
| `/proc/<pid>/cwd -> /var/lib/postgresql/17/main` | cwd is the **PG data directory** — strong tell that PG spawned it |
| `/var/tmp/.odoo_pg_start` | Campaign A dropper, re-used as the respawner |

`lsattr` shows **no** immutable flag on this one (`--------------e-------`), so plain `rm` works —
do not assume `chattr -i` is always needed; check, don't guess.

## Persistence
```
crontab -u postgres -l
*/5 * * * * /var/tmp/.odoo_pg_start >/dev/null 2>&1
```
That is the whole persistence — **no** `/etc/cron.d` entry, **no** systemd unit, **no** root crontab.
A host can therefore be dirty while every Campaign-B check comes back clean. Always run
`crontab -u postgres -l` (and for every other service user) even when the system-wide spots are empty.

## IOC block-list
```
193.41.68.194        # C2 / pool, port 53535
```
`iptables -I OUTPUT -d 193.41.68.194 -j DROP`

## Confirmed root cause on this host
- PG17 listening `0.0.0.0:5432` with **no iptables rule for 5432 at all** (`iptables -S INPUT | grep 5432` → empty).
- Role `odoo` was **SUPERUSER** → `COPY FROM PROGRAM` available to anyone who authenticates.
- DB password visible in `ps aux` because Odoo was launched as
  `odoo --db_host <public-ip> --db_port 5432 --db_user odoo --db_password <plaintext> --dev=xml,qweb`.

Note the host ALSO ran a second, freshly-built PG14 cluster on 5433 that *was* firewalled and had
NOSUPERUSER roles — and that cluster held. Hardening one cluster does nothing for the other; see the
"every listening PG port" pitfall in SKILL.md.

## Cleanup that worked (one session, no app downtime)
```bash
kill -9 <pid>
iptables -I OUTPUT -d 193.41.68.194 -j DROP
crontab -u postgres -r
rm -f /var/lib/postgresql/supervisor /var/tmp/.odoo_pg_start /var/tmp/.odoo_pg_health
```
Then close the vector (firewall 5432, `ALTER ROLE odoo NOSUPERUSER CREATEDB CREATEROLE`) and
verify: load 8.56 → 1.22, no outbound non-internal sockets, all app HTTPS endpoints still 200,
DB connection count unchanged.
