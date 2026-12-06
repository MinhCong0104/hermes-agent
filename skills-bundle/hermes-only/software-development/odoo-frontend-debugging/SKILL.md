---
name: odoo-frontend-debugging
description: "Trace and fix Odoo 16-19 web client (OWL) errors such as Invalid props / unknown key, missing props, undefined template values, record-specific crashes from stale selection values, AccessError on form open (multi-company rule via a computed x2many), and custom views that break after a version change. Also covers g10-qms dev work: triaging WMS Issuelist sheet rows into a verified spec, and shipping fixes as dev + production MRs with container-run tests. Covers locating the offending addon across the local repos, diffing against the core component's static props, the right fix pattern, and deployment (update the module, then hard-reload to bust the asset cache)."
---

# Odoo frontend (OWL) error debugging

## When
- A user pastes an OWL error such as `Error: Invalid props for component 'Layout': unknown key
  'searchBarToggler'`, `Missing props`, or `Cannot read properties of undefined` thrown from a
  custom view, controller, or widget.
- Often there is no URL or site name. Do not ask first: the code search below usually identifies
  the module.

## Steps
1. **Find the source by grepping every local repo**:
   `search_files(pattern="<key>", path="~/PyCharmMiscProject/odoo")`.
   Look for the call site that passes the key **as a prop on the named component**, not just any
   use of the key. In this case `<Layout … searchBarToggler=…>` appeared in exactly one file,
   `g10-qms/g10_report_engine`. Every other hit used `<SearchBar toggler=…>`, which is correct.
2. **Read the core contract** in the matching Odoo checkout (`odoo18/addons/web/static/src/...`):
   `grep -n -A8 'static props' <core component>.js`. Odoo 18 `Layout` accepts only
   `className`, `display`, and `slots`.
3. **Copy the pattern from a working sibling view** in the same repos (`dashboard_view2`,
   `web_grid`, `web_map`) instead of inventing one. The standard Odoo 18 search-bar toggler
   pattern is:
   ```js
   this.searchBarToggler = useSearchBarToggler();   // returns {state, component, props}
   ```
   ```xml
   <Layout display="props.display">
     <t t-set-slot="layout-actions"><SearchBar toggler="searchBarToggler"/></t>
     <t t-set-slot="control-panel-navigation-additional">
       <t t-component="searchBarToggler.component" t-props="searchBarToggler.props"/>
     </t>
   ```
4. **Look for a second, paired bug.** Code that passes a bad prop usually also misreads the hook.
   Here `useSearchBarToggler().searchBarToggler` evaluated to `undefined`. Fixing only the
   template would have swapped one error for another.
5. **Check `git status` / `git diff` before patching.** Someone may have already half-fixed it in
   the working tree. Here the template was fixed and the JS was not. Patch only what is missing,
   and say which part was already there.
6. **Verify locally.** Parse the XML with `python3 -c "import xml.dom.minidom as m; m.parse(...)"`
   and run `node --check` on the JS. Neither proves the UI renders, so say that it was not tested
   in a browser.
7. **Deploy.** Run `-u <module>` on the target DB, then do a hard reload (Ctrl+Shift+R), or clear
   the asset bundles if the old bundle is still served. Ask for the host/DB if it is not known.
   Do not commit or deploy without the user's go-ahead.

## Record-specific crash: `Cannot read properties of undefined (reading '1')` in `SelectionField`
User reports "số/bản ghi X báo lỗi giao diện" (only some records). Cause: a stored selection column
holds a value that was later **removed from the selection list in code** (no data migration), and the
OWL `SelectionField` crashes looking up its label.
1. Reproduce: log in with the account the user gave, open the record, read the error dialog's
   technical detail (`browser_console` expression clicking "Xem thông tin kỹ thuật" then reading
   `.o_error_dialog pre`). If an in-page RPC call is refused, go straight to SQL.
2. Find the bad field in SQL (no Odoo shell needed): loop `ir_model_fields` where `ttype='selection'
   and store` for the model, and test each distinct value against `ir_model_fields_selection`.
   Values with `allowed=<NULL>` are dynamic/related selections (no rows in that table) — ignore them;
   the real culprit has a non-empty allowed list that excludes the value.
