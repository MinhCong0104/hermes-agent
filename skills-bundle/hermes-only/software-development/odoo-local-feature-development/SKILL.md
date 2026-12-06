---
name: odoo-local-feature-development
description: Pull a running (often legacy, e.g. Odoo 12) dockerized Odoo instance's code from a fleet server into a local dev env, then build and verify a new feature module on top of the existing business logic — code inventory, local docker-compose, tests with mocked external APIs, browser check, branch/commit, deploy notes. Use for "lấy code X về để phát triển", "viết hướng dẫn dev", or a requirement doc asking for a new screen/dashboard/wrapper on an existing Odoo.
---

# Odoo: pull instance to local + build a feature on existing logic

## 1. Locate and inventory the instance (read-only)
Full recipe lives in `odoo-docker-migration` → `references/pull-prod-code-to-local-dev.md` (gateway vhost →
LAN host, addons_path → repos, compare server SHA vs local, tar repos you can't clone, .98 SSH rate limit).
Key points:
- Root-owned repos under a non-root login: `dubious ownership`, and on git 2.34 neither
  `-c safe.directory='*'` nor the exact path fixed it. Don't fight it — read `.git/HEAD`, the ref file /
  `packed-refs`, and `.git/config` directly (mask tokens in the remote URL).
- `git merge-base --is-ancestor <server_sha> HEAD` locally → report undeployed local commits.
- Third-party repos you can't clone: `tar czf - --exclude='*.pyc' --exclude=__pycache__` over ssh; after extract
  `git checkout -- .` must leave 0 non-pyc changes (proves no hand edits on prod).

## 2. Local env (no source build)
Sibling dir `~/PyCharmMiscProject/odoo/<name>_env/` with `docker-compose.dev.yml` (official `odoo:<ver>` +
matching `postgres`), mounting the module repos at `/mnt/*`, an `odoo.dev.conf` (`workers=0`,
`max_cron_threads=0`, `list_db=True`), and a README (run, branch, `-u`, restore DB, deploy).
Template: `templates/docker-compose.dev.yml`.

**Pitfall — files written by the agent's write tool land mode 600.** The container's `odoo` user then can't
read them: `cat /etc/odoo/odoo.conf: Permission denied` (Odoo silently falls back to default addons_path —
check the `addons paths:` log line) or `PermissionError … __manifest__.py` at install. After writing or
patching any file in a mounted dir: `find <module> -type f -exec chmod 644 {} +; find <module> -type d -exec chmod 755 {} +`.

**Real DB locally**: restore, then IMMEDIATELY `UPDATE ir_cron SET active=false; UPDATE ir_mail_server SET
active=false;` before starting Odoo (SMS / mail / e-invoice to real customers otherwise). Say this to the user.

## 3. Building on existing business logic (requirement docs like "không viết lại logic")
1. Trace the real call chain in source first (button in view XML → method → provider method). Report a
   table: business step | existing method | eligibility domain. Take the eligibility domain from the
   button's `attrs` + the method's own checks, so the list matches what the button would accept.
2. New module only, depends on the existing one; no edits to the integration module.
3. Batch wrapper pattern (accounting / external API): **one record per RPC, sequential**; inside,
   `with cr.savepoint()` + `SELECT … FOR UPDATE NOWAIT` + re-check eligibility, call the existing method with
   `raise_error=True`, catch → `env.clear()` (savepoint rolls back DB, not ORM cache), log a per-record row
   (`<x>.batch.log`: record, number, success/failed, message). Sequential because invoice numbering and
   S-Invoice date order require it; per-RPC so each success commits and shows immediately, and a Stop button works.
4. Re-running an already-processed record must fail at the eligibility re-check without calling the API.
4b. **Wrap the path users ACTUALLY use, not the one the button suggests.** Count records per path on prod
   before choosing (mrpig since 01/10: 0 direct `issue_einvoices`, 2059 via `einvoice.merge`, 1-invoice
   merges included). "Equivalent" paths read different source fields: `issue_einvoices` sends the invoice's
   `inv_street` (empty on 170/255 queued invoices), the merge path reads the partner's `inv_address` →
   Viettel `BUYER_ADDRESS_REQUIRED_WHEN_TAXCODE` only via the new screen.
   "Chức năng mới lỗi, action cũ pass" ⇒ read the batch log message, then compare which field each path
   puts into the failing payload key (`buyerAddressLine`). Answer first line = record + exact field + why
   the old path differs. Fix = route single issue through the same flow (`process('vat')` →
   `process_merge([id])` per invoice), not a data patch. Test: blank the invoice field, set the partner
   field, assert the captured payload carries the partner value.
   Two `patch()` on two module paths of the same `requests.post` are one object — the later wins and
   `assert_not_called` on the other lies; assert on the captured payload instead.
Reference implementation (Odoo 12 client action, mobile-first cards, sticky action bar, tests):
`references/odoo12-invoice-batch-dashboard-mrpig.md`.
5. **Grouping variant (N records → 1 external doc, e.g. "gom nhiều HĐ của 1 khách → 1 HĐĐT"):** look for an
   existing merge model first (`rg -n "_name = '.*merge"`) and call its create + issue methods; unit of work =
   one group in one savepoint (lock all ids, re-check count, one-customer check), deterministic
   `transaction_uuid` (uuid5 over sorted ids) so a retry after rollback can't create a second external doc.
   **Before building, derive the grouping key from prod data, not the model**: read existing multi-record
   merges and check what their sources share. mrpig's "1 khách" was a legal entity spanning many unrelated
   store partners — `commercial_partner_id` was wrong. Ask the user which key before deploy.
   Offer: (1) group by the e-invoice buyer legal name, (2) give stores a parent company (data fix),
   (3) keep one-per-Odoo-customer and leave chains to the existing manual merge. mrpig user picked **3** —
   code stays on `commercial_partner_id`; tell accounting that chains (Tomita, Bác Tôm…) are still merged
   by hand first (already-merged invoices drop out of the dashboard list automatically).
   `references/mrpig-einvoice-merge-by-customer.md`.
   **Paged list + "group = 1 unit" ⇒ never cut a group across pages.** Sorting by the group key isn't enough:
   with `limit=20` the last group continues on page 2, and "Chọn tất cả" + run splits it into two external
   docs. Server-side: when the page is full, append the rest of the last group; client keeps
   `offset = records.length`. Small local demo data (1 page) hides this — after deploy, walk every page over
   RPC on prod data and report page sizes + groups spanning two pages (must be 0). If the check runs after
   deploy and finds the risk, report it as a blocker with fix / hide option / rollback before users touch it.
   **Prove a regression test bites**: neuter the fix (`sed 's/if cond/if False and cond/'`), the test must FAIL,
   restore, rerun all. An invariant that passes either way (e.g. "contiguous runs" over the concatenated
   list) is useless — assert the real failure (same group id in two consecutive pages).
   **QWeb2 (Odoo 12) can't parse object literals**: `t-esc="w.fmt({a: 1})"` → `Error evaluating template:
   SyntaxError: Unexpected token '['`, whole action crashes. Return a ready string from a JS helper. Load the
   page in Playwright with `page.on('pageerror')` after every template change — Python tests don't load QWeb.

## 4. Verify before reporting
- Install into a throwaway DB (`-d <x>_test -i account,l10n_vn,<module> --without-demo=all --stop-after-init`);
  warnings from pre-existing modules are not yours — say so.
- Tests with the external HTTP call patched (`unittest.mock.patch('<module path>.requests.post', side_effect=[ok, err, ok])`):
  success / per-record failure isolation / network error / no second call for an already-done record.
  Test data must satisfy existing business rules (e.g. invoice lines need a tax), or every case fails for
  the wrong reason — read the returned messages before "fixing" the wrapper.
- Seed demo data via `odoo shell < seed.py` and click through in the browser. For an external API, point the
  sandbox URL at a closed port (`http://127.0.0.1:9/`) so the real provider is never hit.
- Read DOM state via `browser_console` expression (card classes / error text) when screenshots can't be analysed.

### Odoo 12 client action notes (no OWL)
`AbstractAction.extend` + `core.action_registry.add(tag, …)`; QWeb in manifest `qweb`; JS/SCSS via
`inherit_id="web.assets_backend"`. Per-record RPC with `{shadow: true}` and `ev.preventDefault()` in the
failure handler (else one crash dialog per record). Debounce search + drop stale responses with a request
counter.

**Before calling anything a bug in existing code, match prod's installed module set.** A local throwaway DB
installed with only the obvious depends will miss modules prod has (mrpig: `to_legal_invoice_number` adds
`account.invoice.legal_number`). Missing it locally produced `'account.invoice' object has no attribute
'legal_number'`, which was wrongly reported as a vendor bug "also hitting the old UI". Check first:
- prod module list: last `GET /web/webclient/qweb?mods=` line in the configured logfile (split on `,`), or
  `ir_module_module where state='installed'`;
- grep the prod logfile for the exact error string — 0 hits = local-env artefact, not a prod bug.
Fix = add the module to your manifest `depends` (fails loudly at install elsewhere), not a workaround.
If you already reported it as a bug, say plainly the diagnosis was wrong. Viettel no. = `legal_number`
(full, e.g. `C26TAA0000001`); mrpig also stores the stripped number in `inv_number`.

## 5. Demo video ("quay video thao tác", "không ảnh hưởng dữ liệu")
Templates: `templates/mock_external_api.py`, `templates/record_demo.py`.
- Wrap everything in one re-runnable `record_demo.sh` in the env dir: drop/recreate a demo DB, seed, set the
  provider sandbox URL to `http://127.0.0.1:<port>/`, copy + start the mock INSIDE the Odoo container
  (`docker compose exec -d odoo python3 /tmp/mock.py`; kill old ones via `/proc/*/cmdline` — no pkill/kill
  binaries in the image, use `sh -c 'kill <pid>'`), then record. Mock fails request #N deterministically to
  show error + "Chạy lại". Restart the mock right before recording (probe requests consume the counter).
- After changing Python code, `docker compose restart odoo` BEFORE re-recording — `-u` via a separate
  `exec odoo … --stop-after-init` doesn't reload the running server, and the first re-record still showed
  old output. Check the log table/DB values match the new code before converting.
- Test data in a shared dev DB must use unique names (`TEST-IB/001`, `TEST-IB VAT 10`) — seed data with
  the same name hits unique constraints (`account_einvoice_template_name_unique`, `account_tax_name_company_uniq`).
- Don't `createdb -T` from a DB the running Odoo holds open ("being accessed by other users") — re-seed instead.
- Playwright mobile context 390×844, `is_mobile`, `has_touch`, `record_video_dir`. Close Odoo toasts
  (`.o_notification .o_close`) before tapping bottom-bar buttons — they intercept taps.
- Pick a `playwright==X` whose chromium already sits in `~/.cache/ms-playwright` (print
  `executable_path` + `os.path.exists`) instead of downloading.
- webm → mp4 with whatever H.264 encoder `ffmpeg -encoders` lists (libx264 / libopenh264),
  `scale=540:-2,fps=25 -movflags +faststart`; send via `MEDIA:`.
- Verify via DB counts (log table + target states) matching the script; say plainly if frames weren't
  visually reviewed. State: local demo DB only, mock API, nothing pushed.

### Tutorial video (\"video hướng dẫn có text, view desktop\")
Template: `templates/record_tutorial_desktop.py` (1440×900, Vietnamese caption bar, step badge, \"DỮ LIỆU DEMO\"
tag, red fake cursor that glides + pings on each click, outline highlight on the region being explained).
With voice-over use `scripts/record_overlay.js` (same overlay + caption counter) and `scripts/mux_audio.py`;
wrap DB reset + seed + mock + record + mux in one `record_desktop.sh` (~5 min, re-runnable).
- Overlay via `ctx.add_init_script` so it survives navigations; log in in a separate context and pass
  `storage_state` so the video starts on the app, not the login form.
- One `cap()` per action, ~3.5–4.5 s each; script = steps the end user takes (open app → tabs/cards → search/
  filter → select → run → read green/red → open record → only-errors → second tab → confirm dialog → retry → log).
- App switcher may be closed after login: click `.o_main_navbar a.full` (web_responsive's toggle; `.o_menu_toggle`
  doesn't exist there and times out) when `a.o_app` isn't visible, then `.o_app` `has_text=<app name>`.
- Seed must also set `vi_VN` (`base.language.install` + `--load-language=vi_VN` on `-i`), user `lang`/`tz`,
  and the prod company name with a "(DEMO)" suffix.
- Check overlay without vision: evaluate `#__cap` text + computed opacity + bounding box in a short Playwright
  probe before trusting the recording. Encode at native size `-b:v 1800k` (~6 MB for 2 min).

**Make the local demo look like prod before recording** — the user flagged \"chưa có web responsive như bản
thật\". Read prod's installed UI modules + user lang over RPC (`ir.module.module` state=installed ilike
web/theme/backend/responsive; `res.users.lang/tz`; `res.company.name`) and install the same ones into the demo
DB (mrpig: `web_responsive` + `enterprise_backend_theme`, `vi_VN`, company name, VND). Do this in the seed
step so the first video already matches.

**Voice-over (TTS):** send a ~4 s voice sample first (`MEDIA:` .ogg) and offer free gTTS vs a paid key
(OpenAI/ElevenLabs/FPT.AI) before rendering the full video. Free path that worked: gTTS
(`uv run --with gTTS`, `lang='vi'`, `atempo=1.15`, cache clips by md5 of text). If Edge-TTS
(vi-VN-HoaiMy/NamMinh) answers 403, don't loop on it.
- Pipeline: `say(html)` generates the clip FIRST (so its duration is known), sets the caption, records the
  start; `wait_say()` blocks until the clip would finish before the next click. Pad the wait to
  `dur * 1.12 + 0.6 s` — the Playwright video runs ~5 % longer than wall clock (page-load freezes), and with
  plain `dur` two clips overlapped.
- **Don't place audio by wall-clock timestamps — read the timing from the video itself.** Linear scaling
  (video length / script length) and caption-region change-detection both misplaced clips by 2–8 s. What
  worked: the overlay paints a 6-bit caption counter (six 10×4 px black/white cells, bottom-left) on every
  caption change; `mux_audio.py` decodes it per frame (`crop=60:4:0:ih-4,scale=6:1:flags=area`), takes the
  first frame of code k as clip k's start, `adelay`s + `amix`es the clips, and `drawbox`es the cells black.
  Result: 0 overlaps, warns on any. Scripts: `scripts/record_overlay.js`, `scripts/mux_audio.py`.
- Verify without listening: `volumedetect` (max well below 0 dB) + `silencedetect=n=-40dB:d=2` — silences
  must fall only between caption starts. Say plainly the video wasn't watched/heard.

## 6. Deploy when the SSH login lacks docker/sudo (\"2\" after push)
Copy only the new module, never `git pull` the root-owned repo: locally
`git archive <commit> <module> | gzip > /tmp/m.tgz`, then
`ssh host 'cd <addons repo> && test ! -e <module> && tar xzf - && chmod -R a+rX <module>' < /tmp/m.tgz`
(refuses to overwrite). No restart yet — prod unchanged. Installing needs `-i` in the container or admin
via Apps/RPC; ask with numbered options: admin account / user installs via Apps → Update Apps List /
`sudo usermod -aG docker <user>` / undo (delete dir). State the registry-reload blip (install off-peak) and
rollback (delete dir before install; uninstall after — only the new log table is lost).
Before copying, confirm the prod core matches what the module uses (same `version_info`, e.g. `t-elif` in
`qweb2.js`, `abstract_action.js` present).
If the user answers "em tự tạo dưới db 1 tài khoản admin" (no admin password known, DB creds in the
instance conf): create a dedicated admin login straight in PG, copying uid 2's groups/companies, then
install via RPC (`button_immediate_install` after `update_list`) with that login —
`odoo-data-ops` → `references/create-admin-user-via-sql.md`. Report the login + footprint.
**A module dir copied in after the server started needs ONE container restart, even after a clean RPC install.**
Odoo 12 builds its static/QWeb module list at boot: install returns `installed`, menus/actions/tables exist,
JS+SCSS load (they ride the assets bundle) — but opening the client action throws
`QWeb2: Template 'X.Main' not found`. Plan the restart into the deploy menu up front (state the 5–30 s blip);
don't promise "chỉ mở dashboard kiểm" without it. Locally it never shows because the dev container was restarted.
Restart over a flaky gateway (`.98` answers `Exceeded MaxStartups` in bursts — probe the banner with
`exec 3<>/dev/tcp/<ip>/22; head -c 20 <&3`) with a retry loop whose remote command is guarded so a retry
can't restart twice: skip if `docker inspect -f '{{.State.StartedAt}}'` is < 600 s old; then poll
`curl :<port>/web/login` = 200 and print `docker ps` status as the success marker the loop greps for.
"Đã cấp quyền sudo" may really mean docker group: check `id` (`999(docker)`) — `sudo -n` still failing is fine.
New groups apply only to new SSH sessions. After restart the browser session is gone — log in again.
Before telling users to bulk-issue e-invoices on prod, count eligible records by date: a backlog from months
ago (mrpig: 247 open invoices back to 01/2026) issued today gets today's issue date → tax-filing impact;
tell the user to check with accounting first.

**Follow-up edits to an already-installed module (\"tạo menu ngoài để access nhanh\").** Top-level app =
`<menuitem>` with NO `parent` + `web_icon="<module>,static/description/icon.png"` + `groups`; submenus point
at the actions (first child = the screen to open). Copy an existing sibling in the same repo
(`rg -n web_icon --glob '*.xml'` → mrpig `mr_pig_product` \"Tổng hợp đơn hàng\") rather than inventing.
Icon: write an SVG, `magick -background none icon.svg -resize 256x256 icon.png`, delete the SVG.
Re-running `-u` locally clears the old parent (convert.py sets `parent_id=False` when the attr is absent) —
verify with `env.ref(...).parent_id` + top-level menu order. Deploy only the changed files:
`git archive HEAD <mod>/views/x.xml <mod>/static/description/icon.png | gzip` → ssh `cp` the old xml to
`/tmp/*.bak` → `tar xzf -`. Don't `chmod -R` the module afterwards: container-created root-owned
`__pycache__` makes it exit non-zero and the retry loop keeps re-running a deploy that already landed —
check by md5 of the file instead. XML/static-only change ⇒ `button_immediate_upgrade` over RPC (~4 s),
**no container restart** (the module is already in the boot-time static list). **Python change ⇒ restart
first, then upgrade** (Odoo 12 doesn't reload code; new fields need the new class loaded): back up the
module (`tar czf ~/<mod>.bak-<ts>.tgz --exclude=__pycache__`), extract over it (filter `Cannot utime|Cannot
change mode` noise from root-owned pyc), md5 check vs local, guarded restart, `button_immediate_upgrade`,
check the new field exists (`ir.model.fields`) and nothing was processed (log rows / external-doc count
unchanged). Verify in the browser: the
`a.o_app` with the name, `img.naturalWidth`, then click it and read `.o_menu_brand` + the dashboard
counts. Users must F5 to see the new icon.

"Cấp SSL / sửa longpolling trước" mid-deploy is a gateway task: `nginx-reverse-proxy` (".98 fleet: <app>
thuộc server nào" pitfall) — do it, then return to the install menu.

## 7. Report shape (this user)
Reuse table → what was added → verification table → **bugs found in existing code, separately** (with
the exact file/line and that it also affects the old UI — only after the prod-module-set + prod-log check in
§4; otherwise call it "seen locally, unconfirmed on prod") → numbered menu (fix that bug / push for review +
deploy / dump real DB to test). Never push or deploy without the digit. "Quay video" = §5, never push.
