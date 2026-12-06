# Bulk-changing a product field that drives stored computes on open sale lines

Verified on `accounting-new.coreventure.vn` (DB `odoo18-accounting`, 45 companies, 86k products,
200k open SO lines): "đổi chính sách xuất hoá đơn của sản phẩm về số lượng đã giao".

## Recon first, then a numbered scope menu
- `xmlrpc/2/db.list()` may be enabled → one DB, authenticate.
- **Never `search_read` 80k+ rows over XML-RPC** — the response is truncated
  (`ExpatError: unclosed token`). Count with `read_group(domain, [field], [groupby...], lazy=False)`.
- Report: per type counts (`consu` vs `service`), existing `ir.default`, and how many open
  `sale.order.line` are `invoice_status='to invoice'`. Then offer: goods only (+ default for new) /
  all incl. services (services have no deliveries → manual delivered qty) / default only / pilot one
  company. User picked goods only.

## Facts that matter (Odoo 18 `sale`)
- `product.template.invoice_policy` is `compute='_compute_invoice_policy'`, `store=True`,
  `readonly=False`, depends on `type` — plain ORM `write` works; admin had the right.
- Default for new products = `ir.default.set('product.template','invoice_policy','delivery')`
  (company_id False = all companies); Settings' `default_invoice_policy` reads it back.
  Verify with a real `create` + `unlink` in a server action — `PT.new({...})` returned `order`
  (compute ran before the default), while `default_get` and real `create` returned `delivery`.
- **Changing the product does NOT recompute existing lines.** `sale.order.line.qty_to_invoice`,
  `invoice_status`, `untaxed_amount_to_invoice` are stored and stay stale (180k undelivered goods
  lines still "to invoice"). Say this explicitly and offer the recompute as its own step.

## Execution pattern
1. Pilot 50 then 500 records, time them (0.7 s / 1.4 s here), then 2,000-record batches via RPC with
   a 270 s wall-clock guard (execute_code has a 5-min limit); re-`search_count` the remaining domain
   at the end — the domain itself is the resume cursor.
2. Recompute stale lines inside a server action, batch 5,000, the domain again as cursor:
```python
lines = SOL.search(DOMAIN, order='id', limit=5000); orders = lines.order_id
env.add_to_compute(SOL._fields['qty_to_invoice'], lines); lines.flush_recordset(['qty_to_invoice'])
env.add_to_compute(SOL._fields['invoice_status'], lines)
env.add_to_compute(SOL._fields['untaxed_amount_to_invoice'], lines)
lines.flush_recordset(['invoice_status', 'untaxed_amount_to_invoice'])
env.add_to_compute(SO._fields['invoice_status'], orders); orders.flush_recordset(['invoice_status'])
env.cr.commit()
```
   Create the action once and `run` it in a loop (~5 s/batch, 37 batches); unlink in `finally`.
   Precondition worth checking first: lines with `qty_invoiced>0` would go negative — here 0.
3. Verify with an invariant, not a sample: SQL count of goods lines where
   `abs(qty_to_invoice - (qty_delivered - qty_invoiced)) > 0.0001` must be 0; report before/after
   counts of `to invoice` lines split by product type.