3. Count blast radius: `select <field>, count(*) from <table> where <field> not in (allowed) group by 1`.
4. `git log -S"<value>"` on the addon names the commit that removed it.
Fix menu: (1) re-add the values to the selection (marked deprecated, no automation) + deploy/restart,
(2) remap data to a live value (immediate, loses info — ask for the mapping), (3) both.

## Opening a form raises AccessError (multi-company "top-secret records")
User says "user X mở phiếu báo không có quyền truy cập <model>". Usually the ACL is fine and a
**non-stored computed x2many on the form** points at records from another company.
1. Log in as that user through `/web/login` with `requests` (CSRF from the form), then call
   `/web/dataset/call_kw`. Run `get_views` for the form, then `web_read` **one field at a time**.
   The single field that errors is the culprit. Also check `ir.model.access.check(model,'read')`
   (True means a record rule blocks it, not the ACL). Probe the comodel's company through a domain
   on a readable model, e.g. `search_count([('pkg_field.company_id','=',c)])`.
2. Mechanism: an x2many `convert_to_record` (`odoo/fields.py`, around line 4466) filters on
   `active` when the comodel has that field (`g10_stock` adds `active` to `stock.quant.package`).
   So it reads every co-record and the multi-company rule fires.
   - The compute itself passes. `mapped()` only fills the cache; the error fires when the value is
     read back.
   - Even an `invisible="1"` field triggers it, because it is still in the `web_read` spec.
   - Python reads trigger it too, including `picking.x2many_field.ids`.
   - Walking a Many2one is safe: `lines.m2o_field.ids` builds a recordset from ids already stored
     on the line, with no `active` filter and no co-record read.
   - When the user asks "tại sao", answer with this read path and cite the line in `fields.py`.
     Then list sibling x2many fields to the same comodel as candidates for the same bug.
3. Fix at the root, without `sudo` and without loosening the rule. Drop the helper field and its
   view node, and have consumers take plain ids (`lines.pkg_field.ids` reads no co-record fields).
   Grep every usage first.
4. **Verify by opening the form in a browser as a user with the same groups.** The user rejects
   shell-only `web_read` checks. Recipe: `references/form-access-error-browser-verify.md`.
5. **Ship it as MRs** when the user says "tạo MR" / "hot fix vào production". The g10-qms flow
   (fork `origin`, upstream `may10/odoo-qms`, `glab`) is in `references/g10-qms-mr-hotfix.md`.
   Run the module tests on the pushed ref, on both the dev and production bases, with
   `scripts/run_g10_tests.sh <ref> <tags> [full]`. It runs in a throwaway container. Run it in the
   background, because it takes about 10 min. The same flow applies to backend fixes, e.g.
   the doubled-stock package bug in `odoo-data-ops`.

## g10-qms issue-sheet rows ("check cho anh issue line N")
The rows are new-feature specs from the WMS Issuelist Google Sheet. Model and field names in them are
often wrong; for example `mrp.product.material` is really `mrp.production.material`, and
`mrp.stock.request` is really `stock.request`.
1. Read the header and the row with `gws`, and fetch the prnt.sc image.
2. Verify every name against the repo and prod.
3. Reply with a spec-vs-reality table, numbered questions, and a default for each question.
4. Don't code until the reporter answers the questions that change the design. Example: whether to
   create `stock.move` or `stock.move.line`, and where the quantity comes from. Do one row per MR,
   and don't open a branch for a row whose questions are still open.
   **Exception: "tiếp issue line N" with the questions unanswered means "go, use your defaults".**
   Build the literal spec with the simplest defaults (no extra filters/guards), and list each default
   in the report as "muốn đổi thì báo". Row 357 → MR !1724 went this way.
