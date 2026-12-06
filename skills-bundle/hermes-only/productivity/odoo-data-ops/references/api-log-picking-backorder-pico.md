# API-log driven picking diagnosis (pico_api, accounting-new)

Shape: user pastes `https://accounting-new.coreventure.vn/odoo/action-665/<id>` and asks
"tại sao gửi 5 nhưng 2 bị tạo back order / có phải lệch sản phẩm không".

## Locate the record
- action 665 → `api.request.log`. Fields: `endpoint`, `request_payload`, `response_payload`,
  `response_status`, `error_message`, `entity_*`, `start_time`.
- **The id may not be in the DB you remember.** `odoo18-accounting` ended at ~643k; the log was in
  `odoo18-accounting9` (the only name `db.list()` returned that day; `odoo18-accouting7` had been
  removed). If `read` comes back empty, re-run `db.list()` and authenticate against the new names.
- Parse `request_payload` as JSON and map `product.cnow_id` → `product.product` via its `cnow_id`
  field. From the response, take `picking.odoo_id` and `backorder.odoo_id`. Read both pickings':
  - `stock.move`: `product_uom_qty`, `quantity`, `sale_line_id`
  - `stock.move.line`: `quantity`, `product_type`, `product_classification_id`
  - the SO lines.

## The bug (`epico/ecom-erp-odoo18/customaddons/pico_api/models/stock_picking.py`)
```python
for line in moves:
    mv = pick.move_ids.filtered(lambda m: m.product_id == product)[:1]
    self._pico_check_stock(mv, qty)       # per-line, not per-product total
    mv.quantity = qty                     # ASSIGN -> later line for same product overwrites
    mv.move_line_ids.write({'product_type': ...})   # also overwritten (HH lost, HL kept)
```
CNOW sends one line per `product_type` (HH = Hàng hóa, HL = Hàng lô, PK) for the same product. Three
problems follow:
- Quantity: 2+2 is recorded as 2, and the rest goes to a backorder.
- Rebate: the classification on the move line is wrong.
- `[:1]`: a second stock.move of the same product is ignored.

Proof that the last line wins: the move line carries the LAST payload line's `product_type`.

How it shows up depends on the endpoint:
- `validate_picking_directly`: the missing qty becomes a **fake backorder** for goods already
  delivered. If someone validates it, stock is deducted twice.
- `create_picking_directly` (lines ~110–119, same `[:1]` + assignment): Odoo **merges** the duplicate
  lines into ONE move with the summed `product_uom_qty` but only one line's `quantity`. The picking
  still goes `done` and **no backorder** is created, so the shortfall disappears without a trace and
  stock ends up higher than reality. Found on 9 `NK/XVT` (xuất vật tư lắp đặt) pickings, 193 units of
  cable in total.
- Helpers that build `{product_id: qty}` dicts (internal IMEI transfer) keep only the last line too.

## Blast radius (read-only)
- Endpoint counts: `read_group` on `endpoint`. Direction split: `search_count` with
  `request_payload ilike '"order_type": "sale"'` / `"purchase"` (the payload is pretty-printed with a
  space after the colon).
- Read payloads in batches of 300. One `read` of 60k rows breaks XML-RPC parsing with
  `ExpatError: no element found`. Throughput: 63k logs took about 90 s.
- Flag payloads where any `json.dumps(product_ref, sort_keys=True)` key appears more than once. For
  `create_picking`, the lines are at `records[].move_ids_without_package[][2]`.
- **Cover every endpoint that writes moves** (validate, create_picking, create_return_out). The user
  asked "cả phiếu nhập xuất đúng không": answer per direction AND per endpoint.
- Logs are purged by cron `API Monitoring: Cleanup Old Logs`. State the oldest surviving log date and
  say plainly that earlier dates were not scanned. A log-independent check exists: open backorders
  with `backorder_id.cnow_id != False`, grouped by `picking_type_code`, plus source pickings that have
  more than one move of the same product. It does NOT catch the silent `create_picking` variant;
  that needs a done-move scan for `quantity < product_uom_qty`.

## Answer shape the user accepted
- First line: the cause, tied to the record ("CNOW gửi 2 dòng cùng SP, API gán đè").
- Then a need / sent / recorded / backorder table, the code excerpt, the other affected pickings, and
  numbered fix options (code fix, wider scan, data fix after warehouse confirms).
- Follow-up "logic chỉ lấy 1 dòng?": be precise. The loop runs over every line, but for each product
  the last line wins. Also mention the per-line stock check and the `[:1]` gap for a second move.

## "Cho anh hướng dẫn để claude sửa"
The user wants a handoff brief for another Claude Code session, not the fix itself.
1. Write `<repo>/FIX-<topic>.md` containing:
   - the real payload and numbers
   - the root-cause excerpt
   - numbered requirements (minimal diff, what must not change)
   - mandatory tests modeled on the existing test file
   - explicit out-of-scope items (prod data fix)
   - a checklist and the commit message
2. Reply with the file path and the one-line command:
   `claude "Đọc FIX-....md và sửa theo đúng hướng dẫn..."`.
3. Check `git log` later: the user may already have run it. Here commit `ea9269e2` fixed only
   `validate_picking_directly`. Say which sibling functions still carry the bug.
