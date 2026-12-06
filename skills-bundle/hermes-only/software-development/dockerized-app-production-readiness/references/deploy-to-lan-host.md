# Deploy the compose stack to a LAN host behind a NAT gateway

Request shape: "deploy lên <public-ip> port <N>". The public IP is usually a router/NAT. The box you
reach on it is not necessarily where the app should run.

## 1. Find out where the public port actually lands (before building anything)
- Test with a raw TCP read, not curl. curl only shows `000` or "HTTP/0.9 not allowed".
  ```bash
  timeout 6 bash -c 'exec 3<>/dev/tcp/<ip>/<N>; timeout 3 head -c 60 <&3'
  ```
  A banner like `SSH-2.0-OpenSSH_10.2p1` means the port is forwarded to some host's SSH.
- Compare that banner with `ssh -V` on each LAN box. A different version means a different host.
- To prove the NAT target, run a throwaway `python3 -m http.server <N>` on the gateway and curl
  from outside. If you still get the SSH banner, the forward goes elsewhere. Kill it, rm the dir.
- Then try `ssh -p <N> user@<ip>`. That forwarded SSH is often the best deploy host.

## 2. Pick the host
Check disk, RAM, docker group (`id`), `sudo -n true`, and existing containers/ports/compose
projects (`docker compose ls`, `ss -lnt`).

Hermes blocks piping a password into `sudo -S`. Don't try. Ask the user to:
- add `user` to the docker group, or
- install the agent key into `~/.ssh/authorized_keys`.

Give them the exact 3-line authorized_keys snippet.

Disk is the usual blocker: the api image is ~1.2 GB, plus postgres, redis and data. If the user
offers another box, they will paste `df -h` and `ip a`. That is a go-ahead to use it.

## 3. Ship and start
1. Ship the committed tree: `git archive --format=tar.gz HEAD`, `scp -P <port>`, untar into
   `~/<app>`. Check `git status` is clean first.
2. Generate `.env` ON the server with umask 077, then `chmod 600`. Secrets never pass through chat or
   the local machine:
   - `POSTGRES_PASSWORD=$(openssl rand -hex 24)`
   - `INTEGRATION_SECRET_KEY=$(openssl rand -base64 32)`
   - `SEED_ADMIN_PASSWORD` random
   - `SWAGGER_ENABLED=false`
   - `MOCK_PROVIDER_ENABLED=false`
   - `HTTP_PORT=<N>`
   - `COOKIE_SECURE=false` only while it is plain HTTP; say so.

   Guard against overwriting an existing `.env`.
3. Build and start, in background with a log file:
   - `docker compose build`
   - `docker compose run --rm -T migrate < /dev/null`
   - `docker compose up -d --wait`
4. Verify each hop and report it as a table:
   - `127.0.0.1:<N>/api/v1/ready` → 200
   - from another LAN box → 200
   - from outside → ?
   - `/api/docs`, `/api/v1/metrics`, `/.env` → 404
   - the other containers on the host are still Up

## 4. If the public port is taken by SSH
Don't reuse it. Offer two router options, recommended first:
1. A new external port → `<host>:<N>`. Keep SSH.
2. Swap: `<N>` → app, plus a new port → `<host>:22`. Otherwise you lose your own way in.

Or skip the router entirely with a Cloudflare Tunnel (gives HTTPS too). See section 5.

## 5. HTTPS via Cloudflare Tunnel (no router change)
Ask shape: "dùng cloudflare cli tạo domain và map tunnel". Check the server first:
`ls ~/.cloudflared /etc/cloudflared; cloudflared tunnel list`. If `~/.cloudflared/cert.pem` exists, the
user is already logged in to a zone, and these work as that (non-root) user:
```bash
cloudflared tunnel create <app>                      # writes ~/.cloudflared/<uuid>.json
cloudflared tunnel route dns <app> <app>.<zone>      # CNAME, proxied
```
- Zone and account IDs can be read from `cert.pem` (base64 JSON between the `ARGO TUNNEL TOKEN` markers).
  Print only `zoneID`/`accountID`, never `apiToken`. Before choosing a name, check it isn't taken:
  `dig +short <name> @1.1.1.1` should be empty.
