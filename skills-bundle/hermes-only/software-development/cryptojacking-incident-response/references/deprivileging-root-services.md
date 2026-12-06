# Taking a compromised web app off root (post-incident hardening)

The durable control after any app-level RCE. Patching the CVE closes *that* door; dropping root
means the *next* unknown door leads somewhere harmless. Do it in the same session as the upgrade —
the operator approves it readily while the incident is fresh.

Worked example: `vni_course` (Next.js under PM2, root) after CVE-2025-55182. Applies to any
Node/Python/Ruby app run by PM2, supervisor, or a hand-rolled `nohup`.

---

## 0. Recon before touching anything (one batched ssh call)

```bash
which node; readlink -f $(which node)          # is there an interpreter outside /root?
ls -d /root/.nvm/versions/node/*/
ss -lntp | grep -E ':(3000|3001|4000) '        # any port <1024 needs extra caps
stat -c '%n %U:%G %a' /opt/<app>
pm2 jlist | python3 -c '...'                   # cwd, exec path, args, interpreter, exec_mode
systemctl list-unit-files | grep -i pm2        # pm2-root.service = PM2 owns boot
```

Three questions this answers, all of which change the plan:
- **Interpreter reachable by a non-root user?** `/usr/bin/node` yes; `/root/.nvm/...` no (see §2).
- **Any listener below 1024?** If yes you need `AmbientCapabilities=CAP_NET_BIND_SERVICE`; here
  nginx owned 80/443 and the apps sat on 3000/3001/4000, so nothing extra was needed.
- **Where does the app's env come from?** See §3 — getting this wrong loses `DATABASE_URL`.

---

## 1. ⚠️ Pick the UID deliberately — `useradd -r` can collide with a container UID

The single most dangerous step, and it fails silently.

```bash
useradd -r -m -d /home/vniapp -s /usr/sbin/nologin vniapp
id vniapp        # uid=999(vniapp) gid=987(vniapp)
```

`999` is the top of the system range on Debian/Ubuntu — and it is also the UID that the official
`postgres` image assigns to its `postgres` user. A bind-mounted PG data dir therefore shows up on the
host as owned by your brand-new app user:

```
docker exec odoo-db id postgres            -> uid=999(postgres)
stat -c '%n %U:%G(%u:%g)' /opt/odoo16/postgresql-data
   /opt/odoo16/postgresql-data  vniapp:root(999:0)      # <-- app can write the DB's data files
```

De-rooting that hands the app write access to another service's database is a **net loss**. Check
before starting the service, not after:

```bash
# every host path any container mounts, with owner
for c in $(docker ps --format '{{.Names}}'); do
  docker inspect "$c" --format '{{range .Mounts}}{{.Source}} {{end}}' \
    | tr ' ' '\n' | grep -v '^$' | while read -r m; do
      [ -e "$m" ] && stat -c "  $c  %n %U:%G(%u:%g)" "$m"; done
done
# and the container-side UIDs you must avoid
for c in $(docker ps --format '{{.Names}}' | grep -iE 'db|postgres|mysql'); do
  printf '%s: ' "$c"; docker exec "$c" id postgres 2>/dev/null; done
```

Allocate outside both the system range and the common container UIDs (0–1000, and 999/70/26/999
for postgres variants, 1000/999 for mysql). 1500+ is empty on these hosts:

```bash
for u in $(seq 1500 1520); do getent passwd "$u" >/dev/null || { echo "free uid=$u"; break; }; done
for g in $(seq 1500 1520); do getent group  "$g" >/dev/null || { echo "free gid=$g"; break; }; done
useradd -r -u 1500 -U -m -d /home/<user> -s /usr/sbin/nologin <user>
```

Fixing it after the fact costs a restart and is easy to half-do — `usermod -u` does **not** rewrite
files outside the home directory:

```bash
systemctl stop <svc>
groupmod -g 1500 <user> && usermod -u 1500 -g 1500 <user>
chown -R <user>:<user> /opt/<app> /home/<user>
chown    <user>:<user> /var/log/<app>.log /var/log/<app>.err
find /opt/<app> /home/<user> -uid <old-uid> 2>/dev/null   # must be empty
stat -c '%n %U:%G(%u:%g)' <the-container-volume-that-collided>   # must no longer name your user
systemctl start <svc>
```

