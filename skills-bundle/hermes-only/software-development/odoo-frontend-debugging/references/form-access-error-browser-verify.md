# Verify a form access fix in a real browser (local throwaway Odoo)

The user's rule: the fix counts as checked only after the form is opened in a browser. Show both
sides: the original code reproduces the error, the fixed code does not.

## Setup (g10-qms example)
- Postgres: the `barett-local-db` container on network `barett-local`. Get the password with
  `docker exec barett-local-db printenv POSTGRES_PASSWORD`.
- Odoo runtime: the `odoo-odoo:18` image (Python 3.12). Run it as root and pip-install the external
  dependencies first:
  `packaging py3o.template==0.10.0 py3o.formats==0.3 xlsx2html==0.4.4 unidecode pandas pyodbc PyJWT docutils`
  (`rg external_dependencies` across the manifests lists what is required).
- Mount the addons read-only: `-v $PWD:/mnt/g10:ro,z`.
- Addons path: `/usr/lib/python3/dist-packages/odoo/addons,/mnt/g10`.

## Steps
1. Install into a throwaway DB: `odoo ... -d hermes_verify_X -i <module> --without-demo=all --stop-after-init`.
2. Seed the data with `odoo shell < script.py`, then `env.cr.commit()`.
   - Package `company_id` is computed from its quants. Force another company with SQL:
     `UPDATE stock_quant_package SET company_id=...`.
   - Give the test user **the exact groups of the real user**: read `res.groups.full_name` for the
     prod user's `groups_id` over RPC, then match by `full_name`. With only a minimal set of groups,
     other ACL errors appear first (for example `stock.picking.service.conversion` needs WMS
     Warehouse Staff).
   - If the record type hides tabs (`show_operations`), set it to match prod.
3. Run the server: `docker run -d --name hermes-verify-odoo -p 127.0.0.1:18999:8069 ... -u <module>`.
   After changing groups from a shell, run `docker restart` to clear the cached rights.
4. Compare the original and fixed code: `git stash -q -- <module>` then `docker restart` (the
   startup command includes `-u`), test, then `git stash pop` then restart again.
5. Browser: log in on `/web/login` with `browser_type` and `browser_click`. Running JS that fills
   the form is blocked. Open `/odoo/<action>/<id>` and read the result with `browser_console`
   (delay about 4 s): `.modal-dialog` innerText, whether `.o_form_view` exists, the notebook tabs,
   and the `.o_data_row` lines. Then run `browser_console` with no expression to collect JS errors.
6. Clean up: remove the container, `dropdb`, and delete the `/tmp/hermes-verify-*` files.

## Screenshots of a new feature ("chạy và chụp ảnh show kết quả")
Same throwaway setup, but drive it with Playwright, and **save the PNGs under `~/Pictures/<topic>/`**
(not `/tmp`, which gets cleaned). Return them as `MEDIA:<path>` lines. If no vision tool is
configured, say so and describe each shot from the page text you captured.
- **Start the container idle and run Odoo inside it with `docker exec`:**
  `docker run -d … --entrypoint sh odoo-odoo:18 -c "<deps>; touch /tmp/deps_ok; sleep infinity"`.
  Then `-i <module> --load-language=vi_VN`, seed with `odoo shell`, and start the HTTP server as a
  `docker exec` background process. To restart (needed after any group change, because rights are
  cached), `kill -9` the `odoo --db_host` pids inside the container and start it again.
- **Playwright with an already-cached Chromium:**
  `uvx --with playwright python shot.py`, launching with
  `executable_path=~/.cache/ms-playwright/chromium-<rev>/chrome-linux64/chrome`. The latest pip
  playwright pins a newer revision than the cache, and pinning older playwright versions to match
  the cache does not work.
- Script: log in at `/web/login`, `goto /odoo/stock.picking/<id>`, `wait_for_selector('.o_form_view')`
  (on timeout, screenshot `debug.png` and print the body text, which names the missing group),
  then screenshot before the click, after the click (`.o_data_row`), and the error dialog.
- **Run the test suite in a DB WITHOUT `--load-language=vi_VN`.** With Vietnamese loaded, 9
  `g10_stock` tests failed (`test_perf_import` / `test_scan_*` assert English messages). Test in a
  plain DB first, then load vi_VN only for the screenshots.
- To test or shoot uncommitted work, copy the working tree instead of `git archive`:
  `git ls-files -co --exclude-standard | rg -v '^docs/|^\.env' | tar -cf - -T - | tar -xf - -C $D/src`.
  Before committing, `diff -rq <module> $D/src/<module>` proves the tested code is what you commit.
- A list-view button + wizard (row 357) is shot the same way; selectors are in
  `g10-qms-issue-spec-triage.md` (row 357 section).
- **Demo user groups:** assign by xmlid (`stock.group_stock_manager`, `mrp.group_mrp_manager`,
  `g10_access_management.qms_technical`, `…wms_user`, `…qms_user`). Matching
  `res.groups.full_name` under `lang=vi_VN` finds nothing, because the names are translated.
- English strings in the shots are expected when the MR ships without translations (the user's
  default for g10-qms feature MRs). Mention it in the report; only fix i18n if asked (see the i18n
  section in `g10-qms-issue-spec-triage.md`).
- Seeded flags that the MR no longer auto-sets (no migration) must be set in the seed script
  (e.g. `UPDATE stock_picking_type SET is_outgoing_production = TRUE`), mirroring the manual
  post-deploy step.
