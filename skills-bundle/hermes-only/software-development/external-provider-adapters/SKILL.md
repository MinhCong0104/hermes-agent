---
name: external-provider-adapters
description: "Plug external/unofficial APIs (Zalo zca-js, lookup/messaging providers) into a backend behind a provider interface: encrypted credentials, QR/OAuth login in a worker, per-account rate budget, no rotation, honest error states. NestJS + Prisma + BullMQ patterns."
version: 1.0.0
metadata:
  hermes:
    tags: [integration, provider, nestjs, bullmq, prisma, zalo, zca-js, rate-limit, credentials]
---

# External provider adapters

Use when adding a third-party account integration (lookup, messaging, CRM sync) to a backend,
especially session-based/unofficial ones (zca-js personal Zalo, cookie/QR logins).

## User stance (doan)
- User decides whether an unofficial provider is acceptable. Once they say "dùng zca", build it
  for real — don't re-litigate or ship an empty stub. State risks once in a doc
  (`docs/<provider>-risks.md`), keep it default-off via env flag, then implement.
- Install with the repo's package manager (pnpm workspace → `pnpm --filter <pkg> add x@ver`),
  pin exact version, even if the user types `npm install`. Say why in one line.
- Verify with real runs (tests + docker e2e through nginx). Report numbered next-step choices.

## Architecture (proven in ContactHub, apps/api/src/integrations/)
1. `providers.ts`: `LookupProvider` interface {name, platform, capabilities, login(onQr), lookupX(session, input), forget(accountId)} + `ProviderError(kind, code, retryAfterMs)` with kinds `rate_limited | auth | transient | failed`. `MockProvider` deterministic by input (last digit → outcome) so tests cover every branch without accounts.
2. `registry.ts`: only enabled providers registered (env flags). Core features never depend on one.
3. Tables: `integration_accounts` (status, suspendedUntil, lastSuccessAt, lastErrorCode, consecutiveErrors, qrImage while pending), `integration_credentials` (separate table, AES-256-GCM, AAD = account id), `integration_events` (type + code only), `lookups` (history; status `queued|processing|success|not_found|error|skipped|unsupported`).
4. Login runs in the worker (`logins` queue, attempts=1, concurrency ~5); QR stored on the row, polled via `GET /accounts/:id/qr` gated by manage permission (QR = login secret). Apply result only `where status='qr_pending'` (admin may have disconnected). Maintenance resets stale `qr_pending`.
5. Lookup worker: re-check account connected, requester still has permission, identifier still on contact, then claim budget under `pg_advisory_xact_lock(hashtext(accountId))` counting `startedAt` in last minute/day. Over budget / suspended → return a Date; worker does `job.moveToDelayed(ts, token); throw new DelayedError()` (no retry attempt consumed). Same account always — never rotate.
6. Error mapping: rate_limited → set suspendedUntil, requeue same lookup; auth → delete credential, status `reauth_required`; transient → throw (BullMQ backoff), markFailed after last attempt; failed → `error` + consecutive-error breaker pauses account. Errors are NEVER recorded as not_found.
7. Results only add data (e.g. `platform_uid` identifier, `createMany skipDuplicates`); if owned by another contact, note `uid_on_other_contact`, don't move.
8. One request = one record; no bulk endpoint for lookups of personal data. Audit request + completion (metadata without values).
9. **Manual "look up this typed number"** (user: "chưa có chức năng tìm số thủ công từng số một").
   Before building, ask where a result for an unknown number lives (clarify with choices: reuse/create
   contact vs separate history table vs audit only). User chose find-or-create:
   `POST /contacts/lookup {phone, accountId, region?}` → `{contactId, created, lookup}`.
   - Validate account (shared `usableAccount()` helper) and normalize the phone BEFORE creating
     anything; bad number / disconnected account leaves no contact behind.
   - Owner via unique `(org, type='phone', provider='', value)`; else create through
     `ContactsService.create(..., 'provider')` (dedup + audit in one place). Catch the 409 from a
     concurrent create and reuse the winner's contact.
   - Creating needs `contacts.write` (checked in service via `auth.permissions`; route needs only
     `lookups.run`): known number still works, unknown → 403 `contact_create_forbidden`.
   - Reuse `requestLookup(..., only=value)` so only the typed number is looked up even if the contact
     has several phones; same budget, pending-dedup, history.
   - UI: one input + account select (last account in localStorage); submit clears + refocuses; "Vừa tra"
     list polls each row. Contacts search with 0 results that looks like a phone links to
     `/lookup?phone=…`. No paste-a-list box.
   - Tests: new number creates contact + links uid; other-format known number reuses contact with
     exactly 1 new lookup; invalid phone / disconnected account create nothing; role without
     contacts.write; other org's account → 400 `unknown_account`.
