# Meta facts (verified 10/2026, Graph v26.0) and recipes

## Tokens
| Kind | Lifetime | How |
|---|---|---|
| User short-lived | hours | Login dialog `https://www.facebook.com/v26.0/dialog/oauth?client_id&redirect_uri&state&response_type=code&scope=...` → server `GET /oauth/access_token?client_id&client_secret&redirect_uri&code` |
| User long-lived | ~60 days | `GET /oauth/access_token?grant_type=fb_exchange_token&client_id&client_secret&fb_exchange_token=SHORT` (server only; expired token cannot be exchanged) |
| Page (from long-lived user) | no expiry date, can be invalidated | `GET /me/accounts?fields=id,name,tasks` (paginate `paging.cursors.after` while `paging.next`) or `GET /{page-id}?fields=access_token` |
| System user | never or 60 days (`set_token_expires_in_60_days=true`, mandatory for some businesses) | BM admin: `POST /{system-user-id}/applications business_app=APP_ID` (needs Ads Management API standard access), then generate with `scope` + `appsecret_proof`. Practically: Business Settings → System users → Generate token |
| App | — | `APP_ID|APP_SECRET`, server only; used for `debug_token` |

`data_access_expires_at` (90 days since last user activity) is separate from `expires_at`.
`appsecret_proof = HMAC_SHA256(key=app_secret, msg=token)`; enable "Require App Secret".
Facebook Login for Business (Business apps): `config_id=<ID>&override_default_response_type=true`
instead of `scope`.

## Access levels
- Standard Access (automatic): only users with a role on the app / in the claiming Business.
- Advanced Access: anyone; needs Business Verification + App Review per permission.
- Business apps have no dev/live mode; Consumer apps in Dev mode only serve role holders.
- Pages permissions: `pages_show_list` (list + tokens), `pages_read_engagement`, `pages_manage_posts`,
  `pages_manage_metadata` (webhooks subscribe), `pages_messaging`, `read_insights`; Instagram DMs:
  `instagram_manage_messages`.

## Error codes → remediation
190/102 invalid token; subcodes 458 app not installed, 459 checkpoint, 460 password changed,
463 expired, 464 unconfirmed user, 467 invalid, 492 lost Page role. 10 and 200–299 permission.
4/17/32/341/613/80000–80014 throttling. 368 policy block. 3 capability. 1/2 transient. 100 bad param.
Implemented in `fb_token_manager/backend/app/diagnostics.py::classify_error`.

## Messenger webhook
- App level: Callback URL + verify token (echo `hub.challenge`), subscribe field `messages`.
- Page level: `POST /{page-id}/subscribed_apps?subscribed_fields=messages` with Page token
  (needs `pages_messaging` + `pages_manage_metadata`, MODERATE task). Check with GET.
- Validate `X-Hub-Signature-256: sha256=<HMAC_SHA256(app_secret, raw_body)>`.
- Send API free reply window: 24h after the user's last message; outside needs message tags.

## Printing a chat transcript for the user
```python
m = get(f"{conv_id}/messages", fields="created_time,from,message,attachments{mime_type,name},sticker", limit=20)
for x in reversed(m["data"]):   # API returns newest first
    # convert created_time (+0000) to UTC+7, show "[đính kèm: image/jpeg]" for attachments
```
Present as a quoted dialogue; note obvious business signals (slow reply, unanswered lead) briefly.

## Live integration test of the project
`FBTM_IT_APP_ID / _APP_SECRET / _USER_TOKEN / _PAGE_ID` from a local 600 env file →
`.venv/bin/pytest tests/test_integration.py -s` (read-only). User token: Graph API Explorer with the
right app selected (otherwise `wrong_app`), add `pages_show_list`, tick the Page in the dialog.
