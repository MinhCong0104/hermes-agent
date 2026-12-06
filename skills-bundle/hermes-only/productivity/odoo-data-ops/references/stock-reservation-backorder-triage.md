# Triaging "won't validate / forces a backorder" on Odoo stock pickings

Shape of the request: user sends a screenshot of a picking and says *"không validate được,
đang bắt tạo backorder"*. They want the **stock cause**, not a UI walkthrough. Diagnose over
XML-RPC; never guess from the screenshot alone.

## The one distinction that decides everything

Odoo refuses to validate in full when `stock.move.quantity < product_uom_qty`. There are two
completely different reasons for that, and they need opposite remedies:

| | `forecast_availability` | Cause | Fix |
|---|---|---|---|
| **A — reservation lag** | ≥ qty needed | stock exists but the move never re-reserved | `action_assign` (UI: *Kiểm tra tồn kho*) |
| **B — genuinely negative stock** | < 0 | quant is negative; goods left without an inbound | inventory adjustment or a real `IN` receipt |

`forecast_availability` on `stock.move` is the discriminator. Read it in the same
`search_read` as `quantity`/`product_uom_qty` — one call separates the whole population.

Classic trigger for (A): `stock.picking.type.reservation_method = 'at_confirm'`. Orders
confirmed at 03:41 reserve nothing; the 10 000-unit receipt lands at 03:51; every earlier
picking stays at `quantity = 0` forever until something re-runs the reservation. Compare
`stock.picking.scheduled_date` against `stock.quant.in_date` to prove it in one line.

## Triage script shape

```python
pk = m.execute_kw(DB,uid,P,'stock.picking','search_read',
    [[('state','in',['assigned','confirmed','waiting'])]],
    {'fields':['id','name','state','picking_type_id','origin','location_id']})
mv = m.execute_kw(DB,uid,P,'stock.move','search_read',
    [[('picking_id','in',[r['id'] for r in pk]),('state','not in',['done','cancel'])]],
    {'fields':['picking_id','product_id','product_uom_qty','quantity',
               'forecast_availability','location_id','state']})
short = [r for r in mv if (r.get('quantity') or 0) < r['product_uom_qty'] - 0.001]
```

Then aggregate **by product**, and separately **by (picking_type, source location, product)**.
The second grouping is what reveals that the same product is short at `WH/Tồn kho` (PICK step)
and at `WH/Đầu ra` (OUT step) for different reasons — a two-step `pick_ship` warehouse has the
same SKU sitting in two locations with independent quants.

Odoo 18 field notes:
- `stock.move.quantity` is the done/reserved qty (`qty_done` is gone).
- `stock.location` has **no** `should_bypass_reservation` field — reading it raises
  `ValueError: Invalid field ... on model 'stock.location'` and aborts the whole call.
- `product.product.free_qty` can *exceed* `qty_available` on `type='service'` /
  `is_storable=False` combo products — those never reserve at all, so never count them as
  a shortage. Read `type` + `is_storable` before drawing conclusions from qty fields.
- Aggregate `stock.quant` yourself per `location_id`; the product-level `qty_available` sums
  every internal location and hides that one of them is negative.

## Negative-quant arithmetic the user actually wants

For each blocked product report three numbers, not one:

```
tồn hiện tại (quant.quantity - reserved)   e.g. -303
nhu cầu còn lại trên các phiếu đang mở     e.g.    9
nhập tối thiểu = max(0, nhu cầu - khả dụng)         312   <- unblocks every picking
nhập để tồn về 0 = max(0, -tồn)                     303   <- pickings stay stuck
```

Present both totals and recommend the first; the difference (here 16 units across 6 SKUs) is
exactly the set of pickings that stays blocked if they only zero the balance.

## Writing the inventory adjustment (when the user has approved it)

`stock.quant.write` hits the same deny-all record rule as `sale.order` on this fleet, so it goes
through `ir.actions.server`. Do **not** write `quantity` directly — set `inventory_quantity` and
call `action_apply_inventory()`, which is what produces a proper adjustment move:

```python
TARGET = {634: 9697.0, 636: 9933.0}          # {quant_id: new value}
code = f"""
tg = {TARGET}
Q = env['stock.quant'].sudo()
for qid, val in tg.items():
    q = Q.browse(qid)
    q.write({{'inventory_quantity': val}})
    q.action_apply_inventory()
env.cr.commit()
"""
```

Snapshot the BEFORE rows (`quant_id, product, quantity`) in a separate earlier call — that print
is the only manual rollback reference, since the adjustment writes a valuation entry.

Verify with **two** numbers, not one: (a) re-`read` every quant id and print the list of
`abs(actual - expected) > 0.001` (expect empty), and (b) `search_count` of remaining negative
quants **within the scope the user named** (expect 0). One alone doesn't prove coverage.

## "Thêm 10.000" is ambiguous — always resolve before writing

A bare *"thêm số lượng 10000"* has two incompatible readings, and the wrong one silently writes
different numbers to every SKU:
- **A1** — add 10 000 to the current balance → `−303` becomes `9 697`
- **A2** — set the balance to 10 000 → everything becomes `10 000`

