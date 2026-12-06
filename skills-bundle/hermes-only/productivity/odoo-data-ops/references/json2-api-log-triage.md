# Triaging a JSON-2 / CNOW API log ("check log action-665/<id>")

The user sends a URL such as `accounting-new.coreventure.vn/odoo/action-665/919136` and wants the cause.
- The record is `api.request.log`, stored in the prod DB. The repo (`epico/ecom-erp-odoo18`) is for tracing code.
- When the user says "source code nằm trong …", they mean "use the repo to find the cause". It is
  not an offer of a place to read the log from. Ask once for a working login, then proceed.
- If `admin` is refused, the integration user's login (`A1-user`) can read the logs.

## Fields worth reading in one call
`endpoint, create_date, response_code, error_message, request_payload, response_payload,
user_id, start_time, end_time, duration`.
- To find sibling calls for one order or partner, search `request_payload ilike '<cnow_id>'`.
  The SO call usually follows the partner upsert in the same second.

## Four causes seen in real logs
| Symptom | Mechanism | Where |
|---|---|---|
| 200 `[]`, nothing created, stock not credited | record-level method called with `cnow_ids: []` runs on an empty recordset | fixed generically in `json2_api_security` (422 on empty ids) |
| Value sent but "recorded wrong" (e.g. `product_type: HM` on a PO shows HH) | the field was sent to an API whose model has no such field, or has a same-named core field (`purchase.order.line.product_type` = consu/service), so it is silently dropped. The real value comes from a later call (`validate_picking_directly` moves) | compare every call for that document by time; report which call wrote the stored value |
| 200 but slow, and slower every day | `res.partner` shared customer ("KH Shopee") collects 2 child addresses per order. Core `_commercial_sync_to_children` writes `sync_vals` (even `{}`) on **every** child each time the parent is written | override in `pico_api/models/res_partner.py` to write only stale children |
| 422 on `create_bill_refund_from_pickings`: `Bút toán nháp (Interim Account Discrepancy Adjustment...): TK 632... thiếu mã phân tích` | Returned product currently has `qty_available == 0` AND credit-note price differs from return picking SVL cost. `_handle_rtv_stock_input_discrepancy` (`pico_landed_cost/models/account_move.py`) sends the 151 difference to `stock_valuation_account` (156, no analytic needed) when `qty_available > 0`, but to `cogs_account` (`632...`, requires analytic per A1 STT 12) when `qty_available <= 0` without populating `analytic_distribution` | `pico_landed_cost/models/account_move.py` (`_handle_rtv_stock_input_discrepancy` & `_process_rtv_rebate_return` missed in commit `cac63ae9`) |

## Presentation style (user preference)
When the user sends an `action-665/<id>` URL without asking for code internals, reply **briefly and non-technically** (*"ngắn gọn thôi. không kỹ thuật"*):
- Sentence 1: business cause naming the document + product (e.g. product is out of stock `tồn = 0` and return price differs from outbound cost).
- 2–3 short bullets in plain accounting/warehouse terms (156 kho vs 632 giá vốn); no Python function names, file paths, or SVL/ORM terms.
- 1-line fix question at the end.

## Proving a performance cause
1. Trend first. Average `duration` over the first, middle and last 100 calls for the same
   `cnow_id` (0.74 s, then 8.4 s, then 20.5 s). Also check whether all children share one
   `write_date` equal to the last call. Together these prove that every call rewrites the children.
2. Before naming a field as the culprit, spy on `write` in `odoo-bin shell`. Monkeypatch
   `type(env['res.partner']).write`, print `vals` plus a stack trace on the first write that touches
   a child, then restore it and `env.cr.rollback()`.
   - The first hypothesis ("`vat: ''` triggers the sync") was wrong. Core writes `{}` even when
     `vals` is empty.
3. Benchmark locally with and without the fix: `git stash push <file>`, rerun, `stash pop`.
   - Locally, 7,000 children went from 0.90 s to 0.43 s. That does not explain 20 s on prod.
   - Report that gap honestly and offer a prod measurement. Do not promise "<1 s".
4. Check that no other installed prod module overrides the method:
   - Get the installed module list via XML-RPC.
   - Run `rg` over each installed module's `models/` directory.

## Measuring a fix on dev-pico, and profiling the latency that remains
User asks "check API trên dev-pico có chậm không để so với prod". Compare before and after the deploy:
- The deploy marker is `ir.module.module` `write_date` for `pico_api` (it was 02/11 02:12 on dev-pico).
- Split `api.request.log` rows for `/json/2/res.partner/upsert_external` at that timestamp.
- Group by the payload's `records[0].cnow_id`. Show the child count per partner with the average
  duration before vs after.
- Proof the fix is live: count the distinct `write_date` values on the children. With the fix, nearly
  all children keep the pre-deploy stamp and only the new ones change.