- Run the connector as an opt-in compose service, not systemd (no sudo needed, and it restarts with docker):
  ```yaml
  cloudflared:
    image: cloudflare/cloudflared:<pinned>
    profiles: ["tunnel"]
    restart: unless-stopped
    user: "${CLOUDFLARED_USER:-65532:65532}"   # set to `id -u`:`id -g` of the owner of ./cloudflared
    command: ["tunnel", "--no-autoupdate", "--config", "/etc/cloudflared/config.yml", "run"]
    volumes: ["./cloudflared:/etc/cloudflared:ro"]
    depends_on: { nginx: { condition: service_healthy } }
  ```
  Put the following in `./cloudflared` (`chmod 500` dir, `400` files, git-ignored):
  - the copied `<uuid>.json`;
  - a `config.yml` with ingress `- hostname: <app>.<zone>` → `service: http://nginx:80`, then
    `- service: http_status:404`.
- Start it: `docker compose --profile tunnel up -d cloudflared`. The logs should show 4×
  `Registered tunnel connection`.
- In `.env` (back it up first): set `COOKIE_SECURE=true`. Leave `TRUST_PROXY_HOPS=1`, because the api's
  only proxy is still nginx.
- In nginx (http scope):
  `set_real_ip_from 172.16.0.0/12; real_ip_header CF-Connecting-IP;`. Without it, every client has the
  cloudflared container IP and the login rate limit locks everyone out together. Check it with
  `curl ifconfig.me` on your own machine, then make sure that IP appears in the nginx access log.
- Verify from outside:
  - `/api/v1/ready` and `/` return 200, with `server: cloudflare`;
  - docs, metrics and `/.env` return 404;
  - a scripted login returns a session cookie with `secure=True`, and `/auth/me` returns 200;
  - a real browser can log in and open the main pages.
- Expected console noise: the Cloudflare Web Analytics beacon (`static.cloudflareinsights.com`) is
  blocked by the app's CSP. Tell the user to turn Web Analytics off for the zone if they want a clean console.
- A pre-existing `/etc/cloudflared/config.yml` for another app that no service runs: leave it alone, and
  mention it in the report.
- Browser-walk script traps:
  - the login page also has an `h1`, so wait for the login heading to *detach*;
  - the password field label also matches the show-password button, so use `{ exact: true }`.

## 6. Redeploy (feature work on an already-deployed server)
1. `scripts/backup.sh` on the server first (prints `backup ok: <file>`).
2. `git archive HEAD` → scp → `tar xzf` over `~/<app>`. This keeps untracked `.env`, `cloudflared/` and `backups/`.
3. In the background: `docker compose build api nginx` → `docker compose run --rm -T migrate < /dev/null`
   → `docker compose --profile tunnel up -d --wait --no-build api worker nginx`. The tunnel container
   keeps running.
4. Check the data with a read-only `.sql` file: scp it over, then
   `docker compose exec -T postgres sh -c "psql -U \$POSTGRES_USER -d \$POSTGRES_DB -q" < f.sql`, then rm it.
   Inline SQL over ssh gets lost in nested quotes; `\pset format unaligned` keeps the output compact.
5. Verify from outside: `/api/v1/ready` through the domain, plus a short browser check of the changed screen.

## "Status says X, is it right?" from a screenshot you can't read
Check prod directly instead of guessing what the picture shows:
- the job/lookup tables (counts by status);
- the nginx log for the expected write request (`grep -c "POST /api/v1/imports"`);
- the worker log.

"0 rows + no POST" means nothing was uploaded. The label the user saw is likely UI copy, e.g. a stepper
step named "Đang chạy". Say so, and propose clearer wording.

## Report
- Hand over the admin login (it is now in chat: tell the user to change it).
- Remind them to delete `SEED_ADMIN_PASSWORD` from `.env`.
- Mention: no backup cron yet, no TLS.