---

## 2. PM2 installed under `/root` cannot run `--uid` — use systemd instead

`pm2 start … --uid <user>` looks like the one-line answer. It fails when PM2 lives in root's nvm:

```
Error: Cannot find module '/root/.nvm/versions/node/v22.23.1/lib/node_modules/pm2/lib/ProcessContainerFork.js'
```

`--uid` drops privileges and *then* execs PM2's fork helper, so the child needs read access to the
PM2 install. `/root` is mode `700`:

```bash
stat -c '%n %U:%G %a' /root /root/.nvm        # /root ... 700   <-- the blocker
su -s /bin/bash <user> -c 'test -r /root/.nvm/versions/node/*/lib/node_modules/pm2/lib/ProcessContainerFork.js && echo YES || echo NO'
```

**Do not `chmod 755 /root`.** That exposes root's SSH keys, shell history, incident backups, and any
`.pg_passwords_*` file to every user on the box — strictly worse than the root-running app you are
trying to fix. Also do not reinstall PM2 globally just to satisfy this.

Migrate the unit to systemd. It removes the dependency on root's home entirely and buys sandboxing
PM2 does not offer.

### 2a. The INTERPRETER may also live under `/root` — relocate it first

systemd hits the same `/root` mode-700 wall as `pm2 --uid` when the app's node is an nvm build.
`pm2 jlist` reports it per app, and apps on one host commonly disagree:

```bash
pm2 jlist | python3 -c '...'    # interp=/root/.nvm/versions/node/v22.23.1/bin/node  <- unusable
which node; readlink -f $(which node)          # /usr/bin/node = v18, fine for some apps
```

If the app needs the nvm version (AWS SDK v3 warns below node 20; Next 15.5 wants ≥18.17), copy the
whole runtime out of root's home rather than chmod'ing `/root` or reinstalling:

```bash
cp -a /root/.nvm/versions/node/v22.23.1 /usr/local/node-v22
chmod -R a+rX /usr/local/node-v22
ln -sf /usr/local/node-v22/bin/node /usr/local/bin/node22
/usr/local/bin/node22 -v
su -s /bin/bash <user> -c '/usr/local/bin/node22 -v'    # must print, not permission-denied
```

Then `ExecStart=/usr/local/bin/node22 …`. One copy serves every app on the host, and it survives the
eventual removal of nvm from root's profile. Check `package.json` `engines` first — absent on most of
these apps, so decide from the framework's own requirement and the SDK warnings in the existing logs.

The unit:

```ini
[Unit]
Description=<app> - runs as <user>, not root
After=network.target

[Service]
Type=simple
User=<user>
Group=<user>
WorkingDirectory=/opt/<app>
Environment=NODE_ENV=production
ExecStart=/usr/bin/node /opt/<app>/node_modules/next/dist/bin/next start -p 3001 -H 127.0.0.1
Restart=always
RestartSec=5

NoNewPrivileges=true          # no setuid escalation from a future RCE
PrivateTmp=true               # /tmp is per-service -> the miner drop pattern is contained
ProtectSystem=strict          # entire fs read-only except ReadWritePaths
ProtectHome=true              # /root and /home invisible
ReadWritePaths=/opt/<app>/.next
ProtectKernelTunables=true
ProtectKernelModules=true
ProtectControlGroups=true
RestrictSUIDSGID=true
RestrictRealtime=true
LockPersonality=true

StandardOutput=append:/var/log/<app>.log
StandardError=append:/var/log/<app>.err

[Install]
WantedBy=multi-user.target
```

`PrivateTmp=true` alone would have blocked the `/tmp/<random8>` drop that every round of this
incident used.

Cutover, in order:
```bash
pm2 delete <app> && pm2 save        # or PM2 resurrects it at boot and double-binds the port
touch /var/log/<app>.log /var/log/<app>.err && chown <user>:<user> /var/log/<app>.{log,err}
systemctl daemon-reload && systemctl enable --now <app>
```

`pm2 save` is not optional — skipping it leaves the old root entry in `dump.pm2`, and after a reboot
`pm2-root.service` starts a second copy as root that fights systemd for the port.

