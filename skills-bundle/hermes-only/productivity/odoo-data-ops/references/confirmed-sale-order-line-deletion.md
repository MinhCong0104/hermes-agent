# Deleting a confirmed sale order line

Use this reference when `sale.order.line.unlink()` is blocked after order confirmation and the user asks for direct SQL.

## 1. Classify the failure correctly

A malformed local script, shell quoting error, timeout, or connection failure is **not** proof that the tenant is read-only. Report the actual error and retry with a minimal corrected probe. Only an authenticated RPC/SQL permission denial establishes a read-only or ACL boundary.

## 2. Preflight dependencies

Resolve the database line ID from the order code, then read all of these before any write:

```sql
SELECT sol.order_id, sol.product_uom_qty, sol.qty_delivered,
       sol.qty_invoiced, so.state
FROM sale_order_line sol
JOIN sale_order so ON so.id = sol.order_id
WHERE sol.id = $1;

SELECT sm.id, sm.picking_id, sm.state, sm.product_uom_qty,
       sm.move_dest_id
FROM stock_move sm
WHERE sm.sale_line_id = $1
ORDER BY sm.id;

SELECT count(*)
FROM account_move_line_sale_line_rel
WHERE sale_line_id = $1;

SELECT count(*)
FROM stock_move_line sml
JOIN stock_move sm ON sm.id = sml.move_id
WHERE sm.sale_line_id = $1;
```

Also inspect descendants through `stock_move.move_dest_id`; a move may remain operationally linked even when it does not carry `sale_line_id` directly.

## 3. Decision rule

- Draft line, no downstream rows: prefer ORM `unlink`.
- Confirmed line, no deliveries/invoices: direct SQL may be acceptable after explicit consent, in one transaction, followed by parent-total recomputation and fresh RPC verification.
- Any `done`/`assigned` stock move, stock move line, invoice line, or downstream move: **do not merely `UPDATE stock_move SET sale_line_id = NULL` and delete the line**. That destroys delivery traceability and can leave stock, picking, invoice, COD, receivable, and order-total data inconsistent.
- User consent permits a destructive operation but does not make an orphaning SQL statement safe. Require an approved business reversal plan: reverse/cancel stock effects, reverse invoice effects if present, then delete through ORM from a valid state where possible.

Setting `product_uom_qty = 0` is not a safe substitute when `qty_delivered > 0`; it creates an over-delivered line and stale totals.

## 4. Narrow raw-delete transaction

Use only when preflight proves no operational dependency and the user explicitly accepts the data loss:

```sql
BEGIN;

-- Optional invariant guard; adapt allowed states to the tenant.
DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM stock_move WHERE sale_line_id = $1
  ) OR EXISTS (
    SELECT 1 FROM account_move_line_sale_line_rel WHERE sale_line_id = $1
  ) THEN
    RAISE EXCEPTION 'confirmed sale line still has downstream dependencies';
  END IF;
END $$;

DELETE FROM sale_order_line WHERE id = $1;

COMMIT;
```

If a tenant intentionally stores fulfilled moves with `sale_line_id = NULL`, nulling that FK must be an explicit, reviewed data-retention decision—not an automatic cleanup step.

## 5. Verify after raw SQL

Use a fresh RPC request, not the same database cursor:

- target line is absent;
- parent `order_line` no longer contains the ID;
- no linked stock/invoice rows were orphaned;
- parent stored totals and COD/receivable fields remain correct;
- remaining pickings and quantities still reconcile.

Raw SQL does not recompute Odoo stored computed fields. Recalculate every affected stored field or use a verified tenant-supported recompute path before committing.

## 6. Provenance check

Before deletion, capture:

```python
fields = ['id', 'order_id', 'create_uid', 'create_date',
          'write_uid', 'write_date']
```

Read the parent order with the same fields and resolve both `create_uid` values through `res.users`. Equal `create_uid` and `create_date` strongly indicate common creation, but identical second-resolution timestamps alone do not prove the same transaction or UI action. Account for server timezone and timestamp precision.
