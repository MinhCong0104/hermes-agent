# Bulk unreserve outgoing pickings + why they re-reserve anyway

Verified on coreventure UAT v2/v3 (Odoo 18 EE, DB `odoo18-accounting`, company 1 Nguyễn Kim,
~74k outgoing pickings `assigned`). User phrasing: *"chia batch huỷ toàn bộ dữ trữ các phiếu xuất
kho ở trạng thái sẵn sàng"*. The verb **huỷ dự trữ** means **unreserve** (`do_unreserve`), not
`action_cancel`. Say so in the reply, and ask before any real cancel, because cancelling is irreversible.

## Batch unreserve
- Scope first: `read_group` of the `stock.picking` model on `company_id`, filtered to
  `picking_type_code='outgoing'` and `state='assigned'`. On a multi-company DB only one company
  usually has rows. Pass `allowed_company_ids` in the context, otherwise the counts silently show 0.
- Test on 100 pickings first. Then loop: `search(limit=500, order='id')` followed by
  `do_unreserve`, until the search returns nothing. Throughput was about 500 pickings every 3.5 s,
  and 74k pickings took about 9–10 minutes. Run it as a background terminal job with
  `notify_on_complete`.
- `do_unreserve` returns None. Over XML-RPC this raises
  `Fault ... cannot marshal None unless allow_none is enabled`, **after the work has been committed**.
  Treat that fault as success and count the other faults, with a stop after 3 failures.
  Script: `scripts/bulk_unreserve.py <base_url>`.
- Keep scripts out of `/tmp`, because it got wiped mid-session. Use `~/scripts/`.
- Verify with 3 counts, all expected to be 0: outgoing pickings `assigned` across all companies;
  `stock.move.line` rows with `picking_code='outgoing'` and state not done/cancel; outgoing moves
  still waiting that carry a `reservation_date`.

## "Why did thousands of pickings go Ready again at 12:44?"
Mechanism, proven by the data:
1. When a picking is confirmed with type `reservation_method='at_confirm'`, each move gets
   `stock.move.reservation_date` (*"Ngày để dự trữ"*) set to the confirm date.
2. Validating an incoming receipt runs `_action_done`, which then calls `_action_assign` on waiting
   moves for the same product whose `reservation_date <= today`. This step **does not re-check the
   picking type's method**.
3. So changing the picking type to `manual` later (at 10:16 here) does **not** clear
   `reservation_date` on moves that already exist, and they keep auto-reserving.

Fix: clear `reservation_date=False` on waiting outgoing moves. A plain ORM `write` in chunks of 1000
handled 13k moves in 2 s. Then re-run the batch unreserve.

Evidence recipe, to prove it before asserting it:
- Get the `create_date` of the reserved move lines, counted per minute and per `create_uid`.
- Get done incoming moves in the same window, per 10 minutes.
- Count the reserved lines whose product was received earlier that day (13.9k of 16.5k here).
- Check `ir.cron.lastcall` to rule out the scheduler.
- Convert times: UI time = UTC + 7 (read `res.users.tz`).
- `write_date` on a `stock.picking.type` does not tell you which field changed. With no
  `mail.message` tracking, say that you cannot tell.

## Pitfall from this session
The agent told the user the type was "still at_confirm" before reading `reservation_method`. It was
actually `manual`, and the agent had to correct itself. **Read the field before explaining the
mechanism**, and answer the user's premise with the actual value.

Link format for a picking type: `https://host/odoo/action-<id of stock.action_picking_type_list>/<type_id>`.
Resolve the action id through the `ir.model.data` model.

## Follow-up session (2026-10-17, accounting-new.coreventure.vn): faster path + scoping lessons
- **The user names the picking type by its VI label** ("Loại Xuất bán lẻ của công ty nguyễn kim").
  Without `lang`, `name ilike` returns the EN name (`Delivery Orders`), so the search finds
  nothing. List the company's types with `context={'lang':'vi_VN'}` and match the label there.
  The URL `/odoo/inventory/2/action-424` carries the type id (`2`) plus the generic
  "All Transfers" action id.
- **Run the unreserve in a server action, not an RPC loop.** Do
  `P = search(dom, order='id', limit=500); P.do_unreserve(); env.cr.commit()` and re-run it until
  `search_count == 0`. 3,970 pickings took 51 s, with no `cannot marshal None` noise.
- **Clear `reservation_date` with a plain ORM `write` in chunks of 5000.** 146k moves took 25 s.
  Offer it in the same reply as the unreserve, because it is what stops the re-reserve.
- **"Anh thấy còn N phiếu sẵn sàng" when the DB shows 0.** Recount per picking type across all
  companies (`allowed_company_ids`), plus the open outgoing `stock.move.line` rows. If nothing on
  the DB equals N, show the table and ask for the URL or a screenshot. The user is likely on a
  different environment (UAT vs accounting-new) or a stale tab. Do not re-run anything.
  **Resolved case:** N = 91,037 was 86,508 Xuất bán lẻ + 4,529 receipts on **`odoo18-accouting7`**, a
  second DB on the same host. Authenticate every DB name before blaming a stale tab. That DB's Ready
  total, receipts included, matched the user's number exactly.
- **Order on the 86.5k run (14 min, 0 faults):** clear `reservation_date` first (36k moves), then
  unreserve. Use one reusable server action created once, `run` it in a loop while `search_count > 0`,
  and unlink it in `finally`. The script is `~/scripts/unreserve_accouting7.py`, run in the background
  with `notify_on_complete`. Afterwards Ready equals the receipt pickings. Say up front that those are
  receipts and were not touched.
- `read_group` on `stock.move.line` by `picking_type_id` raises, because that field is not stored.
  Use `search_count`.
- Keep each probe light. A `search_count` on non-stored computed picking fields
  (`products_availability_state`, `show_check_availability`) over 110k rows timed out the 300 s
  sandbox. `stock.picking.type` `count_picking_*` fields are a cheap per-type summary.
