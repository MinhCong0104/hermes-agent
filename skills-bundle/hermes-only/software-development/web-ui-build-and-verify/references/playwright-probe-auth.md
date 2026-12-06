# Playwright + evon probe on authenticated pages

probe.mjs (evon ui-ux skill, `scripts/probe.mjs`) has no login option. Don't edit the skill copy;
copy it to a temp dir and inject storageState:

```bash
mkdir -p /tmp/evon-probe && npm i --prefix /tmp/evon-probe playwright && npx --prefix /tmp/evon-probe playwright install chromium
cp <evon>/skills/ui-ux/scripts/probe.mjs /tmp/evon-probe/probe.mjs
sed -i 's/const context = await browser.newContext({/const context = await browser.newContext({ ...(process.env.PROBE_STATE ? { storageState: process.env.PROBE_STATE } : {}),/' /tmp/evon-probe/probe.mjs
PROBE_STATE=/tmp/evon-probe/state.json node /tmp/evon-probe/probe.mjs http://localhost:5173/contacts \
  --pw /tmp/evon-probe --widths 375,768,1280,1440 --out /tmp/evon-probe/out-contacts --dynamic-widths 1280
```
Read only the tail: `sed -n '/# Việc phải đối chiếu/,$p' report.txt`.

## login.mjs (also tests the login screen)
```js
import { createRequire } from 'node:module';
const { chromium } = createRequire('/tmp/evon-probe/')('playwright');
const [email, password] = process.argv.slice(2);
const b = await chromium.launch(); const page = await b.newPage();
await page.goto('http://localhost:5173/');
await page.getByLabel('Email').fill(email);
await page.getByLabel('Mật khẩu', { exact: true }).fill('wrong-password-123');
await page.getByRole('button', { name: 'Đăng nhập' }).click();
await page.getByText('Email hoặc mật khẩu chưa đúng.').waitFor();
await page.getByLabel('Mật khẩu', { exact: true }).fill(password);
await page.getByRole('button', { name: 'Đăng nhập' }).click();
await page.getByText('Contact đang dùng').waitFor();
await page.context().storageState({ path: '/tmp/evon-probe/state.json' });
await b.close();
```
Pass credentials from `.env` without printing them:
`E=$(rg -o '^SEED_ADMIN_EMAIL=(.*)' -r '$1' .env) P=$(rg -o '^SEED_ADMIN_PASSWORD=(.*)' -r '$1' .env) node login.mjs "$E" "$P"`

## Flow-script selector lessons
- Scope to the dialog: `page.getByRole('dialog').getByLabel('Tên', { exact: true })` (search input
  label also contains "Tên").
- Re-runs leave duplicate data (same names/file names): use unique suffixes (`Date.now()`), keep
  the created record's URL and `goto` it, or `.first()`; scope status text to its card
  (`page.locator('section', { has: page.getByRole('progressbar') })`).
- After filling a search box wait for the result count (`waitForFunction(... tbody tr ...)`)
  before clicking a row.
- Collect `pageerror` + console errors; an expected 409 from a deliberate duplicate test is fine.
- When a step times out, check server truth (DB/API) first to tell UI bug from script bug.
