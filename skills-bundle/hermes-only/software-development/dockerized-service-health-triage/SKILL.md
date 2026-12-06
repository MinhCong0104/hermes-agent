---
name: dockerized-service-health-triage
description: Triage a vague "service X hình như bị lỗi / seems broken" report about a Dockerized web service behind nginx — separate real faults from log noise and internet scanner traffic, find the actual misconfiguration, and report findings as a ranked numbered menu. Covers container-Up-but-wrong, entrypoint startup noise, missing mounted files, upstream config pointing at the wrong host, and how to prove the public path still works.
---

# Triaging a "service seems broken" report (Docker + nginx)

Use when the ask is diagnostic rather than prescriptive: *"check lại server X có service Y, hình như
bị lỗi"*, *"API này chạy qua docker container Z, nghi bị lỗi"*. The user usually has a **hunch, not a
symptom** — no error message, no failing request, just a suspicion. The deliverable is a verdict
("what is actually broken, what only looks broken") plus a numbered menu of fixes. Do NOT start
fixing; this class of task ends in a report.

## Step 0 — Establish whether the thing is actually down, from outside

Before SSH, from your own machine. This reframes the whole investigation and takes one call:
```bash
dig +short <domain>
curl -s -o /dev/null -w "%{http_code} %{url_effective}\n" -L --max-time 20 https://<domain>/
```
`200` here means the user's hunch is about a *component*, not an outage — say that early and loudly,
because it changes what they need to decide. Resolve which server the domain lives on from the IP +
memory/`session_search` rather than asking.

### Step 0a — "server nào đang chạy <domain>" when nothing answers
Resolve DNS through `@1.1.1.1`, because the local stub resolver can time out. Note whether
Cloudflare is proxying the record (proxied answers return CF IPs). Get the ASN/owner from
`ipinfo.io/<ip>`, then probe ping plus 22/80/443/8069 with `timeout 5 bash -c "</dev/tcp/ip/port"`.
- If everything is silent, repeat the probe **from a server in the same /24** that you can SSH to. If
  it is silent there too, the box is down or firewalled everywhere, not blocked for you. On that host,
  grep nginx for the domain to rule out that it is that server.
- Search memory, `~/.ssh/config`, and `session_search` for the IP. If nothing turns up, say "chưa có
  quyền vào" and ask for the provider console or SSH details in the same reply.

When the user says "check lại service", rerun the same probes. Once they answer, fingerprint the stack
without credentials:
- `curl -I` gives the `Server:` header (nginx version).
- `POST /web/webclient/version_info` returns the Odoo version and edition.
- `POST /web/database/list` returns the DB names.
- Also check `/web/health` and one static asset.
- Probe the realtime endpoint for the version: `/longpolling/poll` on ≤16, `/websocket` on ≥17.
  A `502` there with a `200` login page means the gevent/longpolling worker (8072) is not answering:
  either `workers=0` or it did not come back after a reboot. Users can still work, but chat and
  notifications won't update live.
- `ssh-keyscan` on 22 reveals the OS version.

Report in a table and ask for SSH to fix the 502 and read why the box went down.

### Step 0b — Odoo hangs on every URL (spinner, `000` after 20s)
If every path times out, including when you hit the container port from the host, check `top` before
you read any config. Count the odoo processes at ~100% CPU and compare with `workers`. If they are
equal, every HTTP worker is stuck in a Python loop, usually caused by bad data such as a `parent_id`
cycle. Two quick checks confirm it: PG sessions sit in `idle in transaction`/`ClientRead`, and the
first `499` in the nginx log is the request that started it. Get the stack with `py-spy dump`
(SIGQUIT dumped nothing at `log_level=warn`). Full recipe, cycle SQL, and fix order are in
`references/odoo-hang-worker-saturation.md`.

