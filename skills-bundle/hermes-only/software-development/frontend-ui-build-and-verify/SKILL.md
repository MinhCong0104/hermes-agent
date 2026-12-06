---
name: frontend-ui-build-and-verify
description: Build a React/Vite/Tailwind SPA against an existing API (often following a design skill such as evon ui-ux), serve it via the project's nginx/Docker, and verify it for real — authenticated probe runs, Playwright click-through flows, dark mode, public tunnel. Use when scaffolding or redesigning an app UI, or when asked to verify/share a web UI.
---

# Frontend UI: build and verify

> Overlaps `web-ui-build-and-verify` (fuller: e2e script in repo, tunnel latency bug, provider-pick
> in flows). Load that one first; this file is kept until the curator merges them.

## When
- "dựng/design lại giao diện", new `apps/web`, UI on top of an existing NestJS/Express API.
- Asked to check a UI works, or to give a tunnel link to a running app.

## Workflow
1. **Lock the brief before coding, then honour every answer.** Write the confirmed choices
   (screens, language, accent color, dark mode yes/no, where it is served) into the todo list
   and re-read it before writing tokens/CSS. Failure seen: user answered "dark mode: có",
   agent stripped dark tokens anyway → had to rebuild tokens + toggle late. Never drop a
   confirmed requirement to save effort; if you think it should be cut, ask.
2. **Read the API first** (controllers, DTOs, response shape, real error `code`s, audit action
   names) and map UI strings to codes that actually exist — grep them, do not invent.
3. **Tokens:** copy the design skill's token file verbatim, change only the accent. Map status
   tones (neutral/success/warning/error/danger) to Tailwind theme colors and use those, never
   hard-coded `amber-50`/`red-600` — hard-coded tones break dark mode.
4. **Scaffold minimal:** one `ui.tsx` of primitives, `lib/api.ts` (fetch + CSRF header + error
   text map), pages per screen. No component library unless already chosen. Pin exact versions
   with `pnpm add --save-exact` inside the workspace package.
5. **Serve:** bake `dist` into the existing nginx image (multi-stage Dockerfile), `try_files
   $uri /index.html`, long cache for `/assets/`, `no-cache` for index, CSP header.
6. **Verify for real (all three):**
   - repo commands: typecheck, build, test (add one tiny assert self-check for non-trivial helpers);
   - design probe at several widths, light AND dark, with a logged-in session;
   - Playwright click-through of every main flow against the Docker build, not only the dev server.
   Fix what the probe/flows report, re-run, report remaining items honestly.

## Pitfalls (each cost a debugging round)
- **React error #301 / page crash:** `setState` called during render (e.g. "previous value"
  tracking with useState). Use `useRef` + `useEffect`.
- **Vite build `ENOENT ... data:image/svg+xml`:** Tailwind arbitrary `bg-[url(...)]` with a data
  URL is resolved by Vite as a file. Put data-URL backgrounds in a plain CSS class.
- **Tailwind `table` + `truncate` cells squeezed to 24px / horizontal scroll:** use
  `table-fixed` with explicit column widths.
- **Shared route component (`/x/new` and `/x/:id`) shows stale step after navigate:** local
  state survives the route change; make the URL param win over local state.
- **Mutation-then-query modals (QR login):** enable the poll query only after the start
  mutation succeeds; key it by `submittedAt` so "make new code" refetches.
- **Theme flash / CSP:** pre-paint theme script must be an external `/theme.js` (CSP
  `script-src 'self'` blocks inline). Key in localStorage, `.dark` on `<html>`.
- **nginx 403 on a public file in the image:** files copied from the build stage keep mode 600
  under a strict umask → `RUN chmod -R a+rX /usr/share/nginx/html`.
- **Hermes terminal refuses commands containing `vite`/`dev`** as "long-lived": run builds with
  `background=true, notify_on_complete=true`; run the dev server with `watch_patterns`.
- **Playwright test-script failures are not app failures:** strict-mode duplicates from
  earlier runs' data, `getByLabel('Tên')` matching the search box, a logout step killing the
  saved session for the next script. Scope locators to the dialog/section, use `.first()`
  on repeated-run data, re-login before each script.

## References
- `references/authenticated-probe-and-flows.md` — running evon `probe.mjs` behind login
  (storageState patch), Playwright login/flow/dark scripts, quick tunnel for sharing.
