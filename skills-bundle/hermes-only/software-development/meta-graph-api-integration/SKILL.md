---
name: meta-graph-api-integration
description: Build/debug integrations with Meta (Facebook) Graph API — OAuth login, long-lived User/Page/System-user tokens, debug_token diagnostics, error-code remediation, App Review/access levels, Chrome extension OAuth, secure FastAPI token backends, Odoo bridges.
---

# Meta Graph API integration

Trigger: anything touching Facebook/Meta Pages tokens, Facebook Login, Graph API errors, App Review, system users, or a token-manager backend/extension.

## Workflow
1. Verify current docs first (Graph version, token rules). `web_extract` may be unavailable (search-only backend) — fallback: `curl -sL -A Mozilla/5.0 -H "Accept-Language: en-US" https://developers.facebook.com/docs/<path>/` + strip tags in python, `find()` a keyword and print a window. Without Accept-Language you get Vietnamese pages.
2. Identify app type/mode/audience before choosing permissions (see references/meta-token-facts.md). Internal tool for own Pages = Business app + Standard Access + operators as app roles; no App Review.
3. Request minimum scopes (`pages_show_list` suffices to list Pages and get Page tokens).
4. All secret-bearing calls server-side: code exchange, `fb_exchange_token`, `debug_token` (app token `app_id|secret`). Add `appsecret_proof` on every user/Page call.
5. Never call a token "permanent": `expires_at=0` = no scheduled expiry, not a guarantee. Re-check periodically with `debug_token`; also check `data_access_expires_at`, `app_id` match, and required scopes.
6. Map Graph errors to remediation (table in references).

## Reference implementation
`~/PyCharmMiscProject/fb_token_manager/` — FastAPI backend (Fernet-encrypted SQLite, operator/Odoo hashed API keys, single-use OAuth state, redirect whitelist, log redaction), MV3 extension (`identity`+`storage` only, `launchWebAuthFlow` in service worker, redirect `https://<ext-id>.chromiumapp.org/fb`), Odoo 18 addon `fb_token_bridge` (config in odoo.conf, token fetched per call). Tests mock graph.facebook.com with `httpx.MockTransport`.

## Pitfalls
- Process-wide log redaction via `logging.setLogRecordFactory`: do NOT collapse `rec.msg = getMessage(); rec.args = ()` — uvicorn access formatter needs args tuple (crashes "Logging error"), and redacting a format string that has args can eat `%s` (`code=%s` matched → "not all arguments converted"). Redact each arg; redact msg only when no args. Silence `httpx`/`httpcore` loggers (they log full URLs with tokens).
- Docker Compose file-based `secrets:` are bind mounts keeping host perms/owner. Non-root container user (e.g. uid 10001) can't read host 600 files → `PermissionError /run/secrets/...`. Use secrets dir 700 + files 644, or `chown 10001` + 400. Also `COPY app` from host with 600 files → `RUN chmod -R a+rX,go-w app`.
- Terminal tool refuses `docker compose up -d` in foreground (treated as server). Build in foreground (`docker compose build -q`), run `docker compose up` with background=true, then curl healthz separately.
- Expired tokens can't be exchanged → re-run login. Page token dies when the user loses Page task (subcode 492) or password changes (460).
- System-user token creation needs app installed on system user + Ads Management API standard access; some businesses must use `set_token_expires_in_60_days=true`.

See `references/meta-token-facts.md` for verified doc excerpts (v26.0, Jun 2026) and error-code table.
