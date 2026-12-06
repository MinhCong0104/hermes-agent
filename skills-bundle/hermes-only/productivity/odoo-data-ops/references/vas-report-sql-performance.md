# Slow VAS report (pico_vas_reports / pico_report_engine): diagnose, rewrite SQL, prove equivalence

Trigger: "báo cáo <X> trên accounting-new hơi chậm nếu dữ liệu nhiều, tìm hiểu nguyên nhân". The
user then wants **both** the SQL fix and a screen-size fix, and explicitly: **"phải so sánh kết quả
2 lần"** — old vs new output compared twice (dev-pico + prod) before the PR.

## Where things live
- Each report = `TransientModel` `hcsv.vas.NN` (`pico_vas_reports/wizard/hcsv_vas_NN.py`) inheriting
  `vas.report.mixin`. Data path: `get_report_data_from_vals(vals)` (OWL screen, `orm.call`) →
  `_wizard_from_vals` → `_prepare_report_payload` → `_get_report_data` → `get_data` → `group_data`
  → `query_data` (one big raw SQL with `.format()`).
- Excel export: `/pico_report_engine/export?model=..&vals=<json>` calls `_prepare_report_payload`
  directly, **not** `get_report_data_from_vals` — so a screen-only cap there leaves Excel complete.
- Screen pager is client side (`PAGE_SIZE = 100` in `report_main.js`): every line is still shipped.
- Menu → `ir.actions.client` tag `pico_report_engine.report_main`, `context.default_model`.

## Measure on prod (read-only)
1. Login `A1-user` via `/web/session/authenticate`; pick big accounts with `read_group` on
   `account.move.line` by `account_id` (company 1 = Nguyễn Kim, 768k lines).
2. Time `hcsv.vas.16.get_report_data_from_vals({company_id, account_id, date_from, date_to})` per
   account. Note response size (`len(json.dumps(res))`) — 9–30 MB; one call died with
   `IncompleteRead` (connection cut mid-body).
3. Profile one call (`base.profiling_enabled_until` + GET `/web/set_profiling`, see
   `json2-api-log-triage.md`): server 11.6 s, `sql_db.execute` in `query_data` 11.3 s → it's one SQL.
   Clean up `ir.profile` rows and restore the param.

## Causes found in hcsv_vas_16 (Sổ chi tiết tài khoản, S38-DN)
- CTE `count_debit_credit` grouped **all** company lines (no account/date filter) every call.
- `aml2.id = ANY(cdc.line_ids)` join over `array_agg` — no index use.
- Reciprocal lines built for the account's whole history up to date_to; `start_balances` sums them.
- Screen received all 15–57k rows.

## Fix that kept output identical
- Add `target_moves` CTE: `DISTINCT move_id` of lines with `account_id = X`, company, `amv.date <=
  date_to`; restrict `count_debit_credit` to `move_id IN target_moves`. Every later CTE already
  requires the move to contain an account-X line and date ≤ date_to, so totals don't change.
- Drop `array_agg`; join `cdc` on `move_id + reconciliation_group_id IS NOT DISTINCT FROM +
  company_id` (each line belongs to exactly one such group → same row).
- Keep the final `ORDER BY` unchanged (adding sort keys changes running balances' order).
- `get_report_data_from_vals`: cap `lines` at `SCREEN_LINE_LIMIT = 5000`, add `truncated` +
  `total_lines`; footers stay full. XML shows a warning "Báo cáo có N dòng… bấm Xuất Excel".
- Prod result: SQL 7.4–9.3 s → 1.8–5.2 s (estimate of "~1 s" was wrong — say measured numbers).
  Next step if needed: build reciprocal lines only for the period + opening balance as plain
  Σdebit−Σcredit (changes the computation → re-run the two comparisons).

## Equivalence check (the user's "so sánh 2 lần")
Extract both SQL strings: `git show upstream/dev:<file>` vs working tree, regex `query = """(.*?)"""`.
Run both inside ONE `ir.actions.server` so they see the same snapshot; per case compare
(a) row count, (b) multiset of rows normalised (floats rounded 2 dp, others `str`, sorted keys),
(c) the first 3 balance rows (start/sum/end debit/credit). Server-action constraints: no `import`
(use the built-in `time`, `log()`), no f-strings, no attribute assignment; pass SQL with `%r`.
- On dev-pico write results to `ir.logging` (create + read + unlink). On prod, call `log(repr(res),
  level='info')` and read `ir.logging` by `func = <action name>`, then unlink row + action.
  On prod also `SET TRANSACTION ISOLATION LEVEL REPEATABLE READ` first.
- Pass 1 dev-pico: 8 accounts × 3 periods × posted/with-draft = 48 → 48/48.
- Pass 2 prod: 6 cases (4 biggest accounts, 2 periods, with-draft) 8.2k–57.5k rows → 6/6.
- Put both tables + timings in the PR body.

## Tests & UI check
- `pico_vas_reports/tests/test_hcsv_vas_16.py` (`AccountTestInvoicingCommon`,
  `setup_chart_template('vn')`, analytic distribution for 5–8 accounts): balances + truncation via
  `patch.object(vas_report_meta, 'SCREEN_LINE_LIMIT', 2)`; Excel path still full.
- Local DB `pico` may not have `pico_vas_reports` installed → `-u` runs **0 tests** silently; use
  `-i pico_vas_reports` and confirm `Starting TestVas16…` appears in the log.
- A "0 failed of N tests" result proves nothing until you check that the new class actually ran.
  `rg "skipped setUpClass|Starting TestVas16" log`. A throwaway DB built from `production` needs
  `-i accountant,l10n_vn` before `-i pico_vas_reports`. Without `l10n_vn`, `setup_chart_template('vn')`
  skips the whole class with the message "Module required for the test is not installed".

## "Tạo PR vào dev, production" (both PRs)
- dev: branch from `upstream/dev`, then open a PR to `PicoRetail:dev`.
- production: create `hotfix/<topic>-prod` from `upstream/production` and `git cherry-pick` the dev
  commit onto it.
  - Expected conflict: `pico_vas_reports/tests/__init__.py`. `production` lacks the newer test
    imports, such as `test_hcsv_vas_02`. Keep production's lines and add only the new test import;
    don't pull in tests for code that production doesn't have.
- Before reusing the dev equivalence results for the production PR, diff the report file on both
  branches: `git show upstream/production:<f>` against `upstream/dev:<f>`. If the two files are
  identical, the two comparison passes cover both PRs; say so in the PR body. If they differ, re-run
  the comparison on the production SQL.
- Test the production branch on a throwaway Postgres container DB. Local `pico` has the dev schema,
  so a production checkout fails registry load there. Report both PR links in one table.

- Browser check: run local Odoo, temporarily set the limit to 5, open `/odoo/action-<id>`, pick the
  account via the "Tìm nhanh" box, read `.o_vas_error` + footer rows via `browser_console`, download
  the export URL and count `<row` in `xl/worksheets/sheet1.xml`. Restore the limit before commit.
