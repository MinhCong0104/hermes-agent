# Closing publicly-exposed app ports on a live host (zero downtime)

Executed on 101.99.3.122 after infection #4, whose vector was `-P INPUT ACCEPT` plus Odoo
`--dev=xml,qweb` published to the internet. Went from ~14 internet-reachable ports to 5
(22/80/443 + two the operator kept), 3 Odoo containers out of dev mode, **zero service downtime**
beyond three ~30s container restarts. Nothing here needs a maintenance window.

Section 7 (added after infection #6) covers the follow-up the earlier rounds kept deferring:
flipping the policy itself to `-P INPUT DROP` on a live prod host without locking yourself out.

---

## 0. The mechanic that decides everything: INPUT vs DOCKER-USER

A docker-published port **never traverses the INPUT chain** — DNAT in `nat/PREROUTING` rewrites the
packet and it goes to `FORWARD` → `DOCKER-USER`. So:

| Listener | Chain | `--dport` to match |
|---|---|---|
| `docker-proxy` (a container's published port) | `DOCKER-USER` | the **container-internal** port |
| host process (node, python, postgres on host) | `INPUT` | the actual listening port |

The container-internal port is the trap. `38069:8069` publishes 38069 on the host, but by the time
the packet reaches `DOCKER-USER` it is addressed to **8069**. A rule written against 38069 matches
nothing and the port stays open while `iptables -S` looks convincing.

```bash
ss -lntp | grep docker-proxy          # host-side ports
docker ps --format '{{.Names}} {{.Ports}}'   # read the RIGHT side of each mapping
```
Three Odoo containers published `18069/28069/38069` — all three collapse to a single
`--dport 8069` rule in `DOCKER-USER`.

## 1. Prove nothing legitimate uses the direct port

Two checks, both cheap, both must come back clean before you block anything:

```bash
# a) every nginx upstream — if they're all loopback, the public port is decoration
grep -rhoE 'proxy_pass +https?://[^;]+' /etc/nginx/sites-enabled/ /etc/nginx/conf.d/ | sort -u
#   proxy_pass http://localhost:18069        <- loopback, safe to firewall 18069
#   proxy_pass http://127.0.0.1:4000

# b) live external sessions on the candidate ports
ss -tn state established | awk '{print $3, $4}' \
  | grep -E ':(8069|18069|28069|38069|9000|9001|3000|4000)\b' \
  | grep -vE '127\.0\.0\.1|172\.|100\.6[4-9]|100\.7[0-9]'
```
`grep -rn 'sites-enabled'` alone misses upstreams — nginx `sites-enabled` are usually symlinks into
`sites-available`, and `.bak` copies there produce phantom matches. Grep both, filter `.bak`.

**Anything with a live external session goes to the user as a question, not into the batch.** Here
`8989` (a `face_recognize` service) had an ESTAB from `216.180.246.151` — plausibly a real attendance
device. Asked; operator said "8989 ko chặn". Blocking it would have broken hardware nobody would have
connected back to the firewall change for days.

Minio deserves the same check and usually passes: `S3_PUBLIC_URL` pointing at
`https://<domain>/vni-media` with an nginx `location ~ ^/(vni-media|vni-private)/ → localhost:9000`
means the browser never touches `:9000` directly.

## 2. Apply, mirroring the existing rule shape

Copy whatever allow-list the host already uses for PG so the chain stays readable:

```bash
# docker-published (container-internal dports!)
for P in 8069 8072; do
  iptables -I DOCKER-USER -s 100.64.0.0/10 -p tcp --dport $P -j RETURN   # tailscale
  iptables -I DOCKER-USER -s 172.16.0.0/12 -p tcp --dport $P -j RETURN   # docker bridges
  iptables -I DOCKER-USER -s 127.0.0.0/8   -p tcp --dport $P -j RETURN
done
iptables -A DOCKER-USER -p tcp -m multiport --dports 8069,8072 -j DROP

# host processes
for P in 3000 3001 4000; do
  iptables -I INPUT -s 127.0.0.1/32  -p tcp --dport $P -j ACCEPT
  iptables -I INPUT -s 100.64.0.0/10 -p tcp --dport $P -j ACCEPT
  iptables -I INPUT -s 172.16.0.0/12 -p tcp --dport $P -j ACCEPT
  iptables -A INPUT -p tcp --dport $P -j DROP
done
netfilter-persistent save
```
`RETURN` (not `ACCEPT`) in `DOCKER-USER` — it hands the packet back to `FORWARD` so docker's own
chains still apply.

## 3. Verify from OUTSIDE plus every public URL

On-host `curl 127.0.0.1` proves nothing about the firewall, and `nc` from outside proves nothing
about the app. Run both, from your own machine:

```bash
for p in 8069 18069 28069 38069 3000 4000 9000 9001; do
  printf '%s:' $p; timeout 5 nc -z <public-ip> $p 2>/dev/null && echo OPEN || echo closed
done
for u in https://a.example https://b.example; do
  printf '%s ' $u; curl -s -o /dev/null -w '%{http_code}\n' --max-time 20 $u
done
```
Expect `closed` on every blocked port and unchanged HTTP codes on every site. A **404 that is 404
both externally and on `127.0.0.1`** is the app's own state, not your firewall — check the loopback
before chasing it.

---

## 4. `--dev=xml,qweb` lives in the mounted `entrypoint.sh`, not compose or `odoo.conf`

Grepping `compose*.yaml` and `config/*.conf` for `dev=` returns **nothing** — the compose only sets
`command: ["odoo"]` and mounts an entrypoint:

```yaml
volumes:
  - ./config/dev/entrypoint.sh:/entrypoint.sh
```
The flag is hardcoded inside, typically duplicated across four `exec odoo` branches
(`odoo`/`-*` × MODULE set/unset):

```bash
exec odoo "$@" "${DB_ARGS[@]}" --dev=xml,qweb --without-demo=all -d vni3 -u vni_edu_website
```
Follow the mount, not the compose:
```bash
docker inspect <c> --format '{{index .Config.Labels "com.docker.compose.project.config_files"}}'
grep -n 'entrypoint.sh' <that compose>      # then read the host-side path of the mount
```

Because the file is **bind-mounted from the host**, editing it needs only `docker restart` — no
rebuild, no `compose up`, no image push.

Edit with python `str.replace` and print the count (`sed` chokes on the surrounding quoting, and the
count catches the "only 3 of 4 branches changed" mistake):
```bash
F=/opt/.../config/dev/entrypoint.sh
cp "$F" "$F.bak-$(date +%Y%m%d)"
python3 - "$F" <<'PY'
import sys
p = sys.argv[1]; s = open(p).read(); n = s.count("--dev=xml,qweb ")
open(p, "w").write(s.replace("--dev=xml,qweb ", "")); print("replaced:", n)
PY
```
Include the trailing space in both needle and the intent — dropping it leaves a double space in the
command line (harmless) but the count is what you check: expect **4** per file.

### Restart order: least-consequential container first
`vni-hrm-dev-18` (dev, no nginx vhost) → `vni-elearning-18` → `vni-dev-18` **last**, because that one
backs the production `erp.vni.edu.vn`. Verify each before starting the next:
```bash
docker restart <c>; sleep 30
docker ps --filter name=<c> --format '{{.Names}} {{.Status}}'
curl -s -o /dev/null -w '%{http_code}\n' --max-time 20 http://127.0.0.1:<host-port>/web/login
docker logs --since 2m <c> 2>&1 | grep -icE 'traceback|FATAL|OperationalError'   # want 0
ps aux | grep -c '[-]-dev=xml,qweb'     # counts down as you go; 0 at the end
```
`ps aux | grep -c '[-]-dev=xml,qweb'` across the whole host is the single number that says whether
the job is finished — Odoo forks per worker, so one container contributes 4-6 processes and a
partial fix is invisible in `docker ps`.

Note the ordering subtlety worth telling the operator: closing port 18069 did **not** neutralise dev
mode, because nginx reaches it over `443 → localhost:18069`. Firewall and `--dev` removal are two
independent halves of the same fix.

## 5. What deliberately stayed open, and why to say so

Ending with an explicit keep-list stops the operator feeling there is silent unfinished work:

| Port | Decision |
|---|---|
| 22 / 80 / 443 | required |
| 8989 `face_recognize` | operator's call — live external device session |
| 9191 `pulse-agent` | fleet's own monitoring agent (see SKILL.md counter-example). **Aug 26: operator chose to stop+disable it** (`systemctl stop && disable`, binary + unit file kept → re-enable with `systemctl enable --now pulse-agent`). After stopping, the port disappears from the keep-list; `/root/watchdog.sh` cron remains as the on-host alerting layer. |

Round-5 corollary (Aug 26): even after this lockdown, infection #5 landed within hours. The
lockdown closed the *known* doors but `-P INPUT ACCEPT` remained, and the round-5 dropper was never
identified (the re-dropped cron was rejected by cron itself). **Infection #6 followed the same day**
— at which point the operator approved the default-deny flip, executed as section 7.

---

## 7. Flipping `-P INPUT DROP` on a live prod host (executed, infection #6)

The step every earlier round deferred. Done on a box reachable only over SSH, no console, with
password auth disabled — i.e. a wrong allow-list is an unrecoverable lock-out. It still took under
ten minutes and cost zero downtime, because of the ordering below. **Do not compress these phases
into one command.**

### 7a. Enumerate what the allow-list must contain — from the box, not from memory
```bash
iptables -S INPUT                          # existing per-port pairs stay; they're now redundant but harmless
ip -o -4 addr show | awk '{print $2, $4}'  # every docker bridge + tailscale iface
ss -tn state established | grep -vE '127.0.0.1|172\.|100\.64|::1'   # who is talking to you RIGHT NOW
dpkg -l | grep -cE 'iptables-persistent|netfilter-persistent'
```
The `ip -o -4 addr` output is the part people get wrong: this host had **seven** docker bridges
(`172.17–172.23`), all covered by one `172.16.0.0/12`, plus `tailscale0 100.76.14.8/32` covered by
`100.64.0.0/10`. Missing either range kills every container's inbound-to-host traffic.

### 7b. Add allows FIRST, with policy still ACCEPT — verify, then change policy
Appending allows while the policy is still ACCEPT is a complete no-op traffic-wise, so it is free to
get wrong and free to inspect:
```bash
iptables -A INPUT -i lo -j ACCEPT
iptables -A INPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT   # ← the one that saves your SSH session
for p in 22 80 443 8989; do iptables -A INPUT -p tcp --dport $p -j ACCEPT; done
for b in 172.16.0.0/12 100.64.0.0/10; do iptables -A INPUT -s $b -j ACCEPT; done
iptables -A INPUT -i tailscale0 -j ACCEPT
iptables -A INPUT -p udp --dport 41641 -j ACCEPT      # tailscale direct
iptables -A INPUT -p icmp -j ACCEPT
iptables -S INPUT | tail -12                          # eyeball before committing
curl -sk -o /dev/null -w '443=%{http_code}\n' https://127.0.0.1/
```
`ESTABLISHED,RELATED` must be in place before the policy flips or every existing connection —
including the SSH session you are typing into — dies the instant the default becomes DROP.

Keep the pre-existing `--dport X -j DROP` rules where they are. They sit *above* the broad
`-s 172.16.0.0/12 -j ACCEPT` lines only for ports you deliberately closed, and leaving them in place
means the docker/tailscale blanket-allow doesn't silently re-open 5433/3000/4000 to the bridges.

### 7c. Arm a self-healing rollback before the flip
One backgrounded line converts "locked out permanently, drive to the DC" into "wait five minutes":
```bash
iptables-save > /root/iptables_before_drop_$(date +%Y%m%d).rules
nohup sh -c "sleep 300; iptables -P INPUT ACCEPT" >/dev/null 2>&1 &
iptables -P INPUT DROP
```
Five minutes is enough to run the whole external verification and short enough that a mistake
self-heals before the operator notices. Note this **only restores the policy**, not the rule set —
that's what the `iptables-save` dump is for.

### 7d. Verify from outside within the rollback window
```bash
for p in 22 80 443 8989 5432 5433 9000 9001 18069 28069 38069 5544 3000 4000; do
  printf '%s: ' $p; timeout 4 nc -z <public-ip> $p 2>/dev/null && echo OPEN || echo closed
done
ssh root@<host> 'echo SSH_OK; curl -sk -o /dev/null -w "https=%{http_code}\n" https://127.0.0.1/; docker ps --format "{{.Names}} {{.Status}}"'
```
A **new** SSH session (not the one you already hold) is the real test — the existing one survives on
the conntrack rule regardless. Result here: only 22/80/443/8989 answered, https=200, all 8 containers
Up.

### 7e. Cancel the rollback, then persist — and prove the save landed
```bash
pkill -f 'sleep 300'
cp /etc/iptables/rules.v4 /etc/iptables/rules.v4.bak-$(date +%Y%m%d)
netfilter-persistent save
grep -E '^:INPUT' /etc/iptables/rules.v4      # must show ':INPUT DROP [...]'
ls -la /etc/iptables/rules.v4                 # mtime must be NOW
```

### Two failure modes that hit during this exact sequence

**An ssh batch that returns EMPTY output did not run — never read blank as success.** The first
attempt at 7e came back with a completely empty stdout, and the natural reading is "quiet success".
It wasn't: `rules.v4` still had the old mtime and the `.bak` file did not exist. Any batch whose
`echo` labels don't come back has not executed. Re-issue it and read the actual artifact
(file mtime, `grep` of the saved content), never the exit code.

**Nested quoting inside `$(...)` inside `ssh '...'` mangles the verification, not the action.**
```bash
ssh host 'echo "policy: $(iptables -S INPUT | head -1)"'      # fine
ssh host 'echo "$(grep -c \"^:INPUT DROP\" /etc/iptables/rules.v4)"'
#   -> grep: DROP": No such file or directory      (and a misleading "0")
```
The escaped inner quotes survive the outer single-quote layer but not the `$( )` re-parse, so grep
sees two arguments. Symptom: a check that reports `0`/empty for something you can see is present.
Move greps with quoted patterns out of `$( )` — run them as plain commands on their own line.

---

Still open after all of this, and worth naming rather than doing unasked: the root SSH password and
the PG role password. Rotating them is section-3-of-the-incident work with its own approval, and on
a key-only host the SSH password rotation is zero-risk while the PG one requires touching every
`.env` and restarting each container in turn.

### 7f. Epilogue — default-deny did NOT stop the next infection
Round #7 landed hours after this flip, through `https://<host>/web/database/manager` on port **443**.
That is not a failure of section 7; it is the point at which port-based hardening is finished and the
remaining surface is *inside the services you must keep published*. When you finish this playbook,
the very next check is what answers on 80/443:
```bash
grep -rhn 'proxy_pass\|server_name' /etc/nginx/sites-enabled/
curl -sk -o /dev/null -w '%{http_code}\n' https://127.0.0.1/web/database/manager   # 200 = finding
ls -la /var/log/nginx/     # empty dir = access log wiped; you are blind on 443 until nginx -s reopen
```
See `references/odoo-db-manager-vector-iocs.md`.

**"Why can you still run commands with the password?" — a fair operator question after SSH lockdown.**
`sshpass -p '<pass>'` keeps working on a key-only host because sshd offers publickey first, the key
succeeds, and the password prompt never appears — so the string is simply discarded. Prove it in one
call rather than explaining:
```bash
sshpass -p '<pass>' ssh -o PubkeyAuthentication=no -o PreferredAuthentications=password root@h true
#   -> Permission denied (publickey).            password auth genuinely off
ssh -o PasswordAuthentication=no -o BatchMode=yes root@h 'echo KEY_ONLY_OK'
sshpass -p '<pass>' ssh root@h 'journalctl -u ssh -n3 --no-pager | grep Accepted'
#   -> Accepted publickey ...                    the password was never used
```
Consequence worth stating: the password is now only reachable via provider console/rescue, `su`, and
`sudo` — still worth rotating, but it is neither the attacker's door nor the agent's.

## 8. Enabling PG connection logging when it silently does nothing

`ALTER SYSTEM SET log_connections='on'` + `pg_reload_conf()` can report success while **zero log
lines are ever written**. The failure chain seen here: `logging_collector=off` (default on Debian
packaging) means stderr goes to systemd redirect or a plain fd — and if that target file was deleted
(by the attacker, at drop time), every log line vanishes into a deleted inode. Diagnose:

```bash
sudo -u postgres psql -tAc "SELECT name,setting FROM pg_settings WHERE name IN ('logging_collector','log_destination','log_directory');"
ls -l /proc/<postmaster-pid>/fd/1 /proc/<postmaster-pid>/fd/2    # -> ".../xxx.log (deleted)" = smoking gun
ls -lt /var/log/postgresql/                                       # empty or stale dir mtime
```

Fix needs a restart (`logging_collector` is post-start only):
```bash
ALTER SYSTEM SET logging_collector='on';
ALTER SYSTEM SET log_directory='/var/log/postgresql';
ALTER SYSTEM SET log_filename='postgresql-17-main-%Y-%m-%d.log';
ALTER SYSTEM SET log_rotation_age='1d';
ALTER SYSTEM SET log_line_prefix='%m [%p] %q%u@%d %h ';   # %h = client IP — the whole point
systemctl restart postgresql@17-main                       # ~seconds; pools rebuild, apps reconnect
```
Then assert end-to-end: a probe connection produces a `connection received: host=` line in a real
file, app-side error greps come back 0, and the established-connection count rebuilds (a drop right
after restart is normal pool churn, not an outage). Ask before restarting prod PG; off-peak preferred.
Also note: `stat -c %y` on the log directory dating to the malware-drop minute is anti-forensics
evidence — record it, don't just fix around it.
