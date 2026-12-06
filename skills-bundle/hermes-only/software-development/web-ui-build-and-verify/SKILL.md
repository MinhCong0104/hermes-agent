---
name: web-ui-build-and-verify
description: "Build an admin/CRUD web frontend (React + Vite + TS + Tailwind v4 + TanStack Query) on top of an existing API, following a design skill (evon ui-ux tokens/recipes), then verify it for real: Playwright click-through flows, evon probe.mjs on logged-in pages (light + dark), Docker nginx static image. Use when asked to 'dựng/design giao diện', add apps/web, or check a UI."
version: 1.0.0
metadata:
  hermes:
    tags: [frontend, react, vite, tailwind, ui-ux, playwright, probe, dark-mode, nginx, docker]
---

# Web UI build + verify

## User stance (doan)
- The brief answers the user confirmed are binding. Re-read them before scaffolding tokens.
  (Pitfall hit: user said "3 có" = dark mode yes; agent stripped the dark block from tokens and had
  to redo it. Never silently drop a confirmed requirement; if one seems costly, ask.)
- "bỏ wireframe" = build directly. Vietnamese UI, prose labels, no jargon (no model/field names).
- Verify by real runs (flows + probe), report as a short numbered list; say what could not be
  checked (e.g. no vision model → user must eyeball screenshots; give the paths).

## Build steps
1. Read API controllers/services for exact routes, response shapes, error codes (`rg "code: '"`,
   audit `action:` strings). Map known codes to Vietnamese text in one `errorText()`; never invent codes.
2. Scaffold `apps/web` in the pnpm workspace: `pnpm add --save-exact` (deps + devDeps). Vite dev
   proxy `/api` → the compose nginx so cookies stay same-origin.
3. Tokens: copy the design skill's `tokens.css` verbatim (keep its `.dark` block +
   `@custom-variant dark`), change only the brand vars (light AND dark `--primary*`, `--ring-focus`).
   Map status tokens (`--success/-bg`, `--warning/-bg`, `--error*`, `--danger*`, `--neutral*`) into
   `@theme` as `--color-*` so badges/banners follow dark mode. No hardcoded `bg-amber-50` etc.
4. Dark mode: `lib/theme.ts` hook (light/dark/system, localStorage) + `public/theme.js` loaded in
   `<body>` before root to apply `.dark` pre-paint. Must be an external file if CSP has no
   `'unsafe-inline'` for scripts. Toggle = segmented control in the account menu.
5. One `ui.tsx` with the recipes actually used (Button variants, Field, SearchInput, Badge, Card
   flush/normal, Modal, BoxedTabs, Pagination, Banner, EmptyLine/ErrorLine, Select). Delete unused
   primitives before finishing.
6. Auth: `api()` wrapper adds `x-csrf-token` on non-GET, dispatches an event on 401 → `useMe`
   sets `['me']` to null → login screen. Permissions only hide UI; API enforces.
7. Long-running server state (QR login, import progress, lookups): `refetchInterval` as a function
   of current data status; stop polling at terminal states.

## Pitfalls
- Tailwind v4 + Vite: arbitrary classes with `url("data:...")` break the build (vite:css tries to
  resolve it as a file). Put data-URL glyphs (select arrow) in a plain CSS class.
- React #301 (too many re-renders): no `setState` during render to "detect transitions"; use
  `useRef` + `useEffect`.
- One component for `/x/new` and `/x/:id`: when `id` is present it must win over leftover local
  state, else after `navigate()` the old step keeps rendering.
- Modal that starts a server action on open (QR connect): reset mutation on open, enable the poll
  query only after `start.isSuccess` (or when resuming an already-pending state); key the query by
  `start.submittedAt` so "Tạo mã mới" refetches.
- Table rows: one real `<Link>` with `after:absolute after:inset-0` on a `relative` row, not
  `onClick` navigate. `table-fixed` + explicit widths, or tag/text columns collapse to 24px.
- Docker static image: `COPY --from=build dist` keeps the builder's mode (600 under strict umask)
  → nginx 403. Add `RUN chmod -R a+rX /usr/share/nginx/html`.
