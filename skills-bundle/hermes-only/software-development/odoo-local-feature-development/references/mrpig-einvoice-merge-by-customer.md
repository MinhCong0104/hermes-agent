# mrpig: optional "gom nhiều HĐ của 1 khách → 1 HĐĐT" in the batch dashboard

Commits `9bedf4c` (feature) + `92d2136` (page-split fix) on `feature/invoice-batch-dashboard` (mr_pig repo).
Deployed to `.129` (restart needed: new Python). User chose option 3 = keep per-partner grouping
(`commercial_partner_id`); chains (Tomita, Bác Tôm) stay merged by hand.

## Existing logic reused (repo minh.tu `odoo12_sinvoice/mrpig_sinvoice`)
- `einvoice.merge.action_create_from_invoices(invoice_ids, partner)` → creates `MEI/…` draft, groups lines by
  (product, uom, price_unit, discount, taxes, account) summing qty, writes `merge_einvoice_id` on invoices.
  `_validate_invoices_for_merge`: same company/currency/journal/einvoice service; not already merged.
  It does NOT check same customer (wizard's check is commented out).
- `einvoice.merge.action_issue_sinvoice(raise_error=True)` → POST to Viettel (own `requests.post` in
  `mrpig_sinvoice.models.einvoice_merge`), writes legal_number, downloads PDF/ZIP (failures only logged:
  `Could not download representation files for merged e-invoice MEI/…` is normal noise in prod log),
  `_sync_back_to_source_invoices` copies legal_number/einvoice_state to each invoice.
- `_ensure_transaction_uuid` only sets uuid4 if empty → you can pre-set a deterministic one.
- Prod fact: since 10/2026 ALL e-invoices go through `einvoice.merge` (1736 single-source merges), so the
  merge path is the battle-tested one.

## Wrapper design
- `process_merge(invoice_ids, batch_uid)`: ONE savepoint per customer group;
  `SELECT … WHERE id IN %s ORDER BY id FOR UPDATE NOWAIT`; re-check eligibility (count must match);
  `len(invoices.mapped('commercial_partner_id')) == 1`; create merge; set
  `transaction_uuid = uuid5(NAMESPACE_OID, f"{db}:einvoice.merge:{sorted ids}")` so a retry after a rollback
  sends the same uuid to Viettel; issue. Error → savepoint rollback leaves no draft merge, invoices retryable.
- Log one row per invoice with `merge_id` (new Many2one on the log, `ondelete='set null'`).
- Frontend: checkbox only on the VAT tab, group header row ("<name> · N HĐ → 1 HĐĐT · total" — format the
  amount in JS, QWeb2 can't take an object literal), confirm text "Gom X hóa đơn thành Y HĐĐT", units = groups,
  sequential RPC per unit; shared `_guarded(run)` + `_log(...)` refactored out of `_process_one`.

## Pagination bug found only on prod data (fixed in 92d2136)
Ordering by customer is NOT enough: with `limit=20` the last customer on a page can continue on the next
page → "Chọn tất cả" + Xuất issues that customer as 2 HĐĐT, and the group header only counts loaded rows.
Local demo (16 invoices, 1 page) never shows it. Fix in `get_data`: when `group_by_customer` and the page is
full, append the rest of the last customer's invoices (`domain + [('commercial_partner_id','=',last)]`,
skip seen ids). Frontend already uses `offset = records.length`, so no change there; pages become uneven
(prod: 20,30,42,22,55,21,20,34 = 244).
Regression test: 3 customers × 3 invoices, `limit=4`, walk pages by `offset += len(recs)`; assert no dup,
no missing, and **no customer id in two consecutive pages**. Prove it bites: temporarily neuter the fix
(`sed 's/if group_by_customer/if False and group_by_customer/'`), test must FAIL (`{22} is not false`), restore.
(A "contiguous runs" assertion over the concatenated list did NOT fail without the fix — wrong invariant.)
Prod check over RPC: walk all pages the same way, report total/unique/page sizes/split pages = [].

## Tests
Patch `odoo.addons.mrpig_sinvoice.models.einvoice_merge.requests.post` AND
`…EinvoiceMerge.get_sinvoice_representation_files` (else it calls the network). Cases: 2 invoices → 1 call,
totals equal, both invoices carry legal_number; Viettel errorCode → 0 new merges + retry uses 1 call and
same uuid, second call on issued set doesn't hit API; mixed customers → no API call; page split (above).

## "1 khách hàng" — ask before deploy
Query prod first (RPC, read-only): `einvoice.merge` issued with >1 source invoice → their
`commercial_partner_id`. mrpig: **49/49 multi-invoice merges combined DIFFERENT partners** — store branches
with no parent/VAT, issued to one legal entity via `inv_commercial`/`inv_tax` on the merge. Options offered:
group by buyer legal name/MST / set parent companies / keep per-partner (chosen). Tell accounting that chains
still need manual merge — merged invoices drop out of the dashboard list automatically.
