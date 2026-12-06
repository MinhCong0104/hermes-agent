# "Sale X được chia ít số" / "báo cáo Data nhận sai" — fabico lead auto-assignment forensics

Verified 21/10 on upcare.cloud (team 12 Sale FABICO, strategy `theo_trong_so`, user Vet Dariya).

## Where the logic lives (repo ~/PyCharmMiscProject/odoo/fata, branch fabico)
- `erpx_crm/models/crm_team.py` `apply_autofill_sale_user_strategy` → picks among users with
  `is_on_autofill_user`, `sale_team_type='sale'`, position sale_resale/sale_leader/manager, writes
  `crm_lead_user_id` on the partner and creates `crm.group.autofilluser.history` (team_id, user_id,
  res_partner_id). The team strategy wins over `crm.group` strategy when the partner has a team.
- `fata_extension/models/crm_team.py` adds `theo_trong_so`: `pick_weighted_user_id` = argmin
  (count since shift start / `res.users.autofill_weight`), random tie-break; weight ≤ 0 excluded.
  The count window resets every `sogiotinhlailichsu` hours (24 → daily).
- `autofill_weight` has **no tracking** → the only trace of a change is `res.users.write_date/write_uid`.
  `is_on_autofill_user` IS tracked (mail.tracking.value on res.users) — on/off toggles show there.

## Evidence recipe (all read-only)
1. Team + group strategy, user weights/toggles: `crm.team.read`, `res.users.search_read([('sale_team_id','=',T)])`.
2. Per-user per-day history counts (UTC+7) from `crm.group.autofilluser.history` — this is "what the
   algorithm gave", independent of later edits.
3. Today's sequence around the weight-change time: count before/after `write_date` of the user.
4. Compare with what reports count. Reports (Metabase card 189 "Phòng Sale - BC2") count
   `crm_lead` by **current** `user_id` + `date_open` → manual reassignments move the number.
   Join history→lead on `partner_id` + `opportunity_type='sale'`; `l.user_id <> h.user_id` = reassigned.
   Author/latency of the reassignment = first `mail_tracking_value` on `user_id` for that lead.
5. SQL runs via `ir.actions.server` + `ir.logging` (SELECT only); eval results with `{'datetime': datetime}`.

## Finding that answered it
155/672 (23 %) auto-assigned leads that week were moved by hand, 153 by the sales manager ~20 min
after assignment; the weighted extra share of the user went to others. Report = correct reading of
current owner; the gap is manual reassignment, not the algorithm.

## Metabase card source
fata2 (.240): container `metabase_new`, app DB `metabase_app` on host PG; card SQL:
`select coalesce(dataset_query::jsonb #>> '{native,query}', dataset_query::jsonb #>> '{stages,0,native}') from report_card where id=N`
(v0.63 stores pMBQL `stages[0].native`). Card's `database_id` → `metabase_database.details` gives target DB.
Known smells in card 189: empty date params fall back to `CURRENT_DATE` in UTC (DB TZ Etc/UTC).
The `mail_message` join on `res_id` lacked `model='crm.lead'`. Fixed 21/10: the fix dropped 2 phantom all-zero
user rows and made **no speed change** (under 1 s either way). Don't promise a speedup without timing old vs
new. The safe card-edit procedure is in `crm-diagnostics-autofill-selection-metabase.md`.

Offer next: add "Được chia tự động" / "Bị chuyển đi" columns to the card; or move the manual rule into
the assignment config.

## Card 143 "Doanh số sale - BioKama" (collection 39, DB id 8 = fata-prod) — "Tổng Data Nhận"
Verified 07/11. Question shapes: "cột tổng data nhận lấy theo ngày nào, có active không" and
"sale X bị lệch tổng data nhận".
- **Date:** `crm_lead.first_date_open` (UTC→Asia/Ho_Chi_Minh), NOT `create_date`. Owner = **current**
  `crm_lead.user_id`, so a lead moved to someone else leaves the first person's count and joins the new one.
- **Active:** the `lead_data` CTE had no `active` filter (only `sale_order.active = true` existed, for the
  order columns) → archived leads were counted. Fixed on 07/11 by adding `crm_lead.active = true` to
  `lead_data` only. Effect on the month: Din Hou 75→74, Narin 25→24, vany 14→13, total 951→948; "hôm nay"
  Din Hou 6→5. Tỷ lệ chốt / Hiệu Suất move with it; chốt/doanh số don't.
- **Different date axes in one card:** data nhận = `first_date_open`; đơn chốt = order `create_date` OR lead
  `first_date_open`. So Tỷ lệ chốt divides two differently-dated counts (can inflate). Say so when asked.
- **Quantify "bị lệch" without the user's number:** count (A) leads currently owned in the window, (B) of
  them arrived via a `mail_tracking_value` on `user_id` with `new_value_char ilike '<name>'`, (D) leads the
  person lost (`old_value_char`), and (F) archived ones. Din Hou: 75 = 67 own + 8 transferred in; 37
  transferred out, 8 of those with first_date_open in the month. The user then said the real gap was
  **1 archived lead today** — so run the archived count (F) for "hôm nay" FIRST, it is the cheapest check.
- Sibling cards with the same pattern but NOT checked: 112 "Doanh số sale", 137 "Doanh số sale - Yasu",
  189/52/68. Offer, don't edit.
