# Moving a Next.js app (app + Postgres + MinIO + nginx) between servers

Distilled from moving `vni_course` off 101.99.3.122 → 103.214.9.199 (Sept 2026).
Same phase order as the Odoo playbook; the differences are below.

## Inventory first — a "Next.js app" is never just the app

Run this on the source before planning anything; it decides how many pieces move:

```bash
systemctl cat <app>.service                     # or: pm2 list / ecosystem.config.js
ss -tlnp | grep :<port>                         # who really owns the port
readlink -f /proc/<pid>/cwd                     # app root
cat <root>/.env.production                       # DB URL, S3 endpoint, secrets
docker ps --format '{{.Names}}\t{{.Image}}\t{{.Ports}}'   # sidecar PG / MinIO
ls /etc/nginx/sites-enabled/                     # public entry points (often 2+ per app)
du -sh <root> <data dirs>
```

Real example — four moving parts, only one of them obvious:

| Part | Where | Size |
|---|---|---|
| Next.js app | `/opt/vni_course`, systemd unit, `127.0.0.1:3001` | 1 GB (mostly `node_modules` + `.next`) |
| Postgres | container `vni-postgres` :5544, db `vni_course` (shared with another app's db!) | 8 MB |
| MinIO | container `vni-course-minio` :9002, bucket `vni-course` | 13 MB |
| nginx | `vniedu.vn` (prod) **and** `vni-course.doanvh.qzz.io` (staging) → same :3001 | — |

The PG container held **two** app DBs (`vni_course` + `vni_elearning`). Dump only the one you're
moving — do not move the container.

## Keep ports/credentials identical on the target when they're free

Check first: `for p in 3001 5544 9002 9003; do ss -ltn | grep -q ":$p " && echo "$p BUSY" || echo "$p FREE"; done`.
All free → reuse the same ports, user, passwords and bucket name, and `.env.production` copies over
**unmodified**. That removes an entire class of "app up but misconfigured" failures. Only rewrite env
when a port actually collides.

## Sizing the transfer

Never `tar` `node_modules` and `.next` — 1 GB becomes ~250 KB of source:
`tar czf code.tgz --exclude=node_modules --exclude=.next --exclude=.git .`
Then `npm ci && npm run build` on the target (Next 15 + React 19 build needs the real runtime, so
install node BEFORE this step). `.env.production` is excluded from git but IS in that tar — keep it,
it's what makes the build reproduce the source's behaviour.

## Parallel-run (option 3) is the low-risk shape for this stack

The user picked "build on the target under a temporary domain, switch DNS later" over a hard cutover.
It works cleanly here because the app is stateless behind nginx: the target runs the same code against
a **restored copy** of the DB/bucket, and the source keeps serving prod untouched. Caveat to state out
loud: writes made on prod after the dump do NOT appear on the staging copy — re-dump/re-restore right
before the DNS switch.

## Restore specifics

```bash
docker exec -i vni-course-pg pg_restore -U vni -d vni_course --no-owner --clean --if-exists < dump
docker exec -i vni-course-pg psql -U vni -d vni_course -c '\dt'     # Prisma tables: User, Course, ...
curl -sf http://127.0.0.1:9002/minio/health/live && echo MINIO_OK
```
MinIO data is just a directory — `tar czf minio_data.tgz data` on the source, untar into the new
compose dir, keep `MINIO_ROOT_USER`/`MINIO_ROOT_PASSWORD` identical so the app's `S3_ACCESS_KEY`
still authenticates. Prisma-managed schemas restore cleanly with `--clean --if-exists`; no ownership
fix-up was needed because the role name (`vni`) was recreated identically via `POSTGRES_USER`.

## The unit file is part of the migration

The source ran a hardened systemd unit (not PM2, despite `deploy.sh` and `ecosystem.config.js` still
saying PM2 — stale scaffolding is common, trust `systemctl cat` over the repo's scripts):

```ini
User=vniapp
ExecStart=/usr/local/bin/node22 /opt/vni_course/node_modules/next/dist/bin/next start -p 3001 -H 127.0.0.1
ProtectSystem=strict
ReadWritePaths=/opt/vni_course/.next
NoNewPrivileges=true
```
Copy the unit verbatim. `ProtectSystem=strict` + `ReadWritePaths` means a build run as root will leave
files the service can't write — always `chown -R vniapp:vniapp /opt/vni_course` after building.

## nginx on the target

Carry over BOTH the `x-middleware-subrequest`-blanking headers (CVE-2025-29927) and the `/uploads/`
→ MinIO rewrite block:
```nginx
location /uploads/ {
    rewrite ^/uploads/(.*)$ /vni-course/$1 break;
    proxy_pass http://127.0.0.1:9002;
}
```
Forgetting `/uploads/` gives a site that renders but shows no images — and it lives in the *prod*
vhost only, so copying the staging conf alone silently drops it.

## DNS step: the user's "done" may not match the name you proposed

Asked to add `vni-course-new.doanvh.qzz.io`, the user repointed the **existing** staging name
`vni-course.doanvh.qzz.io` instead and replied "1 đã xong". Six `dig` retries on the proposed name
returned empty and looked like slow propagation. Probe the plausible names in ONE call before waiting
on propagation:
```bash
for n in <proposed> <existing-staging> <app> <app>-<ip-suffix>; do
  echo -n "$n.<zone> -> "; dig +short A $n.<zone> @1.1.1.1 | tr '\n' ' '; echo; done
```
Then adopt the name that actually resolves (`mv` the conf, `sed` the `server_name`, re-link, reload)
rather than asking again. Say out loud what that costs: the staging name previously fronted the OLD
host through Cloudflare (`dig` showed 104.21.x/172.67.x), so repointing it to the new origin removes
the old box's test URL — harmless here because prod (`vniedu.vn`) still pointed at the old IP at that
moment.

When the user later says "đã đổi dns <proddomain>", traffic is ALREADY hitting the target with no
vhost for that name: write the prod vhost + reload **before** anything else, verify `http=200`, then
`certbot --nginx -d <domain>` (drop `www.` — `dig +short A www.<domain>` was empty here, and one
missing record fails the whole cert request).

## Final cutover + decommission (what \"done\" looked like)

Order that worked, one step per reply:
1. User says prod DNS moved → write the prod vhost + reload + confirm `http=200` **before** certbot.
2. `certbot --nginx -d <apex> --non-interactive --agree-tos -m <email> --redirect` (apex only).
3. Parity probe (counts + bucket md5). Identical ⇒ skip the re-dump entirely.
4. Full probe set against the prod domain, `remote_ip` proving the new box answers.
5. Only then stop the old stack — and only after the user picks that numbered option.

Decommission = `systemctl stop <unit>` + `systemctl disable <unit>`, **keep** source code, DB container
and MinIO container running on the old host. That is the rollback path (`systemctl start` + revert DNS),
and it's worth restating in the final report.

**The stop is where the hidden second process surfaces.** Here the unit went `inactive / disabled` and
port 3001 was still LISTENING — a root-owned PM2 God Daemon (revived by the repo's `deploy.sh`) had
been the real production server all along, not the systemd unit that was migrated. Always re-check
`ss -ltnp | grep ':<port> '` after disabling, and identify any survivor via `/proc/<pid>/{cwd,cgroup}`
+ its parent before killing it. Full procedure: `pm2-nextjs-deploy` skill, "Decommissioning" section.
Also verify the co-tenant services you must NOT touch (`vni-api` :4000, `vni-web` :3000 on the same
host) are still `active` in the same check.

## Verify parity instead of re-dumping blindly

The parallel-run plan says "re-dump right before the DNS switch". Check first whether anything
actually changed — two cheap probes decided it in one call and skipped a second migration pass:
```bash
Q='select count(*) from "Course" union all select count(*) from "User" union all select count(*) from "Lead"'
ssh src "docker exec -i <src-pg> psql -U vni -d <db> -t -A -c '$Q'" | tr '\n' ' '
ssh dst "docker exec -i <dst-pg> psql -U vni -d <db> -t -A -c '$Q'" | tr '\n' ' '
ssh src "ls <minio>/data/<bucket> | sort | md5sum"; ssh dst "ls <minio>/data/<bucket> | sort | md5sum"
```
Identical counts + identical md5 of the bucket listing ⇒ no writes since the dump, switch straight
over. **Quoting pitfall:** don't build a one-row summary with `||'/'||` inside a `ssh "... -c '...'"`
chain — the inner single quotes get eaten and Postgres sees `"/"` as an identifier
(`ERROR: column "/" does not exist`). `union all` + `-t -A` sidesteps quoting entirely.

## Post-cutover probe set for this stack

```bash
curl -s -o /dev/null -w "https=%{http_code} ip=%{remote_ip}\n" https://<domain>/   # remote_ip proves WHICH box answered
for p in / /khoa-hoc /gioi-thieu /lien-he /login /api/courses; do curl -s -o /dev/null -w "$p %{http_code}\n" https://<domain>$p; done
curl -s -o /dev/null -w "%{http_code} %{content_type}\n" https://<domain>/uploads/<known-file>.jpg   # MinIO path
curl -s -o /dev/null -w "%{http_code} %{redirect_url}\n" http://<domain>/                            # 301 → https
```
`remote_ip` in the `-w` format is the cheapest proof the new server is serving, and a browser snapshot
of the list page (right row count, images loading) is the only check that covers DB + MinIO + SSR
together. Note `curl http://...` inside a shell command trips the security scan (plain-HTTP) and
needs approval — keep it as its own call so an approval timeout can't kill a verification batch.
