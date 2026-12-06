# g10-qms: port a feature from one production line to another

Trigger: "thêm tính năng X của <model> qua cho <model.hybrid / .veston>". Example: combine fabric-spreading
tickets, ported from `mrp.production.cutting.request` (`g10_shirt_production`) to
`mrp.production.cutting.request.hybrid` (`g10_hybrid_production`). Shipped as MR !1733.

## Lines are parallel models, not inheritance of the shirt one
- Shirt: `g10_shirt_production`.
- Veston: `g10_veston_production` (`*.veston`).
- Hybrid: `g10_hybrid_production`, `_inherit = "<x>.veston"` with its own `_name = "<x>.hybrid"`.
- Hybrid usually inherits from veston, not shirt. Diff the field sets before copying code.

## Steps
1. Find the source feature: `rg -n -i "combine|merge|gộp"` in the source module (models, wizard, views,
   security csv). Read the wizard, its view, the list-header button, and any `unlink`/rebuild hooks.
2. Check what the target model already has. Hybrid had `is_combined`, `combine_cutting_request_ids` and
   the source-restoring `unlink()` already; only the wizard and the button were missing. Port only the gap.
3. Map field shapes before copying vals. Cutting request, shirt → hybrid:

   | Shirt | Hybrid |
   |---|---|
   | table line keyed by `size_id` | keyed by `size_ids` (M2M) |
   | `length_sample`, `bundle_qty` | `marker_sample`, no `length_sample` / `bundle_qty` |
   | `technical_norms`, `ply_qty` written | computed (stored) on hybrid; don't write |

   Group lines with the same key the target's computes use. Hybrid `total_usage_length` matches on
   `(color_id, frozenset(size_ids.ids))`, so the merge groups by that key too.
4. New wizard in the target module: a `wizard/*.py` plus a `_views.xml` with an action carrying
   `binding_model_id`. Also add it to `wizard/__init__.py`, the `ir.model.access.csv` rows, and the
   list `<header>` button. Use distinct `_name` / relation names (`..._hybrid_combine_wizard_rel`).
5. **Manifest order:** the wizard views file must come **before** the list view that uses
   `%(module.action_xmlid)d`, or install fails on the unknown ref.
6. Access groups: copy the groups that can already create/write the target model (hybrid: `qms_admin`,
   `qms_cutting_table_allocation`), not blindly the source's (shirt used `wms_user`). State the choice
   in the report as "muốn giống hệt thì báo".
7. Tests: reuse an existing fixture that produces several draft records. `HybridProductionCommon`
   plus the multi-colour allocation in `test_cta_hybrid_cutting_request_per_line.py` gives more than one
   cutting request per allocation. Cover:
   - merge result and source flags;
   - `unlink` of the combined record restores the sources;
   - the guard (`UserError`) on confirmed records.
8. Verify by installing the module together with `g10_miti_synchronization` and running the
   whole `/<module>` suite (hybrid has 109 tests, about 7 min with apt/pip). No i18n, no migration.

## Report shape
Feature behaviour, which parts already existed, a table of differences from the source line, the access
groups chosen, test counts, and what was not tested (browser, CI). Deploy line: `-u <module>`.