---

## 3. Find where the env actually comes from before you switch users

An app that starts and immediately 500s on a missing `DATABASE_URL` reads like the user switch broke
it. Usually the env was living somewhere root-only or PM2-only.

```bash
ls -la /opt/<app>/ | grep -iE '^-.*env'        # `find -name '.env*'` can miss these; list directly
python3 - <<'PY'
import json; d=json.load(open('/root/.pm2/dump.pm2'))
for p in d:
    if p['name']=='<app>':
        e=p.get('env',{})
        for k in ('DATABASE_URL','SESSION_SECRET','ADMIN_PASSWORD','NODE_ENV'):
            print(f"  {k}: {'SET' if k in e else 'missing'}")
PY
```

Three sources, three different fixes:
- **`.env.production` in the app dir** (Next.js auto-loads it when `NODE_ENV=production`) — just
  `chown <user>` it and `chmod 640`. This was the case here; `dump.pm2` held only `NODE_ENV`.
- **PM2 ecosystem file / `dump.pm2` env block** — copy those keys into the systemd unit as
  `Environment=` lines or an `EnvironmentFile=`.
- **root's shell profile** — the app silently loses them under any other user; move to an env file.

Secrets get `chmod 640` owned by the app user, never `644`. Note the S3/DB credentials in these
files are also worth rotating after an RCE — the attacker had root and could read all of them.

---

## 4. Verify it is actually unprivileged

`systemctl is-active` is not evidence. Assert the UID and the app in the same breath:

```bash
systemctl is-active <svc>; systemctl is-enabled <svc>
ps -o pid,user,cmd -u <user> --no-headers | head          # must show the app, not root
tail -6 /var/log/<app>.log                                # framework banner + "Ready"
curl -s -o /dev/null -w 'local=%{http_code}\n' http://127.0.0.1:<port>/
# then from OUTSIDE, through nginx, including an auth-gated route
for h in <domain-a> <domain-b>; do
  curl -sk -o /dev/null -w "$h / =%{http_code} " "https://$h/"
  curl -sk -o /dev/null -w "/gated=%{http_code}\n" "https://$h/admin"; done
```

The gated route should return its pre-change status (e.g. `307` to login) — that proves middleware
and session handling still work under the new user, which a bare `200` on `/` does not.

### 4a. Verify the sandbox by attempting the attacker's own moves

`ProtectHome=true` in the unit file is a claim. Run the four things every prior round of this
incident actually did, as the app user, and show them failing:

```bash
su -s /bin/bash <user> -c 'test -r /root/.ssh/authorized_keys && echo BAD || echo "/root: blocked"'
su -s /bin/bash <user> -c 'test -w /etc/cron.d          && echo BAD || echo "cron.d: blocked"'
su -s /bin/bash <user> -c 'test -w /etc/ld.so.preload   && echo BAD || echo "preload: blocked"'
su -s /bin/bash <user> -c 'test -w <colliding-container-volume> && echo BAD || echo "db data: blocked"'
```

Note these `su` probes test the *user's* DAC permissions, not the systemd sandbox — the unit's
`ProtectSystem`/`PrivateTmp` restrictions apply only to the service's own processes and are strictly
tighter. So a clean `su` result is a lower bound: good enough to report, and it maps 1:1 onto the
IOC list from earlier rounds, which is what makes it persuasive to the operator.

### 4b. Endpoint verification: get the hostname from nginx, not from the URL bar

Two dead ends cost a round-trip each here:
- A vhost served a **typo'd** domain (`vni-elearining`, three i's) while the obvious spelling had no
  DNS record at all. `curl` returned `000` — no connection — which reads like "I just broke the API"
  but is unrelated. `getent hosts <domain>` distinguishes *unresolvable* from *down* in one call.
- Probing `/` or `/api/health` on a NestJS app returns `404` because the global prefix is `/api` and
  no health route exists. `404` from nginx still proves the proxy reached the app (a dead upstream
  gives `502`), but pick a route you know exists instead: grep the app's own startup log for the
  route table (`grep -oE 'Mapped \{[^,]+, GET\}' /var/log/<app>.log | head`) and curl one of those.

