# Large multi-company tenants: company-dependent partner properties + bulk-job hygiene

Verified on accounting-new.coreventure.vn, DB `odoo18-accouting7` (45 companies, ~401k partners).
For invoice_policy and the SOL recompute, see `bulk-product-policy-and-stale-line-recompute.md`. For unreserve,
see `bulk-unreserve-and-auto-rereserve.md`.

## Bulk-job hygiene (applies to all three)
- **Confirm the DB name first.** The host serves `odoo18-accounting` and `odoo18-accouting7` (typo'd; the user
  works in the latter). The agent once ran 4 bulk jobs on the wrong one. Ask in the same reply as the recon
  counts, and name the DB in every report.
- Scope with `read_group`/`search_count` only. A large `search_read` truncates the XML-RPC response.
- Pilot 100 records with an RPC `write`. Read them back in the target company **and** in another company, to
  prove nothing leaked across companies. Then batch.
- For anything over 5 min, run `~/scripts/<job>.py` as a background terminal job with `notify_on_complete`.
  Create one temp `ir.actions.server` that does `search(dom, limit=5000)`, then write, then `env.cr.commit()`.
  `run` it until `search_count(dom)==0`. Stop after 3 faults, and unlink the action in `finally`.
  Throughput was about 5k partners per 5 s, roughly 7 min per company for 400k.

## Bulk purge of sale orders before a date cutoff, ORM path (Odoo 12, dflvinh, 5,598 orders)
This path was verified on Odoo 12 with no invoices and no done pickings in scope. Here the ORM chain is
fast enough, so the raw-SQL delete is not needed.

Recon before asking the user:
- Count orders with `search_count` and `read_group` by state and by month.
- Count pickings by state.
- Count `stock.move` rows in `done` state within scope (must be 0).
- Count `account.invoice` (Odoo 12) or `account.move` rows (must be 0).
- Count `mrp.production` and `purchase.order` rows whose origin is an SO.

Ask the scope with `clarify` options: all / confirmed only / cancel only / stop. Then run
`scripts/purge_sale_orders_before.py` (copy it and edit BASE/DB/cutoff). It does the following:
1. Writes a CSV backup of the order list.
2. Creates one temp `ir.actions.server` that, per batch, does:
   - `search(limit=N)`
   - `action_cancel()` on open pickings
   - `unlink()` on the pickings
   - `action_cancel()` on the orders
   - `unlink()` on the orders
   - `env.cr.commit()`
   If a done picking is in the batch, it raises `Warning` instead.
3. Loops until `search_count==0`, then unlinks the temp action in `finally`.

Timing and pitfalls:
- **Speed:** a pilot batch of 20 took 3.6 s. Batches of 300 took about 20 s each. The whole job of about
  5.6k orders took more than 10 min.
- **Start it in the background:** launch with `background=true` + `notify_on_complete` from the start.
  The foreground run hit the 600 s cap and died mid-loop. The temp action survived, so re-check for it
  and unlink it.
- **Orphan pickings may already exist:** count pickings with `sale_id=False` + `origin like 'SO%'` +
  `state='assigned'` **before** the purge. On dflvinh, 9,843 orphans from an earlier deletion were
  still locking stock. Report them as a separate follow-up, not as debris from your own run.
- **`read_group` with no groupby on Odoo 12:** it can fault with `cannot marshal None` (server side).
  Use a groupby, or `search_count` instead.

## Company-dependent account on partners (`property_account_intermediate_id` "Công nợ trung gian")
- The value is per company. Pass `allowed_company_ids=[cid]` in RPC, and use `with_company(cid)` inside the
  server action.
- The same account code has a **different id per company**: 1388200000 is 1990 at Nguyễn Kim and 3246 at Pico.
  Resolve the id per company under that company's context. Reading another company's id raises Fault 4
  "đa công ty".
- Most partners have no explicit value and inherit it from `ir.default` (per `company_id`). Changing the default
  therefore moves **every partner without an explicit value**, including the ones you meant to exclude.
- To exclude employees, take the set from `hr.employee.work_contact_id` (all companies, `active_test=False`).
  Then, in this order:
  1. Pin the excluded partners to their old value explicitly.
  2. Batch-move the rest with the domain `(prop = old, id not in excluded)`.
  3. Write the new id to `ir.default.json_value`.
  4. **Re-check the excluded set and fix up any that moved.** The pin write was a no-op for a partner whose
     value equalled the default (Administrator at company 1), so it moved anyway.
- If the account's name doesn't fit the purpose, confirm before writing. Example: 1388200000 is named "Các
  khoản thưởng hãng", but the request was for intermediate receivables. Ask for the DB, the account, the
  companies, and whether to change the default, all in one question.
- Report per company:
  - the final `read_group` distribution;
  - "non-excluded not on new" = 0;
  - the new default;
  - "posted journal items unchanged".