"Còn 2–3 s, đo tiếp": profile the real call on the live dev tenant. Don't guess.
1. Replay the exact payload from the latest log through the web session:
   `/web/session/authenticate`, then `/web/dataset/call_kw` `res.partner.upsert_external`.
   It is idempotent, because the children already exist and become `(1,id)` commands.
2. Turn profiling on:
   - Set `ir.config_parameter` `base.profiling_enabled_until` to now+30 min (UTC string).
   - Call `GET /web/set_profiling?profile=1&collectors=sql,traces_async&traces_async_interval=0.001`.
     It is a **type='http' GET**; posting JSON-RPC to it returns 400.
   - Make the call, then send `?profile=0`.
3. Read `ir.profile` fields `sql` and `traces_async` (both JSON strings).
   - Sum the SQL `time` values. Here it was 0.3 of 1.54 s, so the cost was Python, not the DB.
   - For the traces: sort samples by `start`, weight each by the gap to the next sample, and
     aggregate **inclusive** time per frame (`file:line func`).
   - Found: 98% in `write`, 61% `_compute_complete_name`, 24% `_compute_commercial_company_name`.
     That is a recompute over every child.
4. Bisect the payload fields with 3 timed calls each (median): the full payload 1.50 s; without the
   unchanged `name`/`is_company` 0.58 s; `child_ids` only 0.40 s. Before dropping a field, read the
   current values and confirm it really is unchanged.

