---
name: meta-graph-api
description: Work with Meta (Facebook) Graph API for Pages — OAuth/token acquisition, long-lived and Page tokens, System User tokens, token diagnostics (debug_token), Messenger read/webhook readiness, access levels/App Review, and building tooling around it (FastAPI backend, Chrome MV3 extension, Odoo bridge). Use when the user pastes a Facebook token, asks "token này dùng được X không", or wants to build/fix anything that calls graph.facebook.com.
---

# Meta Graph API (Pages, tokens, Messenger)

Project built for this: `~/PyCharmMiscProject/fb_token_manager/` (FastAPI backend + MV3 extension +
Odoo addon `fb_token_bridge`, README has Meta app setup, troubleshooting, security checklist).
Reuse it rather than rewriting. Key facts and recipes: `references/meta-facts-and-recipes.md`.

## Verify docs before claiming behaviour
Meta changes versions ~2×/year (v26.0 current as of 07/2026). Fetch the live page before stating
limits/permissions. developers.facebook.com serves the user's locale — force English:
```bash
curl -sL -A "Mozilla/5.0" -H "Accept-Language: en-US" "https://developers.facebook.com/docs/<path>/" > /tmp/p.html
# strip script/style/tags with python re + html.unescape, then print a window around a keyword
```
Pages worth knowing: `facebook-login/guides/access-tokens/get-long-lived`, `graph-api/reference/debug_token`,
`graph-api/guides/error-handling`, `graph-api/overview/access-levels`, `graph-api/changelog` (version
expiry), `messenger-platform/webhooks`, `business-management-apis/system-users/install-apps-and-generate-tokens`,
`facebook-login/facebook-login-for-business` (config_id replaces scope).

## Checking a token the user pasted (read-only)
Order of calls, all GET, never write:
1. `debug_token?input_token=T` — needs an **app token or a token of an app admin/dev**. With only the
   token itself it returns `(#100) You must provide an app access token…`. Say "hạn/scope chưa xác định
   được" — never guess expiry. Offer: user pastes into developers.facebook.com/tools/debug/accesstoken,
   or puts App ID/Secret in a local 600 file.
2. `me?fields=id,name` — tells user vs Page token (Page name returned → Page token).
3. `app?fields=id,name` — which app issued it (works without secret).
4. Capability probes: `me/conversations?fields=updated_time,message_count&limit=3`, then
   `{conv}/messages?fields=created_time,from,message&limit=20`; Instagram:
   `me/conversations?platform=instagram` (error #230 = missing `instagram_manage_messages`).
5. Webhook readiness: `me/subscribed_apps` (empty = no app receives callbacks). Subscribing needs
   `pages_messaging` + `pages_manage_metadata` + MODERATE task; delivery to non-role users needs
   Advanced Access (Business Verification + App Review) and app Live. Callback URL lives in the App
   Dashboard (Webhooks / Messenger API Settings), not in the token or Page settings.
`me/permissions` and `me?fields=tasks` do **not** work on a Page token (#100) — don't use them to read scopes.

Answer the user's literal question first ("dùng được webhook không" → có/không/chưa xác định + the one
missing piece). This user cut a long webhook explanation short with "anh chỉ cần biết token có thể
sử dụng được webhook hay ko thôi" — lead with the verdict, then at most the steps to confirm.

## Security rules (non-negotiable)
- Token/secret pasted into chat = compromised: say so once, recommend revoke (remove app in Facebook
  Settings → Business integrations, or reset App Secret).
- Ask for secrets via a local file (`~/.fbtm_it.env`, chmod 600), never via chat; delete it
  (`shred -u`) right after the run; filter `EAA[A-Za-z0-9]{10,}` out of printed output.
- Never claim a token is permanent. `expires_at=0` = "no scheduled expiration", still invalidated by
  password change, role removal, app removal, permission removal.
- Reading Page inbox/chat for the user is fine when asked; sending, subscribing a Page, or changing
  app config = state change → ask first.

## Pitfalls hit while building the tooling
- Python `logging` redaction via `setLogRecordFactory`: do NOT collapse `msg % args` into msg — uvicorn
  access formatter indexes `record.args` and breaks; and redacting a format string with args eats
  `%s` (pattern `code=`) → "not all arguments converted". Redact args when present, msg otherwise.
- Docker Compose file-secrets are bind mounts that keep host perms: container non-root uid can't read
  600 files. Use secrets dir 700 + files 644, or chown to the container uid.
- Files written with mode 600 then `COPY`-ed into an image are unreadable by `USER app` → `chmod -R a+rX` in Dockerfile.
- Chrome MV3: `optional_host_permissions` patterns have no port; request `${protocol}//${hostname}/*`,
  not the origin with `:8000`. Pin extension ID by adding a public `key` to manifest.json
  (ID = first 32 hex of sha256(DER pubkey) mapped 0-9a-f→a-p); redirect URI
  `https://<id>.chromiumapp.org/<path>` must be registered in the Meta app.
- Hermes terminal refuses foreground `docker compose up`; build with `-q`, run `up` with background=true, then curl healthz.