### Step 0c — A pushed "CPU 95%" watchdog alert
The alert is a snapshot. Check instant CPU now (`top -bn2`), remember that `ps %CPU` is a lifetime
average, slice the Odoo log by the alert minute (server is UTC, alert is local), and look for every
worker reloading the registry at once. Then list background causes (`--dev`/`-u` on prod, 1-minute
crons, idle-in-transaction crons, webhook error floods, an unrotated multi-GB log). How to rotate a
bind-mounted Odoo log with no restart: `references/cpu-spike-alert-and-log-hygiene.md`.

### Step 0d — Local agent CLI says `ECONNREFUSED`
If Claude Code or another local CLI reports "Connection refused", first read its base URL from `~/.claude/settings.json`. Here it points to a local proxy container (`tdai-proxy` :8096), so the error usually means that container has stopped. It is rarely a firewall. A mass `docker stop` leaves `unless-stopped` containers down, and a oneshot systemd unit still shows them as active. The recipe for this case, for auditing what the TencentDB memory stack stored, for its meta API (team/agent/task), and for binding each repo to a team through per-repo headers so sessions stop being "bypassed", is in `references/local-llm-proxy-econnrefused.md`.

## Step 1 — Container state, and why `Up` is not an answer

```bash
docker ps -a --format "{{.Names}}\t{{.Status}}\t{{.Image}}\t{{.Ports}}" | grep -iE "<keywords>"
docker inspect <c> --format "Restarts={{.RestartCount}} Started={{.State.StartedAt}} Pid={{.State.Pid}}"
docker inspect <c> --format "{{range .Mounts}}{{.Source}} -> {{.Destination}} ({{.Type}}){{println}}{{end}}"
docker inspect <c> --format "Entrypoint={{.Config.Entrypoint}} Cmd={{.Config.Cmd}}"
```
`Up 2 months` + `Restarts=0` is strong evidence the process never crashed — pair it with the mount
list, because most real faults in this class are **a mounted path being wrong or empty**, not the
image.

**`docker exec <c> ps aux` fails on slim images** (`exec: "ps": executable file not found in $PATH`).
That is not a broken container. Read the process tree from the **host** instead, using the container
PID from `docker inspect`:
```bash
ps -ef | grep -E "gunicorn|<pid>" | grep -v grep
```
This also gives you the real runtime flags (worker count, bind address, log paths) which frequently
contradict what you assume from the compose file.

## Step 2 — Separate startup noise from faults

`docker logs` on a long-lived container often shows only **entrypoint-time** messages, repeated and
scary-looking:
```
sed: can't read /etc/api/conf/api.conf: No such file or directory
```
Check whether the file exists *now* on the mount source. If it does (and the app is serving), the
entrypoint simply ran before the bind mount settled, or the file was created afterwards — cosmetic
log noise, lowest priority. Say so explicitly rather than leading the report with it; leading with
the loudest line misranks the findings.

## Step 3 — The access log, filtered to real callers

A container with a published port (`0.0.0.0:8080->8080`) is scanned continuously by internet bots.
Raw log counts are therefore meaningless:
```bash
tail -3000 <logdir>/access.log | grep -oE 'HTTP/1\.[01]" [0-9]{3}' | awk '{print $2}' | sort | uniq -c | sort -rn
```
`2962 × 404` looks catastrophic and is entirely `GET /`, `GET /api/.env`, `GET /api/v1/config`,
`CONNECT www.google.com:443` from random IPs. **Re-run the histogram restricted to the Docker bridge
gateway** (`172.x.0.1` — where nginx/the sibling container calls from); that is the app's real
traffic:
```bash
tail -3000 <logdir>/access.log | grep "^172\." | grep -oE 'HTTP/1\.[01]" [0-9]{3}' | awk '{print $2}' | sort | uniq -c | sort -rn
tail -3000 <logdir>/access.log | grep -E '" (4|5)[0-9]{2}$' | grep "^172\." | sed -E 's/^[^ ]+ - "//' | sort | uniq -c | sort -rn | head -15
```
The internal-only slice is what diagnoses the service: a handful of `400`s on real business
endpoints (`POST /api/models/search/<model>`) is the actual bug; the 404 flood is a **hardening
recommendation**, not a fault. Keep those two conclusions apart in the report.

