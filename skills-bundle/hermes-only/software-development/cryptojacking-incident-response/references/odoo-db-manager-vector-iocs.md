# Vector: Odoo database manager exposed on 443 (`list_db = True`)

The vector that survived six rounds of firewall/SSH/PG hardening on one host, because every one of
those rounds hardened a *port*, and this one lives inside a port you must keep open.

## Why port-based hardening cannot see it

| Hardening round | What it closed | Why this vector survived |
|---|---|---|
| #1 PG firewall + NOSUPERUSER | 5432/5433 from internet | Odoo reaches PG from inside the docker network |
| #2 SSH key-only + rate limit | password brute force | no SSH session involved at all |
| #3–#5 app-port lockdown, `--dev=` removal | 8069/9000/18069/28069/38069… | manager is reached via nginx on **443** |
| #6 `-P INPUT DROP` default-deny | every unlisted port | 443 is explicitly allowed — it must be |

## Confirming it (two commands)

```bash
curl -sk -o /dev/null -w "%{http_code}\n" https://127.0.0.1/web/database/manager
curl -s  -o /dev/null -w "%{http_code}\n" http://127.0.0.1:<odoo-port>/web/database/manager
for f in $(find /opt -name odoo.conf -path '*config*'); do
  grep -Hn -iE 'admin_passwd|list_db|dbfilter|proxy_mode' "$f"
done
```

`200` on the 443 probe is the finding. Observed on the affected host — three instances, all three
exposed, one with a trivially guessable password:

```
/opt/<app>/vni_elearning/config/prod/odoo.conf : admin_passwd = 029JOJPSV939pjcs@   list_db=True  dbfilter=False
/opt/<app>/vni_dev/vni_edu/config/dev/odoo.conf: admin_passwd = 123@123a            list_db=True  dbfilter=False
/opt/<app>/vni_dev/vni_hrm/config/dev/odoo.conf: admin_passwd = YE$^Zqd%...          list_db=True  dbfilter=False
```

## Why it is RCE, not just data exposure

The manager offers **restore-from-uploaded-file**. Odoo runs as `root` inside these containers. A
restored dump can carry `ir_cron` + `ir_act_server` rows that execute on the next cron tick (see the
Campaign A section of the parent skill), and the backup/restore path itself handles attacker-supplied
archive content as root. Gate: one `admin_passwd` guess.

Evidence fingerprint matching the observed intrusions: miner runs as **root** with `PPid=1`, binary
unlinked, no `Accepted publickey` in the journal, no 5432 socket paired to the miner pid, no
`Failed password` — i.e. every other vector proves negative while root code still executes.

## Elimination table from the live incident (round #7)

| Suspect | Verdict | Proof run |
|---|---|---|
| SSH | ruled out | `sshd -T` → `passwordauthentication no`; `Failed password` count = 0/24h; every `Accepted publickey` from operator IPs |
| PG 5432/5433/5544 | ruled out | external `nc` closed; only `postgres` superuser on host cluster; `pg_execute_server_program` has **no members**; live `COPY TO PROGRAM` → `permission denied` |
| DB-resident `ir_cron` implant | ruled out | 18 DBs × 3 clusters swept, 0 droppers (1 false positive, see below) |
| App ports 8069/9000/18069/… | ruled out | external `nc` closed since default-deny |
| `8989` root FastAPI | ruled out | routes are FAISS + parameterised SQL, no exec path; sole external session was `crawler151.deepfield.net` (commercial scanner) |
| **443 → `/web/database/manager`** | **the vector** | `curl` → `200`; `list_db=True`; dev `admin_passwd = 123@123a` |

### The false positive worth remembering
`ir_act_server` id=986 in the prod DB matched an `ILIKE '%base64%'` predicate. It was an
admin-authored (`create_uid=2`, months-old) `vni.delivery.line` type-toggle. Odoo prepends a
boilerplate comment to every code-type server action that lists `b64encode, b64decode` — so that
predicate matches **every** legitimate action on every DB. Print `create_uid`, `write_date`, and the
full `code` before escalating.

## Remediation order (no downtime except 3× ~15s container restarts)

1. **nginx first** — zero downtime, instant, reversible:
   ```nginx
   location ^~ /web/database { return 404; }
   ```
   `nginx -t && nginx -s reload`. Re-probe: `curl -sk -w '%{http_code}' https://127.0.0.1/web/database/manager` → `404`.
2. **`nginx -s reopen`** in the same pass if `/var/log/nginx/` is empty — you need the access log
   before the next round or you are blind again.
3. **Config**: `list_db = False` and a real `dbfilter` (e.g. `dbfilter = ^%d$` or an explicit name)
   in all three `odoo.conf`. Restart each container **one at a time**, verify `/web/login` returns 200
   before touching the next.
4. **Rotate every `admin_passwd`** — especially any dev instance value. They are equal in power to
   the prod one because all three reach the same manager surface.
5. Re-probe from **outside** the host, not just localhost, and confirm `404`.

## Standing checks to fold into routine recon on any Odoo host

```bash
ps aux | grep -o '\-\-dev=[a-z,]*' | sort -u                    # dev mode (round #5 finding)
grep -rhn -iE 'list_db|dbfilter|admin_passwd' /opt/*/*/config/*/odoo.conf
curl -sk -o /dev/null -w '%{http_code}\n' https://127.0.0.1/web/database/manager
ls -la /var/log/nginx/                                          # empty = logs wiped, fix before hunting
```
