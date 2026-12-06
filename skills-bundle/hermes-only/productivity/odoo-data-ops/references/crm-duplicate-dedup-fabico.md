# Duplicate-opportunity forensics — fabico/erpx_crm dedup mechanics (2026-08-26)

## Symptom
Operator: "tại sao liên hệ 0966459389 lại có các cơ hội sale trùng nhau?" — same phone, multiple
contacts + opportunities, despite "code có cơ chế check trùng nguồn + sđt".

## How the tenant's dedup actually works (`erpx_crm/models/res_partner.py`)

`duplicated_id` ("Trùng với"), `duplicated_description`, `close_reason_id` are real fields.
The active check is `action_kiem_tra_so_trung_khi_len_don(vals)`:

```
domain = customer_rank>0, phone=, product_category_id=, was_closed != True   ← ONLY OPEN CONTACTS
  ├── match has resale opportunity / sale_order / created <3 days → close NEW contact
  │     (was_closed=True, duplicated_id=<match id>)
  ├── match but stale → close the OLD contact with reason "Số trùng", allow the new one
  └── no match → create silently, NO warning
```

Key weaknesses (all confirmed on live data):
1. **Closed contacts are invisible to the check.** Once every prior contact for a phone is
   `was_closed=true`, the domain returns empty → brand-new contact + opportunity with zero link to
   history. This is how a repeat customer (Success opportunity + 2 paid orders) got a fresh,
   history-less opportunity.
2. **The Success-holding contact can be the one closed** ("Số trùng" branch) — backwards outcome.
3. Check requires BOTH `phone` and `product_category_id` in vals; a web/CarePage flow that omits
   category skips matching entirely.
4. **The check runs only in `create()`, never in `write()`.** "Hai liên hệ cùng số lên cách nhau 1'
   mà không bị đóng" (0978486409, 03/11): the second contact was created with a typo
   `0978486408` and CarePage fixed it to `…409` 5 s later. Read the contact's own `mail.message`
   tracking (`Phone (Contact)` old→new) first — it settles the case in one call. Fix options:
   close the duplicate (check which contact already has an order / Success lead before picking),
   and in code re-run the dedup on `phone`/`phone2` change in `write()`.
5. **Manual close of a repeat customer blinds future dedup** ("tại sao số này lên đơn thành công
   nhưng tạo liên hệ mới không bị đóng số mới", 0888856876, 04/11): contact 1 had a confirmed order
   (`S22995`), then an operator manually closed it (`was_closed=True`, reason `Số trùng`) and
   hand-created contact 3 30 s later (no order). Three days later, contact 4 arrived from CarePage:
   contact 1 was skipped (`was_closed=True`), and contact 3 was >3 days old with no order, so the
   dedup closed contact 3 and kept contact 4 open. Check `mail.message` + `mail.tracking.value` on
   the original order-holding contact (`Closed (Contact)` / `Reason for closing`) to see who closed
   it and when.

## How to present the answer (user preference — 2026-11-04)

The user twice asked to strip technical jargon and make the explanation shorter:
*"cho anh giải thích của người không phải technical"* → *"ngắn gọn hơn được không. chỉ cần kiểu lên
lúc nào. đóng lúc nào. tại sao"*.

Default format for any "tại sao số X bị/không bị đóng trùng" question:
1. A compact 3-column table in Vietnam time (`Lúc | Chuyện gì xảy ra | Vì sao`) listing each contact
   in chronological order (when it arrived, whether it was closed or kept, and the plain-language
   reason).
2. One short conclusion line stating whether the system followed the current rule and what human
   action triggered the chain.
3. Only include technical field/method names (`was_closed`, `action_kiem_tra_so_trung_khi_len_don`,
   record IDs) if the user asks for code mechanics or a data/code fix.

## Forensic read: which contact came from where

- `res.partner.create_date` + `source_id`/`marketing_team_id`/`crm_group_id` identify the campaign.
- `create_uid` naming (`FBC - CarePage 1`) marks automated intake vs human creation.
- `duplicated_id` + `close_reason_id` reconstruct which dedup branch each record hit — the mtimes
  of decoy contacts form an intrusion-style timeline of failed checks.

## Data fix pattern (verified via RPC)

```python
# 1. Point the NEW opportunity at the ORIGINAL partner (restores full order/opportunity history)
m.execute_kw(DB,uid,PW,'crm.lead','write',[[new_lead_id],{'partner_id':orig_partner_id}])
# 2. Mark + archive each duplicate contact (no references left behind — verify first)
for mdl,fld in [("crm.lead","partner_id"),("sale.order","partner_id"),("account.move","partner_id")]:
    assert not m.execute_kw(DB,uid,PW,mdl,'search',[[[fld,'=',dup_id]]])
m.execute_kw(DB,uid,PW,'res.partner','write',[[dup_ids],{'duplicated_id':orig_partner_id,'active':False}])
# 3. Reopen the original if the dedup had closed it
m.execute_kw(DB,uid,PW,'res.partner','write',[[orig_id],
    {'was_closed':False,'close_reason_id':False,'duplicated_id':False}])
```

Result state to verify: exactly ONE active contact for the phone; its opportunity list contains both
the old Success lead and the re-parented new lead; archived dups carry `duplicated_id` back-link.

## Code-fix direction (proposed, not yet implemented)
When the open-contact search misses, fall through to closed contacts (prefer ones holding a Success
opportunity or orders) instead of creating silently; never auto-close a contact that owns a Success
opportunity or a sale order.
