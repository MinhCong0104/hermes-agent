# g10-qms: triaging a row from the WMS Issuelist sheet

Trigger: "check cho anh issue line N" plus a Google Sheet link
(`1D0IyI8DUTnFl5cNJ1l9hUE3O3TtisNQ7VtReJfSbhKc`, tab `WMS Issuelist`, gid 374705890).

## Read the rows
- `gws sheets spreadsheets get` with `fields=sheets.properties(sheetId,title)` maps gid → tab name.
- `gws sheets +read --spreadsheet <ID> --range "'WMS Issuelist'!A1:Z1"` gives the header. The
  columns are: area, level, type, reporter, date, Backend/Frontend, screen, report name,
  **content**, PIC, DEV status, DEV deadline, TEST deadline, TEST status, notes.
  Then read `A<N>:Z<N>`.
- Screenshot links are `prnt.sc/<id>` (a Lightshot HTML page). Open it with `browser_navigate`, then
  call `browser_get_images`. The real PNG is at `img.lightshot.app/<hash>.png`, and that URL is
  the one to pass to an image tool.

## Check the spec against code and prod before planning
Issue text is written by the BA/PM, so model and field names are approximate. Verify every name:
- `mrp.product.material` is really **`mrp.production.material`** ("NPL theo Lệnh SX",
  `g10_veston_production`). It has `production_id`, `product_id`, and related id_code/color/uom
  fields, and **no quantity**. Read it via `mrp.production.production_material_ids`.
- `mrp.stock.request` is really **`stock.request`**. `request_type` is one of incoming / outgoing /
  `outgoing_production`. The picking links to it through `stock.picking.request_id`.
- The "Xuất sản xuất" picking types are `code='internal'`, `sequence_code='XSX'`, and there is one
  per company (11 on prod, xmlids under `__export__`). Select them by `sequence_code`, not by id.
- `stock.picking.mrp_production_ids` (m2m "Manufacturing Orders") already exists on the form.
  Reuse it instead of adding a new MO field.
- The `product.category.ignore_bypass_reservation` filter is on 280 of the 281 material
  categories, so it barely filters anything. Say so.

Quantify on prod with read-only RPC: row counts per company, how many records are linked vs not
linked, and how existing pickings of that type look (moves with `product_uom_qty`; move lines appear
only after reservation or a roll scan).

## Report shape
For each row, give:
1. What the issue asks, one line.
2. A spec-vs-reality table (wrong names, existing fields, data facts).
3. Numbered questions for the reporter.
4. A proposed default for each question, so the user can approve them all at once.

## Flow the user confirmed (row 356, "Lấy dữ liệu sản xuất")
1. The user creates the picking by hand with type "Xuất sản xuất".
2. They pick the MO(s).
3. A button creates lines for each `product_id` in `mrp.production.material` whose category has
   `ignore_bypass_reservation`.

The user said "move.line", but the existing XSX pickings carry one `stock.move` per NPL with a
requested qty. Move lines are per roll and are only created after reservation or a scan. Before
coding, settle which one to create and where the quantity comes from, because the material table
has no qty.

**Answer given: `stock.move`, quantity 0.** Shipped as MR !1723 (`[ADD]: load production materials
button on Xuất sản xuất transfers`). One row per MR. Row 357 was first left waiting (an eager branch
was deleted); when the user then said "tiếp", it was built on the proposed defaults (see below).

## Shipping a new-feature row (pattern from row 356)
- **Which module:** the one that defines the model the feature reads. `mrp.production.material`
  lives in `g10_veston_production`, so the `stock.picking` extension went there, not in `g10_stock`.
  New file `models/stock_picking.py` (inherit both `stock.picking.type` and `stock.picking`), plus
  `views/stock_picking_views.xml` that inherits the g10_stock views by xmlid
  (`g10_stock.dwp_view_picking_form_inherit`, `g10_stock.vdx_view_picking_type_form`) and anchors
  on an existing g10 button/field.