5. Once answered, ship it as a `[ADD]:` MR to `dev`, placed in the module that defines the model
   the feature reads. Add tests. Verify with `MODULE=<addon> scripts/run_g10_tests.sh`.
   **Gate the button by `picking_type_code`, not by a new boolean flag.** The user replaced the
   `is_outgoing_production` flag from !1723 with `picking_type_code in ('mrp_operation','internal')`
   (MR !1726), so nothing has to be ticked after deploy. Mirror the condition in the Python method
   (`UserError` on other codes), since `invisible` only hides the button. Before adopting a code the
   user names, check it on prod: XSX types are `internal`; `mrp_operation` is only the 12 "Sản xuất"
   (MO) types, with zero pickings. If the named code matches none of the records the user means, ask
   with numbered options (the answer here was "mrp_operation hoặc internal").
   If the feature MR is already merged, put the change in a new MR from a fresh `upstream/dev`.
   **Removing a field + its view breaks upgrade of dependent modules.** After !1726 dropped
   `is_outgoing_production` and the view showing it, `-u` failed with `ParseError ... Field
   "is_outgoing_production" does not exist` raised in `g10_miti_synchronization`'s
   `stock.picking.type` view. Odoo only removes a view missing from data at `_process_end`, after
   every module loads. Before that, a dependent module re-validates the inherited form, which still
   includes the stale view. Fix (MR !1727): put `<delete model="ir.ui.view" id="<old_view_xmlid>"/>`
   at the top of the module's view XML. A missing id only logs a warning, so fresh installs are fine.
   Verify by upgrading the module **together with its dependents**
   (`scripts/verify_g10_upgrade.sh <base> <new> g10_veston_production,g10_miti_synchronization ...`),
   and reproduce the error on the broken ref first. A single-module `-u` misses this.
   **Keep the MR minimal: code + view + tests + the manifest `data` line.** The user removed both
   extras from MR !1723:
   - **No `i18n/*.po` / `.pot` edits** ("bỏ dịch file po, pot ở MR đi"). Translation is done
     outside the MR (repo has `.weblate`). Say the UI shows English until translated.
   - **No `post-migrate.py` / version bump just to set a flag on existing records** ("bỏ đi em").
     Instead, write a manual post-deploy step in the MR description (which records to tick, where).
     If you think a migration is warranted, explain why and ask first; don't add it by default.
