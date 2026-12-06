# Meta token facts (verified developers.facebook.com, docs updated 30 Jun 2026, latest Graph v26.0)

Versions: v26.0 (29/07/2026, TBD), v25.0 →29/07/2028, v24.0 →18/02/2028, v21.0 →21/01/2027, v20.0 →24/09/2026.

## Tokens
- User token default short-lived (hours). Long-lived (~60 days):
  `GET /{v}/oauth/access_token?grant_type=fb_exchange_token&client_id=&client_secret=&fb_exchange_token=` → `{access_token, expires_in≈5183944}`. Server-side only. Expired token cannot be exchanged.
- Code exchange: `GET /oauth/access_token?client_id&client_secret&redirect_uri&code`. Login dialog `https://www.facebook.com/{v}/dialog/oauth?client_id&redirect_uri&state&scope` (Login for Business: `config_id` + `override_default_response_type=true` instead of scope).
- Page token from long-lived user token via `GET /{user-id}/accounts` (or `/{page-id}?fields=access_token`): "do not have an expiration date and only expire or are invalidated under certain conditions". User needs a task on Page (ANALYZE, ADVERTISE, MODERATE, CREATE_CONTENT, MANAGE, MESSAGING, MANAGE_LEADS...).
- System user: `POST /{system-user-id}/applications business_app=APP_ID` (installing requires Ads Management API standard access+), then generate with `business_app`, `appsecret_proof`, `scope`, `set_token_expires_in_60_days` (recommended; mandatory for some businesses). Non-expiring vs 60-day types. System user + token owner in same Business Manager.

## debug_token
`GET /debug_token?input_token=` with app token or app developer token of same app. Fields: app_id, application, is_valid, expires_at (0 = none), data_access_expires_at, issued_at, scopes, granular_scopes, user_id, profile_id (Page for impersonation), error{code,message,subcode}.

## appsecret_proof
HMAC-SHA256(key=app_secret, msg=access_token) hex. Enable "Require App Secret" in app advanced settings.

## Access levels / review
- Standard Access: auto for Business/Consumer/Gaming apps; only users with a role on the app (or Business that claimed it).
- Advanced Access: any user; needs Business Verification + per-permission App Review. All Page permissions need App Review once live for non-role users.
- Business apps have no dev/live mode. Consumer apps in Development mode: any permission, only role users.

## Error codes → remediation
| code/subcode | meaning | action |
|---|---|---|
| 190 / 102 (no sub) | token expired/revoked/invalid | re-login |
| 458 | app not installed | re-auth |
| 459 / 464 | checkpointed / unconfirmed | user logs in facebook.com |
| 460 | password changed | re-auth |
| 463 | expired | re-auth |
| 467 | invalid token | re-auth |
| 492 | Page token user lost Page role | restore task, re-auth |
| 10, 200–299 | permission missing/removed | re-request; check Advanced Access |
| 4, 17, 32, 341, 613, 80000–80014 | throttling | back off; X-App-Usage / X-Business-Use-Case-Usage |
| 368 | policy block | wait |
| 3 | capability | app features/products |
| 1, 2 | transient | retry |