- **Picking-type gate: `picking_type_code`, not a flag (final, MR !1726).**
  - !1723 first added a boolean `is_outgoing_production` on `stock.picking.type`, a related field on
    the picking, and a checkbox in the "Picking type extensions" page. That meant ticking 11 types by
    hand after deploy.
  - The user then asked "ẩn button chỉ cần theo picking.type code=mrp_operation". After being shown
    that the XSX types are `internal` and `mrp_operation` has 0 pickings, they chose "mrp_operation
    hoặc internal, bỏ cờ".
  - Final shape: the view uses
    `invisible="picking_type_code not in ('mrp_operation', 'internal') or state != 'draft'"`, and the
    method raises `UserError` for any other code. The flag, the related field and the type-form view
    are deleted.
  - Note in the MR that the button now shows on every draft internal transfer, not only XSX.
  - Removing a field: prove with `scripts/verify_g10_upgrade.sh` (install the base that still has the
    field, then `-u` to the new ref) that the `ir.model.fields` row, the view and the DB column are
    gone. A fresh `-i` can't show this.
- **No migration by default.** A `post-migrate.py` that auto-set a flag was removed on request
  ("tại sao cần thêm migrate" → "bỏ đi em"). If one seems needed, propose it with the reason and let
  the user choose.
- **Button method:** `ensure_one`; require an allowed `picking_type_code`, `state == 'draft'` and
  the selected MOs; take
  `production_material_ids.product_id`, filter the category flag, subtract
  `self.move_ids.product_id` (so pressing again only adds new materials, and duplicates across MOs
  collapse), create the moves with the picking's locations/company, and raise a `UserError` when
  nothing new is found. Hide the button with `invisible="picking_type_code not in (...) or state != 'draft'"`.
- **Translations: not in the feature MR.** The user had the `vi.po`/`.pot` edits removed from MR
  !1723 ("bỏ dịch file po, pot ở MR đi"); the UI shows English strings until the translation flow
  (`.weblate`) picks them up. If explicitly asked to translate, note that `msgfmt -c` passing proves
  nothing; check in the DB. Odoo 18's `PoFileReader`
  merges the module `.pot` into the `.po`, and **entries missing from the `.pot` are not loaded**.
  An earlier push shipped vi.po entries only, and the UI stayed English. Every new string needs:
  1. An entry in **both** `i18n/vi.po` and `i18n/<module>.pot` (pot: same occurrences, empty msgstr).
  2. For `UserError`/`_()` strings in Python, the extra comment line `#. odoo-python` above
     `#: code:addons/<module>/models/x.py:0`. Without it the code string is not loaded.
  3. Field label → `model:ir.model.fields,field_description:<module>.field_<model>__<field>`;
     button/view string → `model_terms:ir.ui.view,arch_db:<module>.<view_xmlid>`.
  - Reload: `-u <module> --i18n-overwrite --load-language=vi_VN --stop-after-init`.
  - Check: `ir_ui_view.arch_db->>'vi_VN'` contains the string, and
    `ir_model_fields.field_description->>'vi_VN'` is set.
  - Debug: in `odoo shell`, iterate `TranslationFileReader(open(po,'rb'), fileformat='po')` and look
    for your msgid. Zero hits means the pot/comment problem above.
- **Tests:** subclass `VestonCuttingCommon` (it already creates a production with one
  `mrp.production.material`). Use a copy of `warehouse.int_type_id` as the picking type.
  Cover: only flagged-category materials load, at qty 0; reload skips existing; errors without MO
  and after confirm; a receipt (`in_type_id`) is refused and gets no moves (90 tests after !1726).
- **Verify:** `MODULE=g10_veston_production scripts/run_g10_tests.sh <ref> /g10_veston_production`
  (89 tests). Only if a migration is kept: a fresh `-i` never runs `migrations/`, so prove it with
  `scripts/verify_g10_upgrade.sh <base> <ref> <module> seed.py check.py`.
- **Final MR shape (!1723):** 5 files — `__manifest__.py` (one `data` line), `models/__init__.py`,
  `models/stock_picking.py`, `views/stock_picking_views.xml`, `tests/test_load_production_materials.py`.
- **Report:** list the decisions you made yourself (reload behaviour, draft-only, flag, module
  choice) as "anh xem có đồng ý không", plus the still-open questions for the next row. Don't add
  extras (migration, translations) the user didn't ask for; offer them as options instead.

