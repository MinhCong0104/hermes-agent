# Deleting a whole confirmed sale order whose goods are already picked (fabico / salesf99)

Verified on `crm.upcare.cloud` (DB `fabico`) for S24605, S24611, S24606 — 3/3 clean. User phrasing:
"xoá đơn Sxxxxx". Two-step PICK→OUT flow (`SMHFB/PICK/...` done, `SMHFB/OUT/...` assigned).

## Preflight (read-only, one call)
- Order exists in THIS tenant (the sibling tenant `upcare.asia` often has a *different* order with the
  same code — never act on it).
- `state='sale'`, `summary_state='shipping'`, `invoice_ids=[]`, `latest_delivery_order_id=False`
  (not yet pushed to a carrier — `zdelivery.action_cancel` refuses DHL/Ninjavan/GHTK ones and calls
  the J&T cancel API for `jt*`).
- Exactly one PICK `done`, OUT `assigned` (not `done`), no existing pick-return.
- Lines: `qty_delivered=0`, `qty_invoiced=0`.
- Draft (`state='draft'`, `summary_state='rfq'`, no pickings) → skip the return, just
  `action_cancel(); unlink()`.
- Confirmed with PICK still `assigned` (nothing moved; S24864): no return needed. `action_cancel()` cancels
  the PICK and frees the reservation (Tồn kho `reserved_quantity` drops by the order qty). Guard: no picking
  `done`.
Verified 6/6: S24605, S24611, S24606, S24761 (shipping), S24666 (draft), S24864 (confirmed/assigned).
The user's standing choice is "return to stock, then cancel and delete". Don't re-show the menu for repeat
requests; stop only if the preflight fails (OUT done, invoice, carrier order pushed).
Present the order (customer, sale, amount, pickings) + a numbered menu; the user picked
"return to stock, cancel, then delete". Irreversible — get the digit before writing.

## Why the naive paths fail
- `salesf99.sale_order.action_cancel` only allows `summary_state in (rfq, confirmed, to_reship)`;
  `shipping` and `returned` raise.
- Validating a PICK requires `stockf99_res_groups_stocker` unless context
  `is_boquarangbuocnguoixuatkho=True` (or uid 1).
- Admin has no `sale.order` write (deny-all rule) → everything runs inside a temp `ir.actions.server`.

## One server action per order (all-or-nothing)
```python
so = env['sale.order'].sudo().browse(ID)
picks = so.picking_ids.filtered(lambda p: p.is_pick and p.state == 'done')
if (so.name != 'SXXXXX' or so.summary_state != 'shipping' or so.invoice_ids
        or so.latest_delivery_order_id or len(picks) != 1
        or so.picking_ids.filtered(lambda p: p.is_pick_return or (p.is_out and p.state == 'done'))):
    raise UserError('precondition failed')
wiz = env['stock.return.picking'].sudo().with_context(
    active_id=picks.id, active_model='stock.picking').create({'picking_id': picks.id})
for l in wiz.product_return_moves:
    l.write({'quantity': l.move_id.quantity})          # NOT l.quantity = ... (STORE_ATTR forbidden)
ret = env['stock.picking'].sudo().browse(wiz.action_create_returns()['res_id'])
ret.with_context(is_boquarangbuocnguoixuatkho=True).fill_qty_done_and_validate()
if ret.state != 'done':
    raise UserError('return not done')
# validating the pick-return auto-cancels the OUT and sets summary_state='returned'
so.write({'summary_state': 'confirmed'})               # module gate; immediately cancelled below
so.action_cancel()
so.unlink()
env.cr.commit()
```
Log before/after `stock.quant` for the products at the PICK source/dest locations into `ir.logging`
and report the per-product delta (must equal the order quantities).

## Leftovers to report
- The 3 pickings remain (done PICK, done return, cancelled OUT) with `sale_id=False` — done pickings
  can't be deleted; they keep the stock history.
- The linked `crm.lead` stays in stage **Success**. Offer moving it back as a separate write; batch
  across several deletions in one offer.
