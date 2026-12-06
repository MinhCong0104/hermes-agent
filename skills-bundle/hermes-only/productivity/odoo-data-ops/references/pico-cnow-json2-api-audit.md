# Pico (accounting-new.coreventure.vn): auditing CNOW JSON-2 API calls

Tenant: `https://accounting-new.coreventure.vn`, **current DB `odoo18-accounting9`**. Older
names `odoo18-accounting` / `odoo18-accouting7` are stale or gone, so `db.list()` first. The
admin login is `admin/admin`. Repo: `~/PyCharmMiscProject/odoo/epico/ecom-erp-odoo18`, modules
`pico_api` (CNOW endpoints) and `json2_api_security` (`@expose` gate + `cnow_ids`→`ids`).

## Workflow for "why did payload X give result Y" (this user's expectation)
1. Read the linked log, then the records it touched, then the exact code path in the repo.
2. Lead with the mechanism, e.g. "line N assigns `mv.quantity = qty` instead of adding to it, so
   the later line overwrites the earlier one".
3. **Scan all logs for the same payload pattern.** The user always follows up with "có nhiều
   phiếu bị không". Also check sibling endpoints that share the same code idiom.
4. Give the affected record names in a code block; the user checks them by hand.

## Reading a log the user links
`/odoo/action-665/<id>` = `api.request.log` (action 665). Read these fields:
`endpoint, request_payload, response_payload, response_code, create_date, error_message`.
Resolve product refs via `product.product` `cnow_id` (use `active_test: False`).

Log contents exist **only on the server**. The repo and the local DB `pico` have no
`api_request_log` rows. When the user says "source code nằm trong …/epico/ecom…" after a link,
they mean "use the code to explain"; you still need the log itself. If `authenticate` returns False
(the password was rotated), ask in ONE line for one of: a new password saved to a local file, an API
key, or the pasted Endpoint/Request/Response. Don't grep the repo or session history for credentials,
and don't retry other passwords.

## Bulk-scanning logs for a bad payload pattern
- Logs are kept only a few days. A daily cron `API Monitoring: Cleanup Old Logs` deletes the
  rest, so the oldest log is your scan floor. Say that floor explicitly in the report.
- `read` more than about 1k logs with payloads in one call breaks the XML-RPC parser
  (`ExpatError: no element found`). Search the ids first, then read in **batches of 300**.
  A scan of 63k logs took about 90 s.
- For logs older than the floor, also run a log-free cross-check on the data itself. For
  example: open backorders whose source picking has 2+ moves of the same product, or return
  moves where `sum(quantity)` exceeds `origin_returned_move_id.quantity`.

## JSON-2 semantics (user-confirmed, follows Odoo 19 json2)
- Method kwargs (`lines`, `moves`, …) are **shared across every record in `ids`/`cnow_ids`**.
  That is by design. The user corrected a proposal to "split the quantity across the origin
  pickings". The real bug class is a missing per-record validation, e.g. the quantity to return
  exceeds what was delivered on that picking.
- Record-level methods called with empty `ids` used to return `200 []` and do nothing (24 calls
  of `create_return_out_directly` with `cnow_ids: []`). This is now blocked centrally in
  `json2_api_security` (422 unless `@api.model`).

## Bug classes found (fixed in code; prod data fix pending at time of writing)
| Endpoint | Bug | Symptom |
|---|---|---|
| `validate_picking_directly` | `mv.quantity = qty` per line; 2 lines with the same product overwrite each other (also `product_type` HH/HL/PK) | wrong backorder, 3 pickings |
| `create_picking_directly` | same overwrite, line 114–119 | picking done short, **no backorder**, 193 units of cable missing (NK/XVT) |
| `create_return_out_directly` | no check against qty already returned | returned 2 per origin when 1 was delivered → `qty_delivered` −2 |
| `create_return_out_directly` | empty `cnow_ids` → 200 `[]` | return never recorded |
| `create_return_out/supplier_directly` | product in `lines` not on any origin picking silently skipped | 200, goods never return (now 422) |
| `purchase.order/create_confirm_directly` | `product_type` in `order_line` ignored: POL `product_type` is the core related field (`consu`) | "gửi HM nhưng ghi HH": HH came from the later `validate_picking_directly` payload |
| `pico_base` `create_service_purchase_entry` | response leaked `x_epico_idempotency_key`, contradicting its docstring | 2 failing tests (fixed) |

`product_type` (export_code → `product.classification`: HH Hàng hóa, HL Hàng lô, HM Hàng mẫu, PK Phụ
kiện, KM, HT, HMKT…) is stored **only on `stock.move.line`**, written by validate / create_picking /
return APIs. For "truyền X nhưng ghi nhận Y", list every log touching the order
(`request_payload ilike <order cnow_id>` OR `response_payload ilike <picking odoo_id>`) with the
`product_type` each sent; the last stock API wins. The log the user links (often the PO create) is
usually NOT the one that wrote the value. Answer with a timeline table: time, API, value sent,
what Odoo stored.

Manifests: `pico_account_payment`, `pico_account_closing_entry`, `pico_vas_reports` reference
`accountant.menu_accounting`; they now declare `accountant` in `depends` (fresh installs used to
ParseError), so `-i accountant` before tests is no longer needed after that commit.

## Running pico_api tests locally: use the user's existing DB
The user asked *"tại sao không dùng DB pico ở local của anh"* after a detour of about 20 minutes
building throwaway PG/Odoo containers. Always run
`psql -d postgres -Atc "select datname from pg_database"` first and reuse a DB that already has
the module installed.

The local DB is **`pico`** (local PG, owner `doan`).
- Say that `-u` upgrades the modules on that DB, and get a yes before running.
- `pico_account_payment` uses `accountant.menu_accounting` without declaring it, so run
  `-i accountant` once before `-u pico_api`.
- Command shape (test data is rolled back):
  `odoo-bin --addons-path=odoo/addons,addons,$E/enterpriseaddons,$E/customaddons -d pico -u pico_api,json2_api_security --test-tags=/json2_api_security,/pico_api --stop-after-init --http-port=18999 --log-level=test`
- Read the result with `rg "odoo.tests.result" log`.
- Before blaming your change, check whether a failure already exists: `git stash`, rerun only
  the failing class, `git stash pop`. `TestServicePurchaseEntryHttp` had 2 such failures
  (`x_epico_idempotency_key` leaked in the response).
- If `odoo18/.venv` symlinks `/usr/bin/python3` and that has become 3.14, Odoo 18 fails with
  `'OrderedSet' object has no attribute 'copy'`. Fix:
  `uv venv -p 3.12 <dir> && VIRTUAL_ENV=<dir> uv pip install -r requirements.txt psycopg2-binary`,
  then run with `<dir>/bin/python`.