Show the concrete resulting number per product for both, then ask. (User picked A1.) Same class
of question as *nhập tối thiểu* vs *nhập để tồn về 0* above — never infer, the arithmetic differs.

## Root cause of the negative quants: combos configured as storable

The adjustment is a bandage. When the user says *"các sản phẩm là combo anh chỉ muốn trừ tồn sản
phẩm chính"*, the actual bug is a product-configuration one.

**Check which combo mechanism the tenant actually uses before proposing anything** — do not reach
for `mrp.bom` phantom BOMs by reflex:

```python
m.execute_kw(DB,uid,P,'mrp.bom','search_count',[[]])                      # 0 -> BOM unused
m.execute_kw(DB,uid,P,'ir.module.module','search_read',
             [[('name','ilike','pack')]],{'fields':['name','state']})
# fabico: product_pack / sale_product_pack / purchase_product_pack /
#         stock_product_pack / sale_stock_product_pack  -> all installed
```

This fleet uses **`product_pack` (OCA)**. The combo→component table already exists in
`product.pack.line` (`parent_product_id`, `product_id`, `quantity`) with `pack_ok`,
`pack_type='detailed'`, `pack_line_ids`, `used_in_pack_line_ids` on `product.template`. Never
rebuild that mapping by parsing product names — read it.

The bug: a combo with `pack_ok = True` **and** `is_storable = True` is decremented twice — the
pack explodes into components *and* the combo SKU itself is deducted, while nothing ever receives
the combo SKU. Hence the slow drift negative. The control group proving the diagnosis: the handful
of combos with `is_storable = False` have no negative quants.

```python
# misconfigured  <=>  pack_ok == True and is_storable == True
```

Fix = set `is_storable = False` on every `pack_ok = True` product; leave the base SKUs
(`pack_ok = False`) alone. State these three consequences before writing:
- flipping `is_storable` on a product with historical moves may be refused or skew valuation →
  do one product first, confirm, then batch the rest;
- the padding stock just added to combo SKUs becomes meaningless → offer to zero it in the same pass;
- already-open pickings keep their old combo moves; changing the flag does not rewrite them.

- `product.template.type` in Odoo 18 is `['consu','service','combo']`; **`is_storable`** is the
  flag that decides whether stock is deducted. `type='consu'` does **not** imply "no stock impact".
- `stock.quant.available_quantity` isn't always readable — compute
  `quantity - reserved_quantity` yourself.
- Filter by warehouse with `('location_id.complete_name','like','SMHFB%')`. This fleet has four
  warehouses (TTYS/YASU, TTWH/KAMA, TTWHC/KAMA CARE, SMHFB/Fabico); when the user says *"chỉ kho
  SMHFB thôi"*, do not touch the others even when their negatives are far larger.
- "Còn sản phẩm nào thiếu tồn không" has two answers — (1) shortages **blocking open pickings**
  (small, actionable now) and (2) **negative quants with no demand yet** (large, latent). Give both
  as separate tables; answering only one reads as missing the question.

## Take the product id from the picking's moves, never from a name search
`product.product ilike 'X9000 - Buy 1'` returned `[FBC] X9000 - Buy 1 (Resale)` (id 219, +997) instead
of the blocked `[FBC] X9000 - Buy 1` FABICO (id 116, −102). Read `product_id` + `location_id` from the
named pickings' `stock.move`, and guard inside the server action
(`if q.product_id.id != 116 or q.quantity != -102: raise UserError(...)`) so a stale id can't write.

## After the adjustment: re-reserve, then report
Run `action_assign` on every picking with a waiting move for that product+location, not just the
two the user named. Report: quant before → after (+ reserved), short pickings for that product
N → 0, the named pickings now `assigned`, and the remaining system-wide short count (other causes).
*"1 thêm nhiều tồn hơn nữa"* on the minimum-qty option meant a round buffer (+10 000, reading A1).
Receipts left `assigned` for months inflate `forecast_availability`; name them as the reason the
forecast says "available" while the quant is negative.
Unreadable screenshot of "2 phiếu thiếu tồn": assume the most recently written short pickings, say
which in one line, and give the full diagnosis in the same turn.

## Reporting rules for this user

- Lead with the mechanism in one or two lines (timestamps that prove the reservation lag),
  then the two-group table. No UI tutorial.
- Give the exact counts: *"576 phiếu đang mở, 46/65 trong dải anh nêu bị thiếu, 33 thuộc
  nhóm A"*. Round numbers read as guesses.
- When the user names a range (`SMHFB/PICK/04987 -> SMHFB/PICK/05051`), rebuild the list with
  a zero-padded f-string and report **found N/M** before analysing.
- End with numbered options and **stop**. Anything touching hundreds of production pickings —
  even the idempotent `action_assign` — waits for an explicit go. The user replies with the
  option number.
- Inventory adjustment is not idempotent: it writes a valuation entry and cannot be undone by
  one button. Say so before proposing it, and offer the `IN` receipt as the by-the-book
  alternative.
