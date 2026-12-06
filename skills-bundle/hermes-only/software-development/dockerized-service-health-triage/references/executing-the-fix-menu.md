# Executing the fix menu — worked sequence

Reference for `dockerized-service-health-triage`. Real case: FastAPI/gunicorn API container behind
nginx (`recruitment-odoo-18-api`, published `0.0.0.0:8080`), sibling Odoo container on the same
bridge. User replied to the diagnostic menu with *"làm 4 bước lần lượt"*, then to the follow-up menu
with *"1,2,3"* — both mean *sequential*, never batched.

Shape that worked: `todo` list up front → one step per turn → preflight, act, verify from outside,
report → next step. Never batch, even when told to do all four.

---

## Step 1 — Repoint a config value (`odoo_host` → sibling container)

**Preflight A — does the entrypoint rewrite this file?**
```bash
docker exec <c> cat /entrypoint.sh
```
It ran `sed` on `api.conf`, but only to *extract* `gunicorn_*` keys into CLI flags
(`extract_config_file_to_gunicorn_options`). It never writes the file back → hand edit is safe.
Without reading it, the `sed: can't read /etc/api/conf/api.conf` log line makes you fear an
overwrite loop.

**Preflight B — where is the value consumed?**
```bash
docker exec <c> sh -c "grep -rn 'odoo_host' /etc/api --include=*.py"
```
Found: auth (`xmlrpc` call), token payload, and `call_odoo_controller_public`. All server-to-server;
none generate client-facing URLs. Then read the token builder:
```python
user_data = {"host": host, "db": db, "uid": uid, "password": password}
token = create_access_token(user_data)      # access_token_expire_minutes = 10000
```
→ issued JWTs carry the OLD host and keep working for ~7 days. Changing the config breaks no live
session. Say this in the report; it's the difference between a safe change and a logout event.

**Preflight C — is there a host allowlist?**
```bash
docker exec <c> sh -c "grep -rn 'DisallowedHost\|allowed_host\|odoo_host_pattern' /etc/api --include=*.py"
```
`DisallowedHost` was defined and imported but **never raised**. Grep for the raise site, not the
symbol — an unused exception class reads like an allowlist and isn't one. Default in code was
already `http://odoo:8069`, i.e. internal addressing is the intended shape.

**Edit + restart:**
```bash
cd /opt/recruitment/api/conf && cp -a api.conf api.conf.bak.$(date +%F_%H%M) \
  && sed -i "s|^odoo_host = .*|odoo_host = http://recruitment-odoo-18:8069|" api.conf
docker restart <c>; sleep 12
```

**Verify the process really re-read it** — a restart alone doesn't prove the new value is live:
```bash
docker exec <c> python3 -c "
import sys; sys.path.insert(0,'/etc/api')
from src.config.variables import get_settings
s = get_settings(); print(s.odoo_host, '|', s.docs_file)"
```
Plus HTTP: `GET /api/login → 405` (method-only route exists), `POST` with bad creds → **401**
(proves it reached the upstream and got a real rejection), public web → `200`.

---

## Step 2 — Restore a missing mounted file (`openapi.json`)

`docs_file` was a **required** settings field resolving to `/etc/api/docs/openapi.json`, and the
mount source `/opt/recruitment/api/docs/` was empty → every `/api/openapi.json` 500, `/api/docs` 404.

**Check the image before assuming the file was lost:**
```bash
docker run --rm --entrypoint sh <image> -c "ls -la /etc/api/docs/ 2>&1; find / -name openapi.json 2>/dev/null | head"
```
Result: absent in the image too → it was never there, not deleted. That rules out "restore from
backup" and points at generating it.

**Generate from the app itself.** FastAPI was constructed with `openapi_url=None` (schema route
disabled) but `app.openapi()` still builds the schema:
```bash
docker exec <c> python3 -c "
import sys, json, os
sys.path.insert(0,'/etc/api'); os.chdir('/etc/api')
from app import app
schema = app.openapi()
os.makedirs('/etc/api/docs', exist_ok=True)
open('/etc/api/docs/openapi.json','w').write(json.dumps(schema, ensure_ascii=False))
print('routes:', len(schema['paths']))"
```
`PydanticJsonSchemaWarning: Default value <lambda> is not JSON serializable` is harmless — it drops a
default from the schema, nothing else. Written through the bind mount, so it survives restarts.