- Hermes terminal refuses foreground commands that look like servers (strings `vite`, `dev`,
  `docker compose up`). Run them with `background=true` + `notify_on_complete` (or
  `watch_patterns: ["ready in"]` for the dev server) and read logs from a file.
- "Refresh X when the async job finishes" must not depend on observing the pending state: over a
  slow link (tunnel) the worker finishes before the first poll, the pending→done transition is never
  seen, and the derived data (e.g. linked Zalo uid) never refreshes. Key the effect on the id of the
  newest finished item instead (`useRef` holding last seen id; skip the very first render).
- Flow scripts that create provider accounts must wait for the providers request and explicitly pick
  the mock provider; when a real provider (zca) is enabled it is the default and the script starts a
  real login nobody scans. Clean up stray real-provider test accounts afterwards.
- Desktop shells that render the sidebar twice (fixed + hidden drawer) make account-menu locators
  ambiguous: use `:visible`.
- Checkbox whose state is saved through the API (`checked={server value}`): Playwright `check()` /
  `uncheck()` fail ("did not change its state") because the box only flips when the request returns.
  Click, then poll `isChecked()` until it matches. In the component, show the pending value
  (`checked={m.isPending ? m.variables : server}`).
- A setting the user can turn ON must stay visible and switchable OFF in every state the object can
  fall into (e.g. account dropped to "needs re-login" while auto-scan is on). e2e cleanup caught this.
- e2e steps that turn on something persistent (background job, scan) turn it off in `finally`,
  wrapped in its own catch that only logs, so cleanup never masks the real failure; wait for the async
  list to render before locating the toggle. Double-check in the DB afterwards that nothing stayed on.
- Background jobs that choose their own work (cron picks the oldest pending rows) on a shared dev DB:
  don't create one record and wait for it; read back what the job processed since the step started
  and assert on that record.
- Prod browser walk after deploy: the login page has its own `h1`, so "wait for any h1" moves on before
  login finishes and every page shows the login form. Wait for the login heading to *detach*. The
  password label also matches the show-password button, so use `getByLabel('Mật khẩu', { exact: true })`.
- Copy in a stepper reads as status: a step named "Đang chạy" made the user think an upload was
  running. Name steps after the outcome ("Kết quả"), not a live state.
- Showing a name derived from external data (e.g. the Zalo name) over a user-typed one: render
  derived → typed → fallback, and show the typed name as a muted second line when it differs, so
  nothing the team entered disappears from view.

## Verify (in order)
1. `pnpm run typecheck && pnpm run build && pnpm run test` (web gets one small assert self-check,
   e.g. formatters, run with `node --experimental-strip-types`; needs `allowImportingTsExtensions`).
2. Seed edge-case data via API (very long name, several phones, no name, tags).
3. Playwright flows script covering every screen's main action + an error path — see
   `references/playwright-probe-auth.md`. Run against dev (:5173) and the Docker build (:8080).
   Logout step invalidates the saved session: re-login before any later script.
4. evon `probe.mjs` on logged-in pages at 375,768,1280,1440, then `--dark --quick`. Triage every
   "Hỏng" item: fix or state why it stays.
5. Promote the flow script into the repo (`scripts/e2e.mjs`): Playwright from `PLAYWRIGHT_DIR`
   outside the workspace (no heavy dep), creds via `E2E_EMAIL/E2E_PASSWORD`, unique run id in all
   created data, step runner that screenshots on failure and exits 1, unexpected console errors fail
   the run. Run it against localhost AND the public tunnel — the tunnel's latency exposed a real bug.
6. Sharing: `cloudflared tunnel --url http://localhost:8080` (background + watch for
   `trycloudflare.com`), then verify through the URL (pages, API, a UI login). Warn: link is public,
   seed admin password, Swagger if enabled, link dies with the process.

Production hardening (backups, metrics, route-sweep security test): skill
`dockerized-app-production-readiness`.

## References
- `references/playwright-probe-auth.md` — login.mjs, probe storageState injection, flow-script selector lessons.
- `references/import-template-download.md` — "tải file Excel mẫu" for an import wizard: generated
  xlsx whose headers auto-map, Text phone columns, help sheet, route-before-`:id`, round-trip test.
