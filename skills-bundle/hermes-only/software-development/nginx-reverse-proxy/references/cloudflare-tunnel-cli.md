# Cloudflare Tunnel via CLI to a LAN service (verified: tongkho.doanvh.qzz.io, 2026-11)

Use when the user asks "dùng cloudflare cli tạo domain + chạy tunnel trỏ về service X" — e.g. the
public domain is down (expired registrar domain) but the backend behind the NAT gateway is healthy.

## Steps
1. **Login (needs the user's browser).** Run in background with a watch pattern:
   `cloudflared tunnel login 2>&1 | tee /tmp/cf_login.log` → send the `dash.cloudflare.com/argotunnel?...`
   URL. Tell the user up front: log in, **pick one zone, press Authorize**. "Đã đăng nhập" alone leaves
   the process at `Waiting for login...` and no `~/.cloudflared/cert.pem`. Check the file, not the claim.
2. **Which zone did they pick?** cert.pem = base64 JSON with `zoneID`, `accountID`, `apiToken`:
   ```python
   d=json.loads(base64.b64decode(''.join(re.search(r'-----BEGIN ARGO TUNNEL TOKEN-----(.*?)-----END',t,re.S).group(1).split())))
   ```
   Query `GET /zones/{zoneID}` with `Bearer apiToken` to read the zone name. **Do NOT probe by running
   `cloudflared tunnel route dns <existing-tunnel> tmp-xxx`** — it creates a real CNAME on another tunnel
   (happened; had to delete it via `DELETE /zones/{z}/dns_records/{id}` and report it).
   Existing hostnames of the account (e.g. `contacthub.doanvh.qzz.io`) hint at the zone.
3. Pick the hostname (`<service>.<zone>`), check no record exists (`GET dns_records?name=`), then:
   `cloudflared tunnel create <name>` → creds `~/.cloudflared/<TID>.json`;
   `cloudflared tunnel route dns <name> <hostname>`.
4. **Config** — mirror the gateway nginx vhost's upstreams (Odoo: web + longpolling):
   ```yaml
   tunnel: <TID>
   credentials-file: /etc/cloudflared/<TID>.json
   ingress:
     - hostname: <host>
       path: ^/(longpolling|websocket)
       service: http://192.168.1.129:8099
     - hostname: <host>
       service: http://192.168.1.129:8098
     - service: http_status:404
   ```
   `cloudflared tunnel ingress validate --config <file>` locally first.
5. **Run on the gateway that can reach the LAN host** (.98 app2, NOPASSWD sudo): install the official
   `.deb` from GitHub releases, `install -m 600` creds + `-m 644` config into `/etc/cloudflared/`,
   delete the /tmp copies, `cloudflared service install`, `systemctl enable --now cloudflared`.
   Proof: journal shows 4× `Registered tunnel connection`; `is-enabled` = enabled.
6. **Verify from outside:** `/web/login` 200, `/web/webclient/version_info` (shows Odoo version),
   headers `server: cloudflare` + `cf-ray`. Longpolling holds ~50 s — test it from the gateway with
   `-m 70`, not a 20 s curl from outside (that prints 000 and looks broken).

## Pitfalls
- Odoo behind the tunnel redirects `https://…/` to `http://…/web` when `proxy_mode` is off → tell the
  user to set `proxy_mode = True` (+ restart) on the Odoo host; may also need `web.base.url`.
- Report the footprint: tunnel name/ID, DNS record, service on which host, creds paths (local + gateway),
  and the removal commands (`systemctl disable --now cloudflared`, `cloudflared tunnel delete <name>`).

## Follow-up "login báo lỗi không thể kết nối SMTP" on the tunneled Odoo
Not the tunnel. Path that found it fast (tongkho, Odoo 14 container on .129):
1. `docker ps` via the jump script (`printf '%s\n' "$P" | ./j129.sh 'sudo -S -p "" …'`) → container `tongkho`,
   bind-mount `/home/odoo/luan/tongkho` → config at `<mount>/config/odoo.conf`.
2. `docker logs` was empty because the conf has `logfile = …/odoo.log` (2 GB, binary-ish): use
   `tail -c 60000000 <log> | grep -a -iE 'smtp|auth_signup|MailDelivery'`. It showed
   `Password reset attempt for <email>` ×13, then `Login successful` for the same user — the error came
   from **Quên mật khẩu**, not login.
3. Query the DB from inside the container with python + the conf's db creds:
   `ir_mail_server` empty → falls back to `smtp_server = localhost:25` from odoo.conf, nothing listens
   (`connect_ex` = 111); `mail_mail` last 30 days: 111 rows all `exception`, `failure_reason='111 Connection refused'`.
Answer: no outgoing mail server configured; every system email fails; login itself works. Offer to add an
outgoing server (Gmail/Workspace `smtp.gmail.com:587` STARTTLS + App Password) — credentials via a file,
not chat.

## Follow-up "in phiếu (PDF) mất CSS bảng" on the tunneled Odoo
Also not the tunnel. Odoo's wkhtmltopdf loads report CSS from `report.url` (tongkho had
`https://tongkho.viete.one`, the expired domain) → log `wkhtmltopdf: Exit with code 1 due to network error:
ContentNotFoundError`. Test the asset URL from inside the container with python `urlopen` (public URL: SSL
fail; `http://localhost:1011/web/content/<id>/web.report_assets_common.css`: 200), set `report.url` to the
localhost URL, `nextval('base_cache_signaling')`, render one delivery slip in `odoo-bin shell` and check no
wkhtmltopdf warning + OpenSans in `pdffonts`. Survives the old domain coming back; revert = old value.
Running scripts inside that container: `printf "$P" | ./j129.sh 'cat > /tmp/x.py' < x.py`, then
`docker cp` + `docker exec tongkho python3 /tmp/x.py` (db creds from `/odoo_14/config/odoo.conf` via
configparser) — avoids triple-nested shell quoting.