`error.log` needs the same treatment — `grep -vE "Invalid HTTP request"` before counting, then pull
real tracebacks:
```bash
grep -nE "Traceback|Exception|CRITICAL" <logdir>/error.log | grep -v "Invalid HTTP request" | tail -20
```

## Step 4 — Read the app's own config and test what it points at

This is where the real fault usually is. Dump the config with secrets masked in the same command —
never paste a raw config containing keys into chat:
```bash
sed -E "s/(password|passwd|secret|key|token)[[:space:]]*=[[:space:]]*.*/\1 = ***/I" <conf>
```
Then **actually call the upstream it names, from inside the container** (DNS and egress differ from
the host):
```bash
docker exec <c> python3 -c "
import urllib.request
try:
    r = urllib.request.urlopen('<upstream_url>/<cheap_path>', timeout=15)
    print('HTTP', r.status)
except Exception as e:
    print('FAIL:', type(e).__name__, e)
"
```
Two findings recur and both are invisible from `docker ps`:
- **Prod config pointing at a dev/staging domain.** Here `odoo_host = https://recruitment-dev.…`
  while the real Odoo ran in a sibling container on the same bridge. Prefer the container name or
  `127.0.0.1:<published port>` over a public domain — an internal call that exits to the internet
  and comes back is both fragile and slow. **But do not promote this to \"the cause\" without proof
  (see below) — in the observed case it was NOT what produced the `400`s.**

### Probe the upstream with the protocol the app actually speaks — `urllib` on a web path lies
The `urllib.request.urlopen('<upstream>/web/login')` probe above returned **`403 Forbidden`**, which
looked like a smoking gun: \"prod API can't reach its upstream, that's why business endpoints 400\".
That conclusion was **wrong**, and it was reported to the user before being checked. The 403 was
Cloudflare bot-blocking the bare `urllib` User-Agent on an HTML page — a channel the app never uses.
Probing the real channel showed the upstream was perfectly healthy through every address:
```python
import xmlrpc.client
for host in ['https://public-domain.example', 'http://sibling-container:8069', 'http://172.21.0.3:8069']:
    try:
        c = xmlrpc.client.ServerProxy(host + '/xmlrpc/2/common', allow_none=True)
        print(host, '=>', c.version().get('server_version'))     # all three: 18.0-20260217
    except Exception as e:
        print(host, '=> FAIL:', type(e).__name__, str(e)[:90])
```
Rules that follow:
- **Probe the exact protocol + path the app uses** (XML-RPC endpoint, `/api/health`, the DB port) —
  never a browser-facing HTML route as a proxy for reachability.
- **A `403`/`503` from a Cloudflare-fronted domain is a WAF verdict on your client, not an outage.**
  Compare against a non-fronted address (container name, bridge IP) before concluding anything.
- One contradicting data point kills the theory: the access log already showed
  `POST /api/login → 200`, i.e. the app *had* reached the upstream successfully. When a log line and
  your probe disagree, the probe is wrong. Reconcile before reporting.
- Say the correction out loud when it lands. This user explicitly values \"tự sửa và nói rõ khi chẩn
  đoán sai\" — state that the earlier diagnosis was wrong, what the real evidence shows, and what the
  change is actually worth now (here: removes a Cloudflare round-trip, does **not** fix the `400`s).
- **A mounted directory that is empty.** `FileNotFoundError: '/etc/api/docs/openapi.json'` traced to
  a host mount source `<...>/docs/` containing nothing, which also explains `/docs` 404 and every
  `/api/openapi.json` 500. Always `ls -la` each mount **source**, not just the destination.

## Step 4b — Attributing `4xx` on business endpoints to a real client

