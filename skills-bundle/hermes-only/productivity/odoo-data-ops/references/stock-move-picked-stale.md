# `stock.move.picked` stays True after every move line is deleted

User report shape: "trên stock.move có field picked … nếu sinh ra stock.move.line thì picked = True,
nhưng xoá hết stock.move.line thì vẫn True, không về False".

## Core mechanism (Odoo 18, `addons/stock/models/stock_move.py:261`)
```python
@api.depends('move_line_ids.picked', 'state')
def _compute_picked(self):
    move.picked = move.state == 'done' or any(ml.picked for ml in move.move_line_ids)
```
`picked` is compute + stored + `readonly=False` with an inverse that writes `move_line_ids.picked`.
A new move line inherits `picked` from its move (`stock_move_line.create`, around line 354), and a
line created on the picking that links to an existing move sets `picked=True` if that move is picked.
So deleting every line **does** recompute to False in core. Don't promise a code bug before
reproducing it.

## Reproduction matrix (ran on `upstream/production`, with `stock` only and with `g10_stock`)
| Path | Lines left | picked | Meaning |
|---|---|---|---|
| `move_line_ids.unlink()` | 0 | False | core works |
| `picking.write({'move_line_ids': [Command.delete(id)...]})` (form trash + save) | 0 | False | core works |
| `move.write({'move_line_ids': [Command.delete(...)]})` | 0 | False | core works |
| `picking.write({'move_line_ids': [Command.clear()]})` | 1 | True | clear only unlinks from the picking; line still on the move → correct |
| `picking.do_unreserve()` | 1 | True | core keeps picked lines on purpose → correct |

Run the matrix in `odoo shell` on a throwaway DB with `env.cr.rollback()` at the end; print both
the ORM value and `SELECT picked FROM stock_move` so a cache artefact can't fool you.

## Find the real records on prod first
```python
dom = [('picked','=',True), ('move_line_ids','=',False), ('state','not in',['done','cancel'])]
```
G10 prod (16/11/2026): 17 moves on 2 pickings (`VTHH/TDVT/00118`, `VTHH/TDVT/00071`,
"Thay đổi vị trí trong kho", user "Kho VTHH"). On 00118, picking and all moves had
`create_date == write_date`, so everything happened in **one save of a new picking**:
lines added on the form created moves (inheriting picked) and most lines vanished in that same
save. That is the path to reproduce next, not "delete lines on a saved picking".

## Form-based repro pitfalls
- `Form(env['stock.picking'], view='stock.view_picking_form')` raises
  `can't write on invisible field 'location_id'` unless the picking type is set first
  (`default_picking_type_id` in context is not enough for the `invisible` eval on a new record;
  set `f.picking_type_id = ptype` before the locations, or use the g10 form view).
- `move_line_ids_without_package` is not in the core form unless `show_operations` is on, and is
  read-only in g10's form in some states (`field ... is not editable`). Prefer writing the same
  commands the web client sends (`picking.write({'move_line_ids': [...]})`) over `Form`.

## Reply shape
1. Lead with "core already recomputes; not reproduced yet" plus the matrix.
2. Give the prod blast radius (count, pickings, creator, timestamps).
3. Ask how the user deletes (saved vs new picking, scan vs manual vs "check availability",
   trash per row vs unreserve).
4. Offer, separately and pending approval: a data fix (`picked=False` on moves with no lines, not
   done/cancel) and a guard in code. Say the guard alone only patches the symptom.
