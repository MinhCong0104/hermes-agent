# Deleting rebate / "hoàn trích" valuation entries on Pico (Odoo 18)

**Host moved: `accounting.coreventure.vn`** (was `accounting-new.*`, now 301-redirects → the old
base URL returns an empty body and `json.load` raises `JSONDecodeError: Expecting value line 1
column 1`; that is the redirect, not an outage). Switch the base URL, re-`db.list()` → still
`odoo18-accounting9`.

User phrasing: "xoá giúp anh các bút toán này STJ/2026/11/…" or an xlsx with a sheet "Xóa"
(columns Ngày bút toán | bút toán | chương trình). "như hôm qua" = run option 1 below without
re-asking the menu (still run every preflight; stop only if one fails).

Verified twice (2026-11-16: 3 entries / 75 SVL / 50 products, company 1 Nguyễn Kim;
2026-11-17: 117 entries / 605 SVL / 108 products, company 2 Pico Retail). Login `A1-user`
(JSON-RPC session, `allowed_company_ids` = the entries' company). Server action model_id: any
(used res.partner, id 88).

## What these entries are
- Journal **Inventory Valuation**, `move_type='entry'`, ref `PROMO-C1-…` / `PROMO-C2-…`, created by
  finance users from `promotion` records (pico_manage_rebate / pico_landed_cost).
- Lines: Nợ/Có 1561xxxx (giá mua hàng) ↔ 1388200000 (thưởng hãng), sometimes 632xxxx + 138 (no SVL).
- Each 156 line has a `stock.valuation.layer` (quantity 0, value ≠ 0, `promotion_id`,
  `rebate_report_id`, `account_move_id`) that was **already folded into average cost**.
  Deleting only the move leaves standard_price raised/lowered and stock value ≠ GL 156.

## Option menu (first time only; irreversible prod data)
1. Delete + revert cost (recommended): per SVL `standard_price -= value / qty_available`
   (with `disable_auto_svl`), unlink SVLs, `button_draft` → `button_cancel` →
   `unlink(force_delete=True)`. Same mechanism as `_reverse_stock_input_adjustments` in
   `pico_landed_cost/models/account_move.py`.
2. Delete moves only (stock value drifts from GL by the SVL total — don't recommend).
3. Reversal entry.

## Preflight (raise UserError inside the action → whole thing rolls back)
- count(moves by name+company) == count(list); all `posted`, `entry`, no line reconciled/matching.
- SVL count equals what you read beforehand.
- **No later SVL** for those products in that company after min(SVL.create_date) — otherwise the
  avg-cost reversal is no longer exact; stop and tell the user.
- every product `cost_method='average'`, `qty_available != 0`; company lock dates empty
  (`fiscalyear_lock_date`, `tax_lock_date` — `period_lock_date` doesn't exist in 18).

## Procedure
1. Parse xlsx (openpyxl via `/usr/bin/python3.11` + `~/.local/lib/python3.11/site-packages`);
   check sheet "Xóa" ⊆/= Sheet1 names.
2. Backup moves, lines, SVL, product standard_price to `~/.cache/pico_STJ_<tag>_backup_<date>.json`.
3. Server action with `DRY` flag + `env.cr.savepoint()`; DRY rolls back and logs
   per-product (code, qty, std_before, std_after, value_removed) to `ir.logging`.
   Invariant: sum(value_removed) == SVL total; |std*qty − Σsvl| ≤ a few dozen đ (rounding).
4. Run real (same template, DRY=False); unlink action + log rows.
5. Verify with a fresh RPC: moves count 0, SVL ids count 0, prices dropped.
Sandbox pitfalls: no lambdas with closures (`LOAD_CLOSURE`), no `hasattr`, no f-strings,
`%%` escaping when the template is %-formatted. Big batches (117 moves) take ~40–50 s per run.

## Afterwards
- Offer to deactivate the source promotions: `write({'state':'inactive'})` THEN
  `action_archive()` — archiving an `active` promotion raises
  "Chỉ có thể lưu trữ chương trình có trạng thái Dự thảo, Không hoạt động hoặc Đã hết hạn".
- **"lưu trữ xong có thể xoá":** after inactive+archive, `unlink()` the promotions; this also
  deletes the linked `rebate.report` (one per promotion). `promotion` has `company_ids` (m2m), NOT
  `company_id` — scope with `('company_ids','in',[CID])`. Match promotions by `code` = the entries'
  `ref` (read from the backup, since the moves are already gone).
- **`unlink()` raises if the promotion still has ANY move** — "Không thể xoá chương trình … vì còn
  N bút toán liên quan: STJ/… Vui lòng đưa về nháp và xoá hết các bút toán này trước." A promotion
  the user told you to delete may still carry an **unrelated** entry (even a `draft` one the user
  never mentioned). Read `account.move` where `line_ids.promotion_id = pid` first; a draft/no-SVL
  entry is harmless to delete but is OUT OF SCOPE — stop and ask (1 delete it too / 2 keep it, skip
  this promotion), don't delete it silently.
- **Do the delete-entries and delete-promotions as TWO separate committed transactions.** In one
  savepoint the "còn đang dùng" guard still sees not-yet-flushed lines and raises
  "chuong trinh con dang dung" even though the entry rows are gone.
- Sibling promotions with same code ("bản tạo 28/10", "bản tạo 03/11") that produced no entries:
  mention, don't touch.
- Report: table (entries, SVL, products, total value change) + backup paths, short, no code.

## Watch: entries/promotions get RECREATED by accounting after you delete them
After deleting 3 Nguyễn Kim entries + archiving their promotions, a finance user recreated 3
same-named promotions (new codes PROMO-C1-…-16/17/18), which **regenerated the exact same STJ
numbers and amounts**, and the old promotions got deleted. So when the user sends "the same" codes
again: read `create_date`/`create_uid` and compare to when you last deleted. If it was recreated
on purpose (maybe with corrected figures), ASK (keep / re-delete + tell accounting to stop
recreating) instead of deleting on autopilot.