The app's own access log shows every proxied call coming from the bridge gateway (`172.x.0.1`), so
it can never tell you *who* called. **The nginx vhost log can** — it carries the real client IP and
User-Agent:
```bash
grep -E '"POST /api/[^"]*" 400' /var/log/nginx/<vhost>.access.log | tail -15
# 42.114.15.23 - - [...] "POST /api/models/search/recruitment-worker HTTP/1.1" 400 48 "-" "Dart/3.12 (dart:io)"
```
`Dart/3.12 (dart:io)` = a Flutter mobile app; `okhttp` = Android; `axios`/`node-fetch` = a server
integration. That single field usually ends the investigation.

**Identify the error without reproducing it, using the response byte count.** nginx logs the body
size (`400 48`). If every failure is the same size, it's one error message — reconstruct which:
```bash
docker exec <c> python3 -c "
import json
for m in ['Access Denied','Session expired','Odoo Server Error']:
    b = json.dumps({'message': m, 'data': None, 'code': 0}, separators=(',',':'))
    print(len(b), repr(b))"
# 48 '{\"message\":\"Access Denied\",\"data\":null,\"code\":0}'   <- exact match
```
Cheap, non-invasive, and it beats guessing. Confirm by finding where the app raises that class
(`grep -rn 'APIException(' …`) and replaying the failing call against the upstream.

**Check whether the identity travels in the token, not the config.** Here `execute()` did
`host = kwargs.pop('host')` / `uid` / `password` — all lifted from the **JWT**, so a stale token keeps
sending an expired `uid`+`password` and Odoo answers `Access Denied` → surfaced as `400`. The same
client `POST /api/login → 200` minutes later proves the server side is fine. Verdict: **client-side
expired session, not an infrastructure fault.** Do not let a `4xx` count drive an infra change until
you've read the identity path.

## Step 4c — Odoo 18 websocket 400s behind an Odoo-16-era vhost

A large block of `400`s on `GET /websocket?version=18.0-7` means the vhost predates Odoo 17: it only
has `location /longpolling` (the old name). Odoo ≥17 uses `/websocket` on the gevent port.
```bash
grep -rn "connection_upgrade\|map .*http_upgrade" /etc/nginx/nginx.conf /etc/nginx/conf.d/ /etc/nginx/sites-enabled/
```
`map $http_upgrade $connection_upgrade` is **`http`-scope** — if any sibling vhost already declares
it, reuse it; re-declaring is a duplicate-map error. Add beside the existing `/longpolling` block:
```nginx
location /websocket {
    proxy_pass http://<gevent-upstream>;          # the 8072 upstream
    proxy_set_header Upgrade $http_upgrade;
    proxy_set_header Connection $connection_upgrade;
    proxy_set_header X-Forwarded-Host $http_host;
}
```
`cp -a` the conf first, `nginx -t`, then `systemctl reload nginx` (reload, not restart — no dropped
connections). **Verify with a real handshake from outside**, not a plain GET:
```bash
curl -s -i --max-time 15 "https://<domain>/websocket?version=18.0-7" \
  -H "Connection: Upgrade" -H "Upgrade: websocket" -H "Sec-WebSocket-Version: 13" \
  -H "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==" -H "Origin: https://<domain>" | head -8
# HTTP/1.1 101 SWITCHING PROTOCOLS   <- was 400
```

## Step 5 — How public traffic actually reaches the container

Find the vhost and read its `location` order — it tells you which paths hit which container, and
often reveals that the published port doesn't need to be public at all:
```bash
grep -rl "<domain>" /etc/nginx/
grep -E "location|proxy_pass" /etc/nginx/sites-enabled/<conf>
```
A shape like `location /api → odoo-recruitment-api` + `location / → odoo-recruitment` means the API
is already reachable through TLS on the domain, so `0.0.0.0:8080` being published is pure attack
surface. Confirm the public path works before recommending the port be closed:
```bash
curl -s -o /dev/null -w "%{http_code}\n" --max-time 15 -X POST https://<domain>/api/login \
     -H "Content-Type: application/json" -d '{"username":"x","password":"y"}'
```
`422` (validation) or `401` (bad creds) both **prove the service is alive and routed** — far better
evidence than `200` on a static page. A `404` from the app for a path you invented proves nothing;
use an endpoint you saw succeed in the access log.