10. **"Does import also look numbers up?"** Answer straight: no — import never touches providers, by
    design. Give reasons with numbers: budget math (3/min, 50/day per account → 1.000 numbers ≈ 20
    days on one account), ban risk of bulk lookups of strangers on unofficial APIs, personal-data law
    (each lookup human-initiated + audited). Then OFFER, don't build: opt-in checkbox at the confirm
    step + account select (default off), lookups only for contacts the import CREATED, same
    budget/pause/no rotation, progress with looked-up/waiting/ETA, per-import cap (e.g. 200) with a
    warning above it. Wait for the user's go.
11. **Built version of 10 (user said "có")** — proven in ContactHub:
    - Schema: `import_jobs.lookup_account_id` (FK SetNull) + `lookups.import_job_id` (FK SetNull,
      index `(import_job_id, status)`). Hand-written migration → check drift on a throwaway Postgres:
      `prisma migrate deploy` then `prisma migrate diff --from-url … --to-schema-datamodel … --exit-code`
      (0 = no drift). `scripts/backup.sh` before running `migrate` on the dev DB.
    - Confirm DTO gets `lookupAccountId?` (whitelist + forbidNonWhitelisted rejects it otherwise).
      Validate at confirm with the same checks as a manual lookup (`lookups.run` → 403
      `lookups_forbidden`, unknown/other-org → 400 `unknown_account`, not connected → 409); audit the
      account id in `import.confirm` metadata. `ImportsService` now needs `ProviderRegistry` (update
      any test that `new`s it).
    - Worker: create the lookup inside the row's transaction only when `outcome.status === 'created'`
      and the row has a phone (first phone); decrement an in-memory budget initialised as
      `IMPORT_LOOKUP_MAX − count(lookups where importJobId)` so retries continue the same cap. Read the
      account's provider once per job (null if account deleted → stop). Enqueue AFTER the batch commits;
      a missed enqueue is picked up by the maintenance sweep of queued lookups.
    - `GET /imports/:id` returns `lookups` = counts by status (null when not opted in); upload response
      carries `lookupMax` so the UI can warn when rows > cap.
    - UI: checkbox at the mapping step (only with `lookups.run` and a phone column mapped; disabled
      with reason if no connected account) + account select; progress page card "Tra Zalo" with
      waiting/success/not_found/error and a poll of 5 s while any are queued/processing.
    - Tests: cap honoured (3 new phones, cap 2 → exactly 2 lookups), existing contact not looked up,
      other account untouched, no opt-in → `lookups: null`, refusals. Mutate an assertion once to prove
      the test can fail.
    - e2e with a mock account that already spent its 3/min budget earlier in the run: the import lookup
      waits for the next minute by design — give that wait ~150 s instead of calling it a bug.
12. **"Lưu đủ thông tin + cron quét đánh dấu có Zalo hay chưa"** (built after the user asked for it):
    keep the provider's whole profile (per lookup + latest on the contact), a contact-level
    `zaloStatus yes|no|unknown` (found on any phone = yes; a miss never downgrades yes; errors never set
    no), and a per-account opt-in "auto-scan" cron that only tops up a small queue (10) of lookups for
    unknown contacts — the account budget still paces it, no rotation, runs as the user who enabled it.
    Before building, read the provider's real return type in its `.d.ts` (`findUser` → `UserBasic`);
    don't guess fields. Tell the user the ETA math (20k contacts ÷ 50/day/account) and the extra
    personal data (avatar, birthday, gender). Details: `references/status-profile-background-scan.md`.