Verify all four: local + public × `openapi.json` + `docs` → `200 200 200 200`, and list the paths to
confirm it's the real API surface, not an empty stub.

---

## Step 3 — Close a published port without breaking nginx

**Preflight — where does nginx point?**
```bash
grep -rh -A4 "upstream <name>" /etc/nginx/
# upstream odoo-recruitment-api { server 127.0.0.1:8080; }
```
Loopback → blocking the external interface cannot affect it. If this had been the public IP, the
block would have taken the API down.

**Preflight — is anyone legitimately calling the public port?**
```bash
grep -vE "^172\.(1[6-9]|2[0-9]|3[01])\.|^127\.|^10\." access.log | grep -oE "^[0-9.]+" | sort | uniq -c | sort -rn | head
# then per-IP:
grep "^<ip>:" access.log | sed -E 's/^[^ ]+ - "//' | sort | uniq -c | sort -rn | head -5
```
Every external IP was 404-only: `GET /`, `/api/.env`, `/SDK/webLanguage`, and one running a
Hikvision camera brute-force (`POST /ISAPI/Security/sessionLogin`, 583×). No business traffic → safe
to close. This check is what separates "attack surface" from "someone's integration".

**The rule.** `iptables -I INPUT` does **not** work for Docker-published ports — Docker's `DOCKER`
chain runs first. Use `DOCKER-USER`:
```bash
iptables-save > /root/iptables.bak.$(date +%F_%H%M)
iptables -I DOCKER-USER 1 -i ens192 -p tcp --dport 8080 -j DROP
iptables -L DOCKER-USER -n -v --line-numbers
```

**Verify from OUTSIDE the server** (running it on the box proves nothing):
```bash
nc -zv <public-ip> 8080          # TIMEOUT = blocked, as intended
curl -s -o /dev/null -w "%{http_code}\n" https://<domain>/web/login          # 200
curl -s -o /dev/null -w "%{http_code}\n" https://<domain>/api/docs           # 200
curl -s -o /dev/null -w "%{http_code}\n" -X POST https://<domain>/api/login \
     -H 'Content-Type: application/json' -d '{"db":"x","username":"y","password":"z"}'   # 401
```

**Persistence is a separate, approval-bearing step.** The rule lives in RAM only. `iptables-persistent`
was not installed and `/etc/iptables/` did not exist. A small systemd unit ordered `After=docker.service`
(because Docker creates the chain) with an idempotent `-C … || -I …` guard is the fix — but propose it
and wait. When the approval timed out, the right response was to stop and re-offer, not retry.

---

## Step 4 — Attribute the `400`s to an actual caller (answering the original question)

The API's own access log showed **all** `400`s from `172.21.0.1` (the bridge gateway = nginx), which
identifies nobody. The nginx vhost log carried the truth:
```bash
grep -E '"POST /api/models[^"]*" 400' /var/log/nginx/<vhost>.access.log | tail -15
# 42.114.15.23 ... "POST /api/models/search/recruitment-worker HTTP/1.1" 400 48 "-" "Dart/3.12 (dart:io)"
```
One client, a Flutter app, 76 failures — every response **48 bytes**, i.e. a single error message.

Reconstructed it without reproducing the failure, by matching the byte count:
```bash
docker exec <c> python3 -c "
import json
for m in ['Access Denied','Session expired','Odoo Server Error']:
    b=json.dumps({'message':m,'data':None,'code':0},separators=(',',':')); print(len(b), repr(b))"
# 48 '{\"message\":\"Access Denied\",\"data\":null,\"code\":0}'
```
Then traced why. `src/api/functions.py::execute()` pulls identity from the **JWT**, not the config:
```python
uid = kwargs.pop('uid', ''); password = kwargs.pop('password', ''); host = kwargs.pop('host', '')
models = xmlrpc.client.ServerProxy('{}/xmlrpc/2/object'.format(host))
... except Exception as e: raise APIException(message=sanitize_error_message(e))   # handler → 400
```
So a stale token replays an expired `uid`+`password`; Odoo answers `Access Denied`. Confirmed by
replaying a deliberately-bad call against both hosts — identical 53-char payload from each, ruling
out the host change as the cause. The same IP then `POST /api/login → 200` and
`search/recruitment-factory → 200` 17×.