Map the bridge to names so `172.x.0.1` in the logs stops being a mystery:
```bash
docker network inspect $(docker inspect <c> --format '{{range $k,$v := .NetworkSettings.Networks}}{{$k}}{{end}}') \
  --format '{{range .Containers}}{{.Name}} {{.IPv4Address}}{{println}}{{end}}'
```

## When the user says \"làm N bước lần lượt\" — executing the menu

The menu often comes back as a single instruction to do all of it (*\"làm 4 bước lần lượt\"*). That is
**not** permission to batch: run one item, verify it, report, then start the next. Track them with
`todo` so the sequence survives a compaction. Full worked sequence with the preflight checks that
made each step safe: `references/executing-the-fix-menu.md`.

The three preflights that paid for themselves, each one turn:
- **Before editing a config an entrypoint touches** — read the entrypoint. Here it ran `sed` against
  `api.conf`, raising the fear it would overwrite hand edits; reading it showed `sed` only *extracts*
  gunicorn flags. Edit was safe, and knowing that beat guessing.
- **Before changing a value used to build URLs or tokens** — grep where it's read. `odoo_host` was
  embedded into issued JWTs (`{'host': host, 'db':…, 'uid':…}`, 10000-min expiry), so live tokens
  keep the old value and keep working; changing it breaks no session. Also confirmed it was never
  used to generate client-facing links. And the `DisallowedHost` exception class existed but was
  **never raised anywhere** — a grep for the raise site, not just the import, settles whether an
  allowlist will bite.
- **Before `docker compose` anything** — diff the compose file against the running reality:
  ```bash
  docker inspect <c> --format '{{index .Config.Labels \"com.docker.compose.project.config_files\"}}'
  ```
  The referenced `compose.develop.yaml` had **no `api` service at all** and mapped `8069` where the
  container ran `18069` — it had drifted since the container was created. A `docker compose up`
  would have **deleted the API container**. When compose has drifted, do not use compose; change the
  behaviour at a layer that doesn't recreate containers (see the iptables approach below), and tell
  the user the file is a live landmine.

**Verify from outside the box, with the check that can actually fail.** After adding the port block,
`nc -zv <public-ip> 8080` from the local machine (timeout = blocked) plus `curl` on the four public
paths (`200/200/200/401`) is proof. Running the check on the server itself would have passed
regardless and proven nothing — this user explicitly wants \"verify bằng lệnh thực (nc từ ngoài)\".

**Closing a published Docker port: use the `DOCKER-USER` chain, not `iptables -I INPUT`.** Docker's
own `DOCKER` chain is consulted before `INPUT`, so an `INPUT` rule never sees published-port traffic.
`DOCKER-USER` is evaluated first and is the supported hook:
```bash
iptables-save > /root/iptables.bak.$(date +%F_%H%M)          # always, before any rule
iptables -I DOCKER-USER 1 -i <ext-iface> -p tcp --dport 8080 -j DROP
```
Loopback-bound nginx upstreams (`server 127.0.0.1:8080`) are unaffected — confirm the upstream really
is `127.0.0.1` and not the public IP before adding the rule. This is runtime-only state: say plainly
that it **dies on reboot** and offer persistence as its own approval step rather than folding a
systemd unit into the same action.

**An approval timeout is a stop, not a retry prompt.** When the persistence step timed out without
consent, the correct move was to stop, report exactly what was and wasn't in place (\"rule active,
verified from outside; not durable across reboot\"), and re-offer as a numbered menu — not to
rephrase the command or reach the same outcome another way. When the user later approves, run the
*same* command — don't improvise a variant.

**Making a runtime rule durable.** A oneshot unit ordered after Docker, with an idempotent guard so
re-runs can't stack duplicate rules:
```ini
[Unit]
After=docker.service
Requires=docker.service
[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/bin/sh -c 'iptables -C DOCKER-USER -i <iface> -p tcp --dport <port> -j DROP 2>/dev/null \
  || iptables -I DOCKER-USER 1 -i <iface> -p tcp --dport <port> -j DROP'
[Install]
WantedBy=multi-user.target
```
Prefer this one inline rule over installing `iptables-persistent` when it's the only rule — fewer
moving parts, and it self-heals after Docker recreates the chain. **Test it by simulating the
reboot**, not by trusting `is-enabled`: delete the rule, `systemctl restart` the unit, confirm it
returns, restart again and confirm the rule count is still exactly 1.

**Repairing a drifted compose file.** Reconstruct it from the running containers rather than from
memory or git — `docker inspect` is ground truth:
```bash
docker inspect <c> --format "image={{.Config.Image}}
restart={{.HostConfig.RestartPolicy.Name}}
cmd={{.Config.Cmd}}
ports={{range $p,$b := .HostConfig.PortBindings}}{{$p}}->{{range $b}}{{.HostIp}}:{{.HostPort}}{{end}} {{end}}
mounts={{range .Mounts}}{{if eq .Type \"bind\"}}[bind]{{else}}[vol]{{end}}{{.Source}}:{{.Destination}} {{end}}"
```
Then prove the rewritten file *adopts* the live containers instead of planning to replace them:
```bash
docker compose -f <file> config          # validates + resolves .env
docker compose -f <file> ps              # must LIST the running containers
docker compose -f <file> up -d --dry-run # shows Running / Recreate per service, executes nothing
```
`--dry-run` is the safe way to confirm the drift is gone. If a service still says `Recreate`, know
exactly why (here: an intentional `0.0.0.0:8080` → `127.0.0.1:8080` binding change) and check the
image won't silently change under you before offering it:
```bash
A=$(docker inspect <c> --format '{{.Image}}'); B=$(docker inspect <image>:<tag> --format '{{.Id}}')
[ "$A" = "$B" ] && echo "KHOP - recreate safe" || echo "LECH - recreate would swap the image!"
```
A `:latest` tag that no longer matches the running container means recreate = an unplanned upgrade.
Fixing the file is the deliverable; recreating the container is a separate offer with its own
downtime disclosure.

## Reporting shape (this user)

Lead with the verdict — **"web vẫn chạy bình thường"** with the proof codes — then the faults ranked
by real impact, each with the literal error line and the evidence that ties it to the symptom. Put
the noise in its own "không phải lỗi" section so they don't spend attention on it. Close with a
numbered menu of mutually exclusive next actions, destructive/downtime-bearing ones flagged as such;
this user replies with a bare digit. Do not start the fixes in the same turn — a diagnostic ask ends
at the menu.

## Pitfalls

- **Don't equate "container Up" with "service healthy", or "logs full of errors" with "service
  broken".** Both mislead in opposite directions in this class of task; only internal-caller status
  codes and a real endpoint call settle it.
- **Don't propose closing a published port until you've proven the nginx path serves the same
  traffic** — otherwise you take the API offline for whatever calls it directly.
- Credentials/secrets in configs: mask in the command, never in a follow-up edit of your own message.
- **Don't attribute business-endpoint `4xx` to the first misconfiguration you find.** In the worked
  case the wrong `odoo_host` was real but innocent; the `400`s were expired client tokens. Identify
  the error body first (Step 4b), then attribute. Reading a little app source to trace the identity
  path is warranted here — this user's \"don't read the codebase\" preference bends when the question
  is *which* caller is failing and why.
- **Editing a config file ≠ changing behaviour that lives in a container's creation args.** After
  repointing `api.conf` the service picked it up on restart, but the port binding only changes on
  recreate. Say which layer each fix lives in, and don't imply a compose edit took effect on a
  running container.