6. **Translations go through Weblate, never `.po`/`.pot` edits in the repo** ("dùng skill weblate
   để dịch các text vừa thêm"). Hermes has no `weblate` skill; the user means the Claude Code skill
   `~/.claude/skills/weblate-translation/SKILL.md`. Read it with `read_file` and follow it. The g10-qms
   round trip (slugs, exact-match edit, the push that never lands, how to prove the text reached
   GitLab) is in `references/g10-qms-weblate-translation.md`.
   Background, for reading a local DB: Odoo 18 drops vi.po entries missing from `<module>.pot`, and
   code strings need a `#. odoo-python` comment line. Confirm the Vietnamese text in the DB or a
   screenshot, not with `msgfmt`.
6a. **One-off `<delete>` tags are temporary.** When the user asks to remove one (here the
   `<delete>` from !1727), first ask whether every environment (dev, staging, prod) has already
   upgraded past the MR that added it; any env that hasn't would hit the original ParseError again.
   Remove it in a new MR from `upstream/dev`. Verify a 3-step chain: install the base, `-u` to the
   ref with the delete, `-u` to the new ref. Then grep the last log for
   `Skipping deletion for missing XML ID`; the count must be 0. Also run a fresh install and the
   module tests (MR !1729).
6b. **Reverting one change in a file: edit the line, don't `git checkout <base> -- <file>`.** Restoring
   `__manifest__.py` to the base to drop a version bump also dropped the new `views/...xml` entry,
   which needed a follow-up commit. Check `git diff <base> -- <file>` after any revert.
7. When asked "chạy và chụp ảnh", follow the Playwright screenshot recipe in
   `references/form-access-error-browser-verify.md`, and save the shots under `~/Pictures/<topic>/`.
8. **"thêm tính năng X của <model> qua cho <model hybrid/veston>"**: this is a port between parallel
   production-line models, not a new design. Port only the missing pieces.
   - Map field shapes first. Hybrid uses `size_ids` and `marker_sample`, and its qty/norm fields are
     computed.
   - Load the wizard XML before the list view that references its action.
   - Give access to the groups that already edit the target model.
   - Recipe and checklist: `references/g10-qms-port-feature-across-lines.md` (MR !1733).

9. **"Cột X trên list view không hiển thị dữ liệu"**: read the column's view attributes before
   blaming data. On a list, a field-level `invisible="picking_type_code != 'incoming'"` is evaluated
   **per row**, so the header still shows while every cell is blank on other types (row 359: the
   "Mã hàng" column was hidden on all internal rows). Use `column_invisible` for header-level hiding.
   Then check the data the user wants instead: if the requested field is empty on prod for every
   record (`style_ids` needs `mrp_production_ids`, which no picking had), propose a fallback field
   rather than a straight switch. If an earlier triage reply missed the cause, say so in the report.
10. **Two rows touching the same files** (`stock_picking.py`, the picking view, `tests/__init__.py`):
   one branch + MR per row, each from `upstream/dev`. Test both refs in one background command
   (`run_g10_tests.sh <ref1> ...; run_g10_tests.sh <ref2> ...`), and warn that the second MR may need
   a rebase after the first merges.
11. **"gộp mr" is ambiguous** (merge vs combine). List the open MRs and ask with numbered choices.
   **"gộp chung N issue vào 1 MR"** means combine: cherry-pick the commits onto a new branch from
   `upstream/dev`, resolve the union conflicts, run the full suite, open one MR, then close the old
   ones with a "Superseded by" note (!1740/!1741/!1743 → !1744). `doanvh` cannot merge into `dev`
   (Maintainers only), so wait for CI to reach `success`, then hand the merge to the user. Steps:
   `references/g10-qms-mr-hotfix.md`.

Recipe, the confirmed "Lấy dữ liệu sản xuất" flow and the shipped pattern (MR !1723), plus
rows 358/359 (MRs !1740/!1741): `references/g10-qms-issue-spec-triage.md`.

## Stored field stuck in a wrong state ("xoá hết X mà field Y vẫn True")
When the user says "toàn bộ trường hợp, dùng orca-cli debug trình duyệt, chưa gỡ prod":
1. Read the core compute (deps, inverse). Then measure prod read-only: count stuck rows and compare
   `create_date`/`write_date` of picking, moves and lines. Equal stamps = one write, nothing deleted
   later, so the user's deletion theory is likely not the cause; look at how the records were created.
2. Shell matrix in a throwaway DB (rollback), then a labelled UI matrix, one case per user path,
   reading the DB after each case. Load `orca-cli` (`orca-ide` on Linux) for the browser; run the long
   matrix with Playwright when it is scripted.
3. Report a table "thao tác → kết quả", then the path that does reproduce it with the prod evidence,
   the business impact, and numbered fix options (client side / server guard / both). No prod writes
   until approved.
4. On "2" (server guard): fix in the g10 module's `create()`, add a test, and prove it with
   **base + new test = FAIL, fix = PASS**. A temp worktree branch gives `run_g10_tests.sh` a ref for
   the base run; recipe in the reference. Leave cleanup of rows already stuck on prod for a separate,
   approved step (MR !1743).
Setup, Odoo-form Playwright pitfalls, and the `stock.move.picked` finding (moves created with
`picked=True` for rolls held by another picking): `references/g10-qms-ui-repro-all-cases.md`.

## Building a new web-client feature on a legacy (Odoo 12) tenant
See skill `odoo-local-feature-development` (pull code, local env, batch wrapper, demo video, deploy).

## Reporting (user preference, from the `odoo/CLAUDE.md` rule)
- Make the first sentence the cause, tied to the screen or module the user hit: "Lỗi ở màn
  <screen> (module X): template truyền prop Y vào Z, mà Z chỉ nhận …". Follow it with a short
  diff, then a numbered list of remaining steps (commit, deploy).
- Do not open with a list of possible causes.
