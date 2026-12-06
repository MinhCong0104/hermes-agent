# Contact "has account" status, full profile, background scan cron

User ask (ContactHub): "lưu đủ thông tin user khi api trả về; import lên rồi chạy cron quét từng số và
đánh dấu có Zalo hay chưa". Built and verified (107 API tests, e2e 12/12).

## Data model (one migration, hand-written, drift-checked)
- `contacts.zalo_status` TEXT default `'unknown'` (`yes|no|unknown`), `zalo_checked_at`, `zalo_profile` JSONB;
  index `(organization_id, zalo_status)`.
- `lookups.result_profile` JSONB (profile per lookup = history), `lookups.scan` bool; index
  `(account_id, scan, status)`.
- `integration_accounts.auto_scan` bool + `auto_scan_by_id` (the user it runs as).
- Backfill in the same migration: any `success` lookup → yes; else any `not_found` → no; errors leave unknown.

## Rules
- Provider returns the raw profile: `LookupResult = {found, uid, name, profile}`. zca `findUser` returns
  `UserBasic` {uid, display_name, zalo_name, avatar, cover, status, gender 0=male/1=female, dob, sdob,
  globalId, bizPkg}. Mock returns the same shape (gender from last digit) so UI/storage are exercised.
- Store via `cleanProfile()`: JSON round-trip, drop if > 16 KB (unofficial API, untrusted size).
- Status update inside the lookup's finish transaction: found → `yes` + profile; not_found →
  `updateMany where zaloStatus != 'yes'` → `no` (a 2nd phone without Zalo never downgrades yes).
  Errors never touch status.
- Cron (`scanTick`, BullMQ job scheduler every 60 s in the worker, own queue excluded from
  `QueueName`): for each `autoScan && connected && !suspended` account, top up to `SCAN_QUEUE_DEPTH`
  (10) waiting `scan=true` lookups. Pick under `pg_advisory_xact_lock(hashtext('scan:'+orgId))`:
  active contacts, status unknown, has a phone, no queued/processing lookup; oldest first; oldest phone.
  `requestedById = autoScanById` so the existing "requester still has lookups.run" check applies.
  The cron never calls the provider; the normal per-account budget decides when lookups run.
- Toggle `POST /integrations/accounts/:id/auto-scan {enabled}` (integrations.manage; on requires
  connected account + lookups.run). Off → mark this account's queued `scan` lookups `skipped/scan_stopped`
  (hand-started ones untouched). Audit on/off.
- `GET /contacts?zalo=yes|no|unknown` (also accepted by export DTO; export adds zalo_status/name/checked_at).
  `GET /integrations/zalo-summary` → {yes, no, unknown (with phone), noPhone}.

## UI
- Contacts: status chips (Có Zalo / Không có / Chưa quét) before tag chips; Zalo column from `zaloStatus`.
- Detail: "Zalo" card: avatar, name, badge, gender/birthday/status/uid, "Kiểm tra <when>".
- Integrations: summary card with counts linking to filtered lists + ETA
  (`unknown / (50 × scanning accounts)` days — mark as ponytail, assumes default budget) and a per-account
  "Tự quét danh bạ" checkbox. Show the checkbox whenever `autoScan` is on even if the account dropped
  to reauth_required, with a warning — otherwise it can't be switched off (hit in e2e: mock number
  ending in 8 → auth failure mid-scan).
- Avatars: CSP `img-src` must allow the CDN (`https://*.zdn.vn` for Zalo, e.g. s120.avatar.talk.zdn.vn
  — found by web search, unconfirmed with a real account) and the UI should render only URLs whose host
  ends with that domain; `referrerPolicy="no-referrer"`.

## Tests that mattered
- hit stores profile on lookup + contact yes; miss → no; error stays unknown; second phone miss keeps yes
  (mutated the guard once → test failed "expected 'no' to be 'yes'").
- cron: nothing without auto-scan; picks exactly the unknown contacts with a phone (not no-phone, not
  archived), never twice, not on other accounts; off drops queued scan lookups, manual one untouched.
  Assert on DB state, not on `scanTick()` return value — the worker's own scheduler may run concurrently.
  Call `h.app.get(IntegrationsService).scanTick()` (expose `app` from the test harness).
- Update `zca.provider.spec` expectation to include `profile`.
- e2e: the cron takes the OLDEST unknown contacts, so on a shared dev DB don't create one contact and
  wait for it; find this account's finished scan lookups newer than the step start (via recent contacts'
  lookup history) and check that contact's page. Cleanup (turn scan off) in `finally`, wrapped so it
  can't mask the real failure, and waiting for the account list to render first.