## Rows 358/359 — internal transfer form/list (MRs !1740, !1741, `g10_stock`)
- **358 "Tổng số cuộn" on the form.** The existing `result_package_total_display` (labelled "Tổng số
  kiện" / "Total Rolls") is a Char joining the `total_packages` values typed on rolls; it is not a
  count. So add a new non-stored `roll_count = len(move_line_ids.result_package_id)` and place it
  after `style_ids` in the form xpath of `dwp_view_picking_form_inherit`, with
  `invisible="picking_type_code != 'internal'"`. On prod, `package_id` == `result_package_id` on
  every internal line checked (157 pickings), so the source vs destination choice doesn't matter.
- **359 "cột Mã hàng trống".** The list column (`vdx_stock_pikcing_vpicktree_inherit`) was
  `result_package_style_display` (the `style_code` on rolls) with a row-level
  `invisible="picking_type_code != 'incoming'"`, so it was blank on all internal rows. The requested
  `style_ids` = `mrp_production_ids.product_id`, and **0 prod pickings have an MO**. Fix: a new
  `style_display` = names of `style_ids`, else `result_package_style_display`, and widen the column
  to `('incoming', 'internal')`. Keep the old field, since `stock.fabric.testing.report` reads it.
- Tests: plain `TransactionCase` on `stock.warehouse0`; create move lines directly with/without
  `result_package_id`. To check a list arch condition, read it via
  `get_views([(False,'list')])['views']['list']['arch']`.
- Prod probe: non-stored computed fields can be read via `search_read` (domain on them works too),
  which is enough to count how many records are empty.

## Row 357 — list-view wizard "Liên kết thông tin yêu cầu xuất" (MR !1724, `g10_stock`)
Spec: on Tồn kho > Lệnh chuyển hàng > Nội bộ, a button opens a wizard with `request_id` (m2o
`stock.request`, `request_type='outgoing_production'`) + `picking_ids` (m2m `stock.picking`,
`picking_type_code='internal'`); confirm writes `request_id` on the pickings.
- The user said "tiếp issue line 357" without answering the open questions → built the literal spec
  with the simplest defaults and listed them as "muốn đổi thì báo": overwrite an existing
  `request_id`, don't exclude done pickings, no extra company filter (record rules already scope it).
- The "Nội bộ" menu is `stock.int_picking` → server action `stock.method_action_picking_tree_internal`
  → `stock.action_picking_tree_internal` (context `restricted_picking_type_code: 'internal'`), list
  view `stock.vpicktree` (g10 inherits it as `vdx_stock_pikcing_vpicktree_inherit`).
- Header button on a list: inherit `stock.vpicktree`, `<xpath expr="//list" position="inside"><header>
  <button name="%(g10_stock.<action>)d" type="action" display="always"
  invisible="context.get('restricted_picking_type_code') != 'internal'"/></header>`.
  `display="always"` shows it without selecting rows.
- Wizard default from the selection: `_default_picking_ids` reads `active_model`/`active_ids`, keeps
  only internal pickings. ACL: one `wms_user` line in `security/ir.model.access.csv` (like
  `stock.request.out.production.combine`). Files: `wizards/<name>.py` + `_views.xml`, `wizards/__init__`,
  manifest `data`, csv, a test. No i18n, no migration.
- **Pitfall — `stock.request` multi-company rule** (`g10_stock/security/res_group.xml`):
  `company_to_id in company_ids OR company_from_id in company_ids`. A seeded request with no company is
  invisible, so the m2o dropdown shows "Không có dữ liệu". Seed `company_from_id`.
- **Test pitfall:** `Wizard.new({}).picking_ids` returns NewId records (`<NewId origin=11>` ≠ `(11,)`);
  assert defaults through `Wizard.create({...})`.
- Playwright on the list: `goto /odoo/action-stock.method_action_picking_tree_internal`, tick rows via
  `.o_data_row .o_list_record_selector input`, click `button:has-text("<label>")`, fill
  `.modal-dialog [name=request_id] input`, click `.o-autocomplete--dropdown-menu li` with the name,
  then `button[name=action_confirm]`; reload, read `.o_data_row` texts, cross-check
  `stock_picking.request_id` in SQL.