The fix (PR #291): in `upsert_external`, `_drop_unchanged(rec, vals)` before `rec.write`.
- It compares with `field.convert_to_cache(...)` on both sides.
- For char/text/html, `''` and `False` count as equal.
- x2many fields are always kept, so child commands still run.

To re-measure after a deploy ("đo lại tốc độ API trên dev-pico"):
1. Check that the module `write_date` is later than the PR's `mergedAt`.
2. Replay the saved payload 5 times for each variant (full / without `name`+`is_company` / `child_ids` only)
   and report the median.
3. Add a baseline call on a partner with 0 children (about 0.09 s), so the user can see the remaining fixed cost.
4. Any CNOW call logged **before** the module `write_date` still ran the old code. Don't count it as a
   post-fix number.
5. Say that the replay goes through `/web/dataset/call_kw` from your machine (network included), not through
   CNOW's `/json/2`.

Result (KH Shopee, about 5,186 children): 10.6 s → 2.1–2.6 s after #289 → 0.34 s after #291.

Warn the user that this applies to every model synced through `upsert_external`. Any side effect that
relied on rewriting an unchanged value would stop. Hold the production PR until dev-pico runs it.

## "Vẫn chậm, do chưa deploy à?" / "test lại API trên prod": replay, don't infer
**User correction:** *"không kiểm tra nâng cấp. tự test 1 API với log có sẵn"*. The agent had answered
"prod chưa deploy" because `ir.module.module.write_date` for `pico_api` predated the merge. That was
wrong: a Python-only fix goes live on image rebuild + restart **without** `-u`, so the module
`write_date` says nothing about which code is running. Replaying the log showed 27.5 s → 5.4 s, i.e.
#290 was already live.

The default check is a **replay of a logged payload**:
1. Pick the latest slow log for the same `cnow_id` (e.g. 940190). Read its `request_payload`.
2. Authenticate on `/web/session/authenticate` (integration login `A1-user` on accounting-new), then call
   `/web/dataset/call_kw` `res.partner.upsert_external` with `payload["records"]`, 4–5 times, median.
   Idempotent when the children already exist; say in the report that the call did write (same values,
   only `write_date` moved) and went through the web session, not `/json/2`.
3. Check behaviour, not version: count children whose `write_date` changed (2 of 9,317 = fixed path).
4. Profile on prod the same way as dev-pico if the user asks where the rest goes. Save the old
   `base.profiling_enabled_until`, set +10 min, profile one call, then `unlink` the new `ir.profile`
   rows and restore the parameter. Report the cleanup.
5. A ~20 s burst of HTTP 503 right before a check is a rolling deploy. Poll `/web/login` every 20 s
   and re-measure once it is back to 200; that re-measure is also the cheapest deploy proof
   (3.5 s → 0.87 s after #292 landed).
6. To tell which of several merged fixes is live, compare the profiler's stack with the code: e.g.
   `external_mixin.py:257 rec.write(vals)` in the trace means `_drop_unchanged` (#292) is not deployed.

Supporting signals (never conclusive alone):
1. When the PR merged: `gh pr view <n> -R … --json mergedAt,mergeCommit`.
2. Whether the live data still shows the old behaviour. For the partner fix:
   - After the next slow call, check whether every child still has that call's `write_date`.
   - Read a sample of children with an explicit list of the `_commercial_fields()` fields and check
     that they match the parent.
   - If both hold, the old code is still running, because the fix would have skipped those children.

Answer in the first sentence ("chưa deploy"). Then give the deploy steps:
1. Build the image from the `production` merge commit.
2. Restart Odoo.
3. Run `-u pico_api`.

A Python-only override needs no DB migration, so the restart alone makes it take effect. Also report
how much the child count has grown since the last check.

## Opening the MR/PR ("tạo MR")
- `origin` is the fork `doanvh0812/ecom-erp-odoo18`. The target is `PicoRetail/ecom-erp-odoo18`, branch `dev`.
- Fetch upstream over SSH, because HTTPS asks for a username:
  `git fetch git@github.com:PicoRetail/ecom-erp-odoo18.git dev:refs/remotes/upstream/dev`.
- Run `git cherry upstream/dev HEAD`. A `-` line means upstream already has that commit.
- Create a clean branch from `upstream/dev` and cherry-pick only the `+` commits.
- Rerun the tests on that branch, then `git push -u origin <branch>`.
- Open the PR:
  `gh pr create -R PicoRetail/ecom-erp-odoo18 --base dev --head doanvh0812:<branch> --body-file <f>`.
- Verify with `gh pr view <n> -R … --json state,mergeable,commits,files`.
- In the PR body, state what local tests could not reproduce (for example, prod latency).
- Write the PR body to a file first. That keeps a long Vietnamese body from breaking the shell command.

### "MR vào production" (hotfix of an already-open dev PR)
- Production hotfixes in this repo go on a `hotfix/<topic>-prod` branch created from `upstream/production`.
  Check the recent merged PRs: `gh pr list --state merged --json baseRefName,headRefName`.
- Fetch the base: `git fetch git@github.com:PicoRetail/ecom-erp-odoo18.git production:refs/remotes/upstream/production`.
  Cherry-pick the same commit, then open it with `--base production`. Add the title suffix `(production)` and put
  "Bản hotfix lên production của #<dev PR>" in the body.
- **The local DB `pico` follows the dev schema, so production code fails to load on it.** Example:
  `Field "partner_short_name" does not exist in model "account.move"` while parsing `vnpay_einvoice`.
  That is a schema mismatch, not a bug in the fix. Test on a throwaway DB instead:
  `docker run -d --name pico-test-db -e POSTGRES_USER=odoo -e POSTGRES_PASSWORD=odoo -p 127.0.0.1:55432:5432 --tmpfs /var/lib/postgresql/data postgres:16`,
  then `-i accountant` first, then `-i pico_api --test-tags=/pico_api:<Class>,/json2_api_security`
  (`--db_host 127.0.0.1 --db_port 55432 --without-demo=all`). Delete the container and the data dir afterwards.
- Report the PRs in a table (PR, base, link).
- **`production` carries failures that `dev` has already fixed.** Example: `TestServicePurchaseEntryHttp`
  gave 2 failed and 2 errors on the throwaway DB, because the idempotency-key fix `6c9f09b4` exists only on
  `dev`. Before you attribute a failure to the hotfix, get a baseline on the same DB:
  1. `git checkout upstream/production -- <the files the hotfix touched>`
  2. Rerun only the failing class with `-u pico_api --test-tags=/pico_api:<Class>`.
  3. Restore the files with `git checkout HEAD -- <files>`.
  If the baseline fails the same way, the failures are pre-existing. Put the baseline result in the PR
  body, and list moving the dev fix into `production` as a follow-up.
- A full `-i accountant` followed by the `pico_api` suite on a fresh DB takes about 6–7 minutes. Run it in the
  background with `notify_on_complete`, and only wait on the process.

## Commercial fields (user asked "tại sao cha đổi MST mà con cũng đổi")
This is core Odoo design, not a bug:
- `_commercial_fields()` contains `vat, company_registry, industry_id`, plus what `account` adds:
  receivable/payable accounts, fiscal position, sale/purchase payment terms, credit/debit limit.
- They are managed by `commercial_partner_id`. For a non-company child, that is the parent's commercial partner.
- Sync runs both ways: a parent write pushes values down (`_children_sync` calls `_commercial_sync_to_children`),
  and attaching a child pulls them up (`_commercial_sync_from_company`).
- Consequence: a VAT that CNOW sends on an invoice child under "KH Shopee" is always overwritten.
  A buyer who needs their own VAT invoice must be their own commercial partner.
- Our override keeps this behaviour and only skips children that already match. Say so when asked.

## Test pattern
Write the regression test so it **fails without the fix**: stash the fix and confirm the failure
before committing. For "children not rewritten", the test forces `write_date='2000-01-01'` via SQL,
then upserts and asserts the date is unchanged. A real value change must still sync.

To assert *which vals reach `write`*, spy with `unittest.mock.patch.object(type(rec), 'write', spy)`,
calling the saved original inside `spy`. Do not assign `type(rec).write = spy` and restore it by hand.
Odoo's test teardown then fails every later test with
`AssertionError: Found unexpected attributes on res.partner: write`.
