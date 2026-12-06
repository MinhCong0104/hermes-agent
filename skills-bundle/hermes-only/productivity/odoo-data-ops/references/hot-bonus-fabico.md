# "Tại sao đơn không nhảy hot bonus" — fabico (crm.upcare.cloud)

Code: `fata_extension/models/sale_order.py` (`_compute_hot_bonus`, `_get_hot_bonus_config`,
`_is_fully_paid`), config models in `fata_extension/models/hot_bonus_config.py`.

## Mechanism (check in this order)
1. `_is_fully_paid`: `summary_state == 'completed'` AND `accounting_status == 'reconciled'`, else 0.
2. Config lookup `hotbonus.configuration`: same `crm_system_id` (+ `crm_group_id` if set), prefer
   `team_ids` containing the order's team, then team-less, then drop group. Archived configs are skipped.
3. Per line: first `hotbonus.configuration.line` (sorted `combo_quantity desc`) where
   `product_id == combo_product_id` and qty >= `combo_quantity`; bonus = `bonus_amount * qty`.
   **`active=False` lines are invisible** (`line_ids` respects active_test) → order gets 0.

## Fast diagnosis (one RPC script)
- Read the orders: `summary_state, accounting_status, hot_bonus, is_bonuses, erpx_crm_system_id,
  crm_group_id, team_id, order_line` + line `product_id, product_uom_qty`.
- `hotbonus.configuration.line` search on the line products with `context active_test=False` —
  an archived line shows up only this way. Read its `write_date/write_uid` = who/when turned it off.
- Population proof: count completed+reconciled orders with that product split by `hot_bonus>0` vs `=0`,
  and the latest `date_order` that still has a bonus → matches the archive date.
  (Observed: line 42 `X9000 - 3 GET 1` 0.5$, archived 18/07/2026 by FBC - Lê Hải; 741 with bonus, 1166 at 0.)

## Fix
- Re-enable: plain RPC `write([[line_id],{'active':True}])` works (no server action needed).
- Old orders do NOT recompute by themselves — recompute via temp `ir.actions.server`:
  `env['sale.order'].sudo().browse(ids).recompute_hot_bonus_for_all()` + `env.cr.commit()`; `run`
  may fault `cannot marshal None` = success; unlink action; read back `hot_bonus`.
- Before mass recompute, ask: the archive may be deliberate (ask the person in `write_uid`).
- **If the user then turns the line off again**: already-recomputed orders keep their value only until
  the next recompute (any change to summary_state / accounting_status / journal_name / lines, or the
  accountant's "recompute hot bonus" action) → they drop back to 0. Say so; suggest marking
  `is_bonuses` (accountant group only) if they must keep it.

User pattern seen: enable → recompute specific orders → send more order codes one by one → disable again.
Treat each follow-up order code as "same treatment" without re-asking.
