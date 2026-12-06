# mrpig (Odoo 12) — bulk invoice dashboard (2026-11)

## Where the code is
- Prod: .129 `/home/odoo/luan/mrpig`, container `mrpig_v2` (image `luan/mrpig_v2`, `-u mrpig_sinvoice` on every boot),
  DB `mrpig_v2` on PG 192.168.1.118. Public: `https://mrpig.1solutionplus.com` (gateway app2 `mrpig.conf` → `.129:8094`,
  `/longpolling` → `.129:8095`; SSL + port fix done 2026-11-28). `mrpig.tech` no DNS, `mrpig.viete.one` parked (expired).
- Login for RPC/UI: `hermes.admin` (uid 19, created via SQL — `odoo-data-ops/references/create-admin-user-via-sql.md`).
  User `odoo` on .129 is in the `docker` group (sudo still needs a password).
- Prod UI modules: `web_responsive` + `enterprise_backend_theme`; user lang `vi_VN`, tz Asia/Ho_Chi_Minh;
  company "CÔNG TY TNHH ĐẦU TƯ THƯƠNG MẠI VÀ PHÁT TRIỂN PHÚC VINH", VND.
- Repos: `gitlab.com/Kuchun/mr_pig` (local `~/PyCharmMiscProject/odoo/mr_pig`, prod branch `feature/20260626`),
  `minh.tu/addons_12`, `minh.tu/odoo12_sinvoice` (user has no clone access → copied into `mr_pig_env/`).
- Local env: `~/PyCharmMiscProject/odoo/mr_pig_env/` (compose, README, `seed_invoice_batch.py`,
  `mock_sinvoice.py`, `record_demo.sh` (mobile), `record_desktop.sh` + `record_desktop.py` + `record_overlay.js` +
  `mux_audio.py` (desktop tutorial with voice), `demo/*.mp4`), port 8094, DBs `ib_test` / `ib_video` admin/admin.
- Prod installs `to_legal_invoice_number` (adds `account.invoice.legal_number`); install it locally too.

## Existing logic reused (Odoo 12 `account.invoice`, not account.move)
| Step | Method | Eligible |
|---|---|---|
| Confirm draft | `action_invoice_open()` (bms_sms SMS + bms_accountant PO-qty check ride along) | `type in (out_invoice,out_refund)`, `state=draft` |
| Issue VAT | `issue_einvoices(raise_error=True)` → `_issue_einvoice` → `_check_general_infor` (mrpig override) → `_issue_sinvoice` | `out_invoice`, `state=open`, `einvoice_state=not_issued`, `journal_id.einvoice_enabled`, `merge_einvoice_id=False` |
- `l10n_vn_viin_edi/models/__init__.py` imports `account_invoice`, NOT `account_move` (dead file) — grep the right one.
- `_issue_sinvoice` wraps the HTTP call in a savepoint and uses `access_token` as `transactionUuid`
  (Viettel dedups retries for 3 days) — safe to retry a failed record.
- Viettel number: `legal_number` = full (`C26TAA0000001`), `inv_number` = serial stripped (mrpig_sinvoice).

## Wrong diagnosis to avoid repeating
Reported "vendor bug: `self.legal_number` missing on account.invoice" — false. Local DB lacked
`to_legal_invoice_number`; prod log had 0 hits for the AttributeError. Fixed by adding it to `depends`.

## Module `mrpig_invoice_batch` (branch feature/invoice-batch-dashboard, pushed: d13d35c add, 55ccf92 fix, 675176d app menu)
- `invoice.batch.dashboard` (AbstractModel): `get_data(operation, search, date_from, date_to, offset, limit)`
  returns `total`, `records` (7 fields, order `date_invoice asc, id asc`), `counts` on first page;
  `process(operation, ids, batch_uid)` → per id: savepoint + `FOR UPDATE NOWAIT` + eligibility re-search + call; catch → `env.clear()`.
  Returned number: `legal_number` for vat, `number` for confirm.
- `invoice.batch.log` (create for invoice users, full for managers), tree view default filter "Thất bại".
- Client action `invoice_batch_dashboard` (AbstractAction, `odoo.define`, jQuery events, QWeb templates in
  `qweb` manifest key, SCSS via `web.assets_backend` inherit).
- Menu: top-level app "Hóa đơn hàng loạt" (`web_icon` 256 px PNG, seq 2, group account_invoice) → "Xử lý hóa đơn",
  "Nhật ký xử lý". Was first under Kế toán › Khách hàng; user asked for a top-level app for quick access.
- Front end: 2 tabs with counts, search (debounced 400 ms, request-id guard), date range, card list
  (role=checkbox), page 20 + "Tải thêm", sticky bottom bar (48 px buttons, safe-area inset), per-card
  spinner/✓/✗ + error text, progress bar + Stop, "Chỉ xem lỗi", "Chạy lại N lỗi", confirm dialog only for VAT.
  `ev.preventDefault()` in RPC fail handler; `{shadow: true}`.
- Odoo 12 QWeb: `t-att-disabled="cond ? 'disabled' : undefined"` (undefined omits the attribute).

## Prod deploy log (2026-11-28)
1. `git archive` → tar into `custom/addons/mr_pig/` (no git pull). 2. Install over RPC as hermes.admin (3.6 s).
3. Dashboard threw `QWeb2: Template 'InvoiceBatch.Main' not found` → `docker restart mrpig_v2` (up in 4 s) fixed it.
4. Menu change: copy 2 files, `button_immediate_upgrade` (4 s), no restart.
Prod counts at deploy: 232 draft, 247 VAT-eligible (oldest 05/01/2026 → warned about issue-date/tax impact). Log rows 0.

## Test notes
- Invoice lines without tax → `The line containing the product … comes with no tax.` — add a tax + `compute_taxes()`.
- `assertEqual(post.call_count, 3, res)` — per-record results in the assert message show the real cause.
- Unique test names (`TEST-IB/001`, `C26TIB`, `TEST-IB VAT 10`) so tests pass on seeded DBs too.
- Verified: 3 tests OK on ib_test + ib_video; demo video v2: confirm 9/1, VAT 4 ok (C26TAA…) + 1 mock-500 → retry ok.
- Desktop tutorial with gTTS voice: 23 clips, 3 min 4 s, 0 overlaps after the caption-counter mux.