**Verdict: client-side expired session, not an infrastructure fault.** Reported as such, plus the
separate finding that 159 of the day's `400`s were `GET /websocket?version=18.0-7` — a different bug
belonging to the Odoo vhost, not the API.

---

## Step 5 — Persist the port block (after approval)

Unit written to `/etc/systemd/system/block-api-8080.service`, `daemon-reload`, `enable --now`.
Then **simulated a reboot instead of trusting `is-enabled`**:
```bash
iptables -D DOCKER-USER 1            # remove it
systemctl restart block-api-8080     # unit must put it back
iptables -L DOCKER-USER -n -v --line-numbers
systemctl restart block-api-8080     # run twice
iptables -L DOCKER-USER -n --line-numbers | grep -c DROP     # must be 1, not 2
```
The `-C … ||` guard is what makes the second run a no-op. Re-verified from outside: `nc` timeout,
`web:200 api_docs:200`.

---

## Step 6 — Odoo 18 websocket (`400` → `101`)

Vhost only had `location /longpolling` (Odoo ≤16 naming). Odoo ≥17 clients call `/websocket`, which
fell through to `location /` (the HTTP port) and got `400`.

`map $http_upgrade $connection_upgrade` was already declared in a sibling vhost — `http` scope, so
reused, not re-declared. Inserted a `/websocket` block pointing at the 8072 upstream via a Python
heredoc with `assert s.count(old) == 1` (safer than `sed` for multi-line nginx blocks), then
`nginx -t` → `systemctl reload nginx`.

Proof required a real handshake; a plain GET still returns 400 by design:
```bash
curl -s -i "https://<domain>/websocket?version=18.0-7" \
  -H "Connection: Upgrade" -H "Upgrade: websocket" -H "Sec-WebSocket-Version: 13" \
  -H "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==" -H "Origin: https://<domain>" | head -8
# HTTP/1.1 101 SWITCHING PROTOCOLS + Sec-WebSocket-Accept
```

---

## Step 7 — Rebuild the drifted compose file

Reconstructed from `docker inspect` of both containers (image, restart policy, cmd, ports, mounts),
not from git. Real values differed from the file on three axes: image `fata-odoo:18` (file said
`odoo:18`), ports `18069`/`18072` (file said `8069`), and the entire `api` service was missing.

Validated without touching anything:
```bash
docker compose -f compose.develop.yaml config     # resolves .env, both services present
docker compose -f compose.develop.yaml ps         # now LISTS both running containers = adopted
docker compose -f compose.develop.yaml up -d --dry-run
#  Container recruitment-odoo-18      Running     <- untouched
#  Container recruitment-odoo-18-api  Recreate    <- expected: 0.0.0.0 -> 127.0.0.1 binding change
```
Before offering the recreate, confirmed `:latest` hadn't moved:
```bash
A=$(docker inspect <c> --format '{{.Image}}'); B=$(docker inspect doanvh0812/odoo-api:latest --format '{{.Id}}')
[ "$A" = "$B" ] && echo KHOP || echo LECH
```
Matched → recreate would reuse the exact running image. Left the recreate as a numbered offer with
its ~10s downtime stated; the deliverable (file no longer a landmine) was already complete.

---

## Compose drift — the landmine to check before any `docker compose`

```bash
docker inspect <c> --format '{{index .Config.Labels "com.docker.compose.project.config_files"}} | service={{index .Config.Labels "com.docker.compose.service"}}'
cat <that file>
```
The referenced compose file listed only the `odoo` service (no `api`) and published `8069:8069`
while the live container used `18069`. It had been edited after the stack was brought up. Anyone
running `docker compose up` would **destroy the API container**. Report it as a standing hazard even
though it's outside the requested work — and never route a fix through compose while it's drifted.
