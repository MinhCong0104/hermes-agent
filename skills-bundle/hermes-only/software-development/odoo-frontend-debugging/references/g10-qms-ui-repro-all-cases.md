# g10-qms: reproduce a data bug through every UI path ("1,2,3 toàn bộ trường hợp")

Trigger: user reports a stored field in a wrong state ("xoá hết move.line mà picked vẫn True"),
asks to cover all cases and to debug in a browser (`orca-cli`), and says not to touch prod yet.

## Order of work
1. **Read the core compute first.** `stock.move.picked` (`addons/stock/models/stock_move.py:261`) is
   compute+store+inverse, depends on `move_line_ids.picked` and `state`. Removing every line *should*
   reset it, so the bug is in how the record was made, not in the unlink.
2. **Measure prod read-only** (`/web/dataset/call_kw` as admin): count stuck rows
   (`picked=True, move_line_ids=False, state not in done/cancel`), group by picking/type, and compare
   `create_date` vs `write_date` of picking, moves and lines. Equal timestamps = one write, no later
   deletion — that kills the "user deleted rows" theory before any UI work.
3. **Check the "taken elsewhere" angle:** for the stuck product at the move's source, list quants with
   `reserved_quantity>0` and which open picking holds them. Here the 9 rolls were reserved by
   `VTHH/XSX/00082/01` a day before the stuck picking was created.
4. **Shell matrix** (`odoo shell` in the throwaway container, `env.cr.rollback()` at the end): unlink,
   picking `Command.delete`/`Command.clear`, move-side delete, `do_unreserve`, then the suspected
   creator path (moves created with `picked=True`, lines only for free rolls). Print `CASE <label> ...`
   lines and grep them.
5. **UI matrix** — one labelled case per user path, DB state read after each:
   new vs saved picking × delete some/all × with/without operation lines × one move per roll ×
   Check availability × Validate with rows deleted × roll held by another picking. Report as a table
   (thao tác → `picked`), then the path that does reproduce it.

## Browser setup that works
- Seed with `odoo shell`: an internal type copied from `wh.int_type_id` with `show_operations=True`,
  a material with a `product.color`, packages with `material_id`, `roll_number`, `state='in_stock'`,
  quants placed with `_update_available_quantity(..., package_id=pkg)`, and a `vi_VN` user with
  `stock.group_stock_manager`, `stock.group_tracking_lot`, `stock.group_stock_multi_locations`,
  `g10_access_management.{wms_user,qms_user,qms_technical}`.
- Copying `int_type_id` can yield an **archived** type: `UPDATE stock_picking_type SET active=true`.
- The g10 "Cuộn số" picker (`stock_quant_package_id`) is filtered by `domain_stock_quant_package`:
  needs the row's `product_color_id` set, the package colour = material colour, `state='in_stock'`,
  and an operation line on the picking (the colour domain is `parent.color_ids` from the moves).
  Options read `"<roll_number> - <colour> - <qty>"`.
- Reset between cases: cancel open TDVT pickings in a `reset.py` so rolls are free again.
- `orca-cli` (Linux: `orca-ide`; load `orca-ide skills get orca-cli --reference browser.md`) for
  login, snapshot/console/network. For a long scripted matrix use Playwright with the cached
  Chromium (`executable_path=~/.cache/ms-playwright/chromium-<rev>/chrome-linux64/chrome`); if an
  Orca tab stops drawing frames, `tab switch` + `reload` it, or move the matrix to Playwright.

## Playwright pitfalls on the Odoo 18 form
- Never `wait_for_load_state('networkidle')` — the bus websocket keeps it busy. Wait until
  `.o_loading_indicator, .o_blockUI` are gone, plus a short pause.
- x2many widgets are not always `<div>`: use `.o_field_widget[name=<field>]`.
- `has_text='Hoạt động'` also matches the "Hoạt động chi tiết" tab — pick tabs by exact text.
- Detailed-operations list is `editable="top"`: new rows go first; click the list `thead` to leave
  the row so its onchange values commit before adding the next one.
- Fields with two column variants (`column_invisible` per type code): select `:visible` / `offsetParent`.
- Hidden buttons exist in the DOM (`o_form_button_cancel`, `d-none` Ok in dialogs): always `:visible`.
- Header button labels on vi_VN internal pickings: "Kiểm tra tình trạng còn hàng", "Xác nhận"
  (= validate), "Hủy". "Đánh dấu cần làm" is not shown for this flow.
- Save error `FileNotFoundError ... pytz/zoneinfo/Asia/Saigon` is the test image lacking the browser
  tz: `ln -s Ho_Chi_Minh /usr/share/zoneinfo/Asia/Saigon` inside the container.
- On an exception, screenshot `<case>-ERROR.png`, print the script line that failed, discard, continue.

## Finding for `picked` (Nov 2026)
No UI deletion path leaves `picked=True` with 0 lines. Reproduced only when moves are **created with
`picked=True`** and lines are created only for free rolls (a roll held by another picking gets a move
with no line). Check availability / Unreserve / Validate never clear it. Prod pickings matching this
carry note "note something" (likely the scan app via `g10_json2_api`, which exposes
`stock.picking.create`). Validate skips qty-0 moves, so stock is not wrong; the flag/reports are.
Fix options offered: app stops sending `picked`, or server resets it after create; then clean prod
rows only when the user approves.

**User chose "2" (server guard) → MR !1743.** In `g10_stock/models/stock_move.py`:
```python
@api.model_create_multi
def create(self, vals_list):
    moves = super().create(vals_list)
    moves.filtered(lambda m: m.picked and not m.move_line_ids and not m.quantity
                   and m.state != 'done').picked = False
    return moves
```
Safe because: core `_action_done` only processes picked moves with qty, `_pre_action_done_hook`
re-picks all moves when none is picked but some have qty, and the g10/core inventory moves created
with `picked: True` (split package, cancel split, quant revert, scrap) carry their lines in the same
create or get them right after via `_action_done` on a move that already has qty. Grep
`'picked': True` in core + g10 before changing this guard.

## Prove the test catches the bug (base fails, fix passes)
`run_g10_tests.sh` archives a git ref, so the "base + only the new test" run needs a ref:
```bash
git branch -f hermes-verify-base upstream/dev
git worktree add -q /tmp/hermes-verify-wt hermes-verify-base
cp g10_stock/tests/test_<new>.py /tmp/hermes-verify-wt/g10_stock/tests/
printf 'from . import test_<new>\n' >> /tmp/hermes-verify-wt/g10_stock/tests/__init__.py
git -C /tmp/hermes-verify-wt add -A && git -C /tmp/hermes-verify-wt -c user.name=v -c user.email=v@v commit -qm "test only"
# background: base must FAIL, fix must PASS
bash run_g10_tests.sh hermes-verify-base /g10_stock:<TestClass>; bash run_g10_tests.sh <fix-sha> /g10_stock full
git worktree remove --force /tmp/hermes-verify-wt && git branch -D hermes-verify-base
```
Quote both results in the MR body ("on dev + new test: fails `True is not false`; on branch: 0 failed of 79").
Data cleanup of rows already stuck on prod stays a separate, approved step.