13. **"Tên hiển thị nên ưu tiên tên Zalo"**: never overwrite the name the team typed. Add a separate
    column `contacts.zalo_name`, set on every successful lookup (`res.name` trimmed and capped; a miss
    keeps the old value). The migration backfills it from the stored profile:
    `COALESCE(NULLIF(btrim(profile->>'display_name'),''), profile->>'zalo_name')`.
    - Add the column to the list select.
    - Search matches `displayName` OR `zaloName`.
    - Web `contactName()`: zaloName → displayName → first phone → "Chưa đặt tên". `altName()` shows the
      typed name as a muted second line ("Tên đã lưu: …" on detail) when it differs.
    - Self-check the priority in the web format check.
    - API test: the seeded contact has a typed name ≠ the Zalo name, so it asserts zaloName is set, the
      typed name survives, and the contact is searchable by the Zalo name.
    - Still open: sorting "by name" uses displayName; mention it.
14. **"Job quét chạy khi nào?"** Answer with the schedule (BullMQ `upsertJobScheduler` every 60 s,
    24/7, only accounts with auto-scan on), the pacing (3/min, 50/day, 30 min pause on rate limit),
    and live prod facts. Read those from a DB query: last scan lookups, count still unscanned, ETA.
    The server runs UTC; convert times to VN (+7).

## Pitfalls
- ESM-only libs with broken `.d.ts` under `module: node16` (zca-js: `index.d.ts` re-exports `./dist` dir → "no exported member"). Don't fight types: `require('lib')` lazily inside the adapter with a hand-written minimal interface. Check runtime with `node -e "require('lib')"` (package has `exports.require` cjs build).
- Never log provider error messages (may echo phone numbers); keep error `name` + numeric code only.
- Cache logged-in client per account keyed by credential version (`credential.updatedAt`); forget on auth error/disconnect.
- Hermes terminal blocks foreground `docker compose up -d --wait`; run it with `background=true, notify_on_complete=true`, then `process wait`. Env exports don't persist across those; put vars inline on the same command.
- Don't edit user's `.env`; pass test keys inline (`INTEGRATION_SECRET_KEY=$(openssl rand -base64 32) docker compose up -d api worker`) and tell the user to persist it.
- Any later `docker compose up` that recreates api/worker without that inline var silently drops the
  key (accounts then fail with `secret_key_missing`). Snapshot it first from the running container
  (`docker inspect … .Config.Env | rg '^INTEGRATION_SECRET_KEY='` → umask-077 file) and source it before
  every recreate; check both api and worker still have it afterwards. Remind the user it belongs in `.env`.

## Verification
- Unit: crypto round-trip + wrong AAD/key/tamper fail; adapter error mapping with a fake module injected (`(p as any).mod = fake`).
- Integration (Testcontainers): connect via mock, secrets absent from responses, RBAC + cross-org 404, rate limit pauses only that account and no other account used, budget delays the 4th call, breaker + resume, account delete keeps history, contacts still editable.
- Docker e2e: real provider reaches QR stage (PNG decodes), QR expiry → `disconnected/qr_expired`, `rg -ci 'cookie|imei|qrImage|ciphertext'` on logs = 0.

## References
- `references/zca-js.md` — zca-js 2.2.0 API facts (login, findUser, errors, QR events).
- `references/status-profile-background-scan.md` — has-Zalo status, full profile storage, auto-scan
  cron, UI (status chips, profile card, scan toggle, avatar CSP), tests and e2e lessons.
- Frontend for these accounts (QR modal, status cards, lookup modal): see skill `web-ui-build-and-verify`.
