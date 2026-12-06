# Doubled stock + negative Vendors quant on an incoming transfer (package `location_id` write)

Symptom: user says "why did this receipt / internal transfer-in create an extra move line from
Vendors with qty -N and double the qty at the destination bin". Verified on g10-qms (Odoo 18),
picking TCTY/NDC/00074, 2026-10.

## Mechanism (two causes compound)
1. **Wrong source location on the incoming picking.** The picking came from `Partners/Vendors`
   (usage `supplier`, which bypasses reservation) instead of the transit location where the paired
   outgoing picking left the goods. Validation does Vendors -N, destination +N, and the +N in
   transit stays put.
2. **Custom code writes `stock.quant.package.location_id`.** `g10_stock` `stock.move.line._action_done`
   does `package.write({'state': 'in_stock', 'location_id': ...})`. Core
   `stock.quant.package.write` (`addons/stock/models/stock_quant.py`, about line 1644) sees
   `location_id` and calls `quant_ids.filtered(qty > 0).move_quants(dest, message='Package manually
   relocated')`. So every positive quant of the package (including the leftover transit +N) is moved
   again, and the destination ends at 2N. A self-move line dest→dest also appears.
   `location_id` on a package is a stored compute (`_compute_package_info`, from positive quants),
   so writing it is never needed. Fix: drop `location_id` from those vals.

The move lines labelled "Kiện hàng được di dời thủ công" / "Package manually relocated" with
`picking_id=False`, at the same second as the picking validation, are the fingerprint.

**"Tại sao bỏ location_id thì hết sinh thừa"**: answer with the following ordering.
- Core `stock.move._action_done` (`stock_move.py` around line 2076) raises "You cannot move the same
  package content more than once…" when a result package has positive quants in more than one
  location.
- `move_line._action_done` runs *before* that check. With the old code, the relocation had already
  pulled the transit quant into the destination by the time the check ran. The package then sat in
  a single location, so the check passed and stock was doubled.
- Without the write, the transit and destination quants are both positive at check time, so core
  blocks the bad receipt.
- Show it as a table: location, quant, whether `move_quants` moves it (negative quants are
  filtered out). Cite `stock_quant.py` 1644 (`write`) and 1608 (`_compute_package_info`).

## Diagnosis recipe (read-only, as any user with stock read)
1. `stock.move.line` of the picking: location_id/location_dest_id/package/quantity.
2. For one package: all move lines `|` `package_id`/`result_package_id` = pkg, ordered by date.
   Look for the relocation pair right after validation.
3. `stock.quant` for the picking's packages: negative at Vendors + 2x at the destination confirms it.
4. Picking type: `default_location_src_id`. Then `read_group` the type's pickings by `location_id`,
   plus min/max `create_date` per source. That shows WHEN the source switched (a config change on
   the type, since auto-created pickings copy `default_location_src_id`; see `g10_stock`
   `_create_internal_picking`).
5. Blast radius: done pickings with the bad source, their packages, and how many still hold
   negative quants at Vendors.
6. `mail.tracking.value` on the picking type needs Settings rights. If the user account lacks it, say
   that the config-change date is inferred, not confirmed.

## Remediation menu (offer, don't execute without go-ahead)
1. Code: stop writing package `location_id`, and add a test. Then MR to dev and production.
2. Config: confirm the picking type's source is the transit location, for every company.
3. Data: inventory adjustment per package (Vendors to 0, destination to the true qty) via
   `inventory_quantity` + `action_apply_inventory()` as admin. Produce a reconciliation list first.

Also check what the user calls the bin. They said C14.6 but the package was at C16.4, so state the
real location in the answer.

## Code fix as shipped (g10-qms MRs !1718 to dev, !1719 to production)
- `vals = {'state': 'in_stock'}` with no `location_id`, plus `tests/test_incoming_package_no_relocate.py`
  with three cases:
  - a normal receipt creates no relocation move line;
  - a roll still in transit, received from Vendors, now **raises UserError**. Core
    `_action_done` checks that a result package sits in one location: "You cannot move the same
    package content more than once…";
  - receiving from transit moves the roll correctly.
- After the fix, a wrong-source receipt is blocked rather than silently doubled. Tell the user,
  because warehouse staff will start seeing that error until the picking type source is fixed.
- MR flow and test runner: `odoo-frontend-debugging` → `references/g10-qms-mr-hotfix.md` and
  `scripts/run_g10_tests.sh`.

## Reconciliation list (read-only, before any data fix)
For every negative package quant at Vendors (`location_id=4, package_id!=False, quantity<0`), collect:
- Q = the negative quantity;
- T = the sum of "di dời thủ công" lines with source ≠ destination for that package (the doubled amount);
- the package's positive quants (expect exactly one location);
- consumption out of that destination afterwards.

Classify each package as:
- `T==Q untouched`: Vendors → 0, destination −T;
- `T!=Q`: the receipt qty was edited within tolerance. Ask whether to keep the received or the sent
  qty;
- `consumed`: part has already been issued, so subtract only T and check the result isn't negative.

Write the list to CSV and report the counts per class, the number of locations, and the total qty
to remove. On TCTY that was 658 packages (653 / 4 / 1), 33 locations, 48,449.24.

Execution needs an account with inventory-adjust rights (thuy-ngt can't). Before writing, ask:
received-vs-sent for the T≠Q packages, which account to use, and the batch order
(1 → 10 → rest, re-checking Vendors negatives and destination qty after each batch).

## Executing the data fix (done on G10-QMS, 658/658 packages, user chose "received qty")
Use `scripts/fix_doubled_package_stock.py <N|all> [--apply]`. It logs in through `/web/login` and
uses `/web/dataset/call_kw`. Credentials come from env vars (`ODOO_URL`, `ODOO_LOGIN`,
`ODOO_PASSWORD`). Never pass the password in argv, since it shows in `ps` and in shell history.
The script re-plans live on every run, so reruns are idempotent.

Per package it writes `inventory_quantity` on two quants: Vendors → 0, destination → current − T.
It then calls `action_apply_inventory` on both, with context
`{'inventory_mode': True, 'inventory_name': <reason>}`. The reason becomes the move reference,
so the adjustment is easy to find later. No `ir.actions.server` is needed, because admin may adjust
stock here. A wizard return (conflict/outdated quant) means nothing was applied, so the script
raises.

Pitfalls hit:
- **`action_apply_inventory` returns None, and JSON-RPC then omits `result`.** A `r['result']`
  helper raises `KeyError` *after the write committed*. Use `r.get('result')`. After any client-side
  exception mid-write, **re-read the quants before retrying**. The first package was in fact already
  fixed.
- Applying the adjustment leaves a **0-qty quant** at Vendors. Post-checks must drop `|qty| < 1e-6`
  before asserting "one quant per package". Otherwise every fixed package looks wrong.
- `T≠Q` with the received qty: target = current − T also equals the received qty, so no special case
  is needed. For consumed packages it equals received − issued.
- 647 packages took about 2 minutes. Run it with `terminal(background=true, notify_on_complete=true)`.

Final checks (all passed):
- no negative package quants left at Vendors;
- per package, exactly one non-zero quant at the expected bin, equal to the target;
- `package.quantity_m` and `location_id` match;
- `company_id` is set on all packages, so they also stop leaking to other companies;
- the adjustment line count is 2 × packages;
- the total removed equals Σ T.

Report a few named examples. Then remind the user to deploy the code MR, or a wrong-source receipt can
re-double stock, and to rotate any password that was pasted into chat.