Always enumerate the real names first: `grep -rhn 'server_name\|proxy_pass' /etc/nginx/sites-enabled/`.

---

## 5. Sequencing across several apps

De-root **one app at a time**, verifying between each, exactly like credential rotation. Three PM2
apps sharing one node install will each surface their own env/permission quirk; a single batched
`chown -R` across all of them turns one recoverable mistake into three simultaneous outages.

Leave the remaining apps running as root and say so explicitly in the report rather than implying the
host is done.

---

## 6. Close the boot-time back door: `systemctl disable pm2-root`

Migrating every app to systemd is not finished until PM2's own boot unit is gone. `pm2-root.service`
runs `pm2 resurrect` **as root**; anyone who later types `pm2 start … && pm2 save` silently
reintroduces a root-owned copy of an app you de-rooted, and it only shows up after the next reboot.

```bash
systemctl is-enabled pm2-root; systemctl is-active pm2-root
pm2 jlist | python3 -c 'import json,sys; print([p["name"] for p in json.load(sys.stdin)] or "EMPTY")'
ls -la /root/.pm2/dump.pm2
```

Only disable once the process list is empty (a populated `dump.pm2` means something still depends on
it). Back the dump up anyway, then:

```bash
cp /root/.pm2/dump.pm2 /root/pm2_dump.bak-$(date +%Y%m%d)
systemctl disable --now pm2-root
systemctl is-enabled pm2-root; systemctl is-active pm2-root     # disabled / inactive
pgrep -af 'PM2.*God'                                            # daemon gone
```

Gotcha when asserting "no app runs as root": `ps -eo user,cmd | grep -E 'next-server|main\.js' |
grep '^root'` matches **your own ssh payload and the grep process**, so the check appears to fail.
Same class of self-measurement error as the watchdog reporting `ps` at 100% CPU. Assert positively
instead — `ps -o user -u <appuser>` plus `systemctl show -p MainPID` per unit.

---

## 7. Upgrading the runtime under a de-rooted service

Once `/usr/local/node-v22` exists (§2a) the remaining apps can be moved off an EOL interpreter
cheaply. Node 18 going out of support for AWS SDK v3 is the usual trigger — it prints
`NodeVersionSupportWarning` into the service's stderr on every start.

**Test native modules under the new interpreter before editing `ExecStart`.** `sharp`, `@prisma/client`,
and `@next/swc` ship prebuilt `.node` binaries selected at install time, so they usually load across
a major Node bump with no rebuild — but confirm rather than assume, as the app user, in the app dir:

```bash
find /opt/<app>/node_modules -name '*.node' | head            # what is at risk
su -s /bin/bash <user> -c 'cd /opt/<app> && /usr/local/bin/node22 -e "
try { require(\"sharp\"); console.log(\"sharp OK\"); } catch(e){ console.log(\"sharp FAIL\", e.message.slice(0,120)); }
try { const {PrismaClient}=require(\"@prisma/client\"); new PrismaClient(); console.log(\"prisma OK\"); } catch(e){ console.log(\"prisma FAIL\", e.message.slice(0,120)); }
console.log(process.version);"'
```

Then swap one line and restart:

```bash
cp /etc/systemd/system/<svc>.service /root/<svc>.service.bak-node18
sed -i 's|ExecStart=/usr/bin/node |ExecStart=/usr/local/bin/node22 |' /etc/systemd/system/<svc>.service
systemctl daemon-reload && systemctl restart <svc>
P=$(systemctl show -p MainPID --value <svc>); readlink /proc/$P/exe    # proves which binary is live
```

**Exercise each native module over HTTP** — loading in a REPL is not the same as serving:
`/_next/image?url=…` for `sharp`, any DB-backed page for Prisma, plus the app's own API route.

**To prove a warning is gone, truncate and restart.** Grepping the existing log counts historical
lines from previous boots and reads as "the fix didn't work":

```bash
: > /var/log/<app>.err && systemctl restart <svc> && sleep 8
grep -c NodeVersionSupportWarning /var/log/<app>.err     # 0
```

Startup time is a free regression check — this app went 751ms → 521ms on the newer runtime.
