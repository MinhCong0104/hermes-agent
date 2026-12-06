# Authenticated probe, Playwright flows, tunnel

## evon ui-ux probe behind a login
`probe.mjs` (in `~/.claude/plugins/cache/evondevkit/evon/<ver>/skills/ui-ux/scripts/`) has no
auth option. Do not edit the plugin; copy and patch:

```bash
mkdir -p /tmp/evon-probe && npm i --prefix /tmp/evon-probe playwright && npx --prefix /tmp/evon-probe playwright install chromium
cp $SKILL/scripts/probe.mjs /tmp/evon-probe/probe.mjs
sed -i 's/const context = await browser.newContext({/const context = await browser.newContext({ ...(process.env.PROBE_STATE ? { storageState: process.env.PROBE_STATE } : {}),/' /tmp/evon-probe/probe.mjs
PROBE_STATE=/tmp/evon-probe/state.json node /tmp/evon-probe/probe.mjs http://localhost:5173/contacts \
  --pw /tmp/evon-probe --widths 375,768,1280,1440 --out /tmp/evon-probe/out-contacts [--quick] [--dark] [--dynamic-widths 1280]
```
Read only the tail section "# Việc phải đối chiếu" for the actionable list.

## Login script (also tests the login screen)
Fill email + wrong password → assert error text → correct password → wait for a dashboard
string → `context.storageState({ path })`. Read credentials from `.env` in the shell
(`rg -o '^SEED_ADMIN_EMAIL=(.*)' -r '$1' .env`), never print them.

## Flow script shape
One script, one `✓ step` line per business flow; collect `pageerror` + console errors and
print at the end (expected 4xx from a deliberate negative test is fine — say so).
Run against dev (:5173) and again against the Docker build (:8080). Re-login first: a
logout step at the end invalidates the stored session.

## Vision unavailable
If image analysis is not configured, rely on probe measurements + DOM checks (scrollWidth vs
clientWidth, overflowing elements list) and tell the user where screenshots are so they can look.

## Sharing a running app
`cloudflared tunnel --no-autoupdate --url http://localhost:8080` (background, watch
`trycloudflare.com`); read the URL from the log, then verify `/`, a static file and the API
health endpoint through it with curl, and run the login script against the tunnel URL.
Warn the user: public URL, seed password, dev data, quick tunnel has no uptime guarantee and
changes on restart.
