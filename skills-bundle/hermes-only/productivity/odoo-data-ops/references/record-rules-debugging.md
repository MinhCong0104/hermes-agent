# Debugging Record Rules & Visibility (`ir.rule`) via XML-RPC

When a user in Odoo cannot access records (e.g. `res.partner`, `crm.lead`, `sale.order`) that they expect to see, or experiences sudden access restrictions, it is usually caused by **Record Rules (`ir.rule`)** or **Access Control Lists (`ir.model.access`)**.

## Inspecting Record Rules for a Model

You can inspect all active record rules for a given model (`res.partner`, `crm.lead`, etc.) directly via XML-RPC using `search_read` on `ir.rule`:

```python
import xmlrpc.client

models = xmlrpc.client.ServerProxy(f"{URL}/xmlrpc/2/object", allow_none=True)

# Find all ir.rule applied to res.partner
rules = models.execute_kw(DB, uid, PWD, 'ir.rule', 'search_read',
    [[['model_id.model', '=', 'res.partner']]],
    {'fields': ['name', 'domain_force', 'groups', 'global', 'perm_read', 'perm_write', 'perm_create', 'perm_unlink']})

for r in rules:
    print(f"Rule: {r['name']} | Global: {r['global']}")
    print(f"Domain: {r['domain_force']}")
    print("-" * 40)
```

## Common Issues & Diagnosing Root Causes

1. **Custom Team / Creator Fields in Domains (`domain_force`):**
   Many customized Odoo instances enforce multi-team or custom organizational scoping by checking custom fields on the user record in `domain_force` (e.g., `user.marketing_team_id.id`, `user.operatable_sale_team_ids.ids`, `user.crm_group_id.id`).
   * **Symptom:** User has `Sales / Administrator` or `Sales / User: All Documents` group, but still cannot see specific leads/partners.
   * **Fix:** Check `domain_force` of the rules. If a rule requires `('marketing_team_id', 'in', user.operatable_marketing_team_ids.ids)`, verify via `res.users` `read` whether the target user actually has those custom fields (`marketing_team_id`, `operatable_marketing_team_ids`) populated.

2. **A superset "Administrator" / "All Documents" group silently bypasses narrow rules (most common cross-team leak):**
   Ask: "why does user A see user B's leads/contacts even though they're only supposed to see their own team's?" The answer is usually **not** a record rule — it's that user A holds a broad group that overrides the narrow ones. Record rules within the same app are OR-combined per group, and a wide group like `Sales / Administrator` or `Sales / User: All Documents` grants a permissive/near-empty domain that beats any `contact_creator_id = user.id` marketing rule.
   * **Diagnose by dumping ALL of the user's groups**, not just the CRM ones:
     ```python
     gid = models.execute_kw(DB, uid, PWD, 'res.users', 'read', [[user_id]], {'fields': ['groups_id']})[0]['groups_id']
     for g in models.execute_kw(DB, uid, PWD, 'res.groups', 'read', [gid], {'fields': ['full_name']}):
         print(g['full_name'])
     ```
   * Look for any `.../ Administrator` or `.../ All Documents` / `.../ User: All ...` group. If present, THAT is why they see everything — the marketing/own-only rules are moot.
   * **Fix:** remove the broad Sales group (downgrade `Sales / User: All Documents` → `Sales / User: Own Documents Only`, drop `Sales / Administrator`) so the narrow team/creator rules take effect again.
   * Contrast with the *intended* team-leader case: granting `CRM / CRM marketing team leader` legitimately lets a user read all leads whose `marketing_team_id` matches their own — that's the `Trưởng nhóm marketing` rule working as designed, not a leak.

3. **Read vs Write rules are separate (`perm_read` vs `perm_write`):**
   A user can *see* a record but not *edit* it (or vice-versa) because `ir.rule` rows carry independent `perm_read`/`perm_write`/`perm_create`/`perm_unlink` flags. When diagnosing "can view but shouldn't", filter rules by the specific perm: `['perm_read','=',True]`. A read-only rule scoped to the team explains cross-team *visibility* while a stricter write rule still blocks edits.

4. **The blocked model is often NOT the model the user named.** "Tại sao không vào được SO S23178?"
   sounds like a `sale.order` permission problem. It was not: reading `sale.order` 23178 as that user
   succeeded, and the form still died because rendering it must also read the customer —
   `res.partner` 55512 — which the user's rules blocked. The UI error names the model and id
   explicitly (*"không có quyền truy cập 'đọc' vào: - Liên hệ (res.partner: 55512)"*), so **diagnose
   rules on the model in the error, not on the record the user mentioned**. Any m2o the form renders
   can block it: `partner_id`, `warehouse_id`, `team_id`, `user_id`.
   Ask the user to paste the exact error text before theorising — "không vào được" alone cannot
   distinguish a rule block from an empty default filter or a view/compute crash.

5. **Test as the complaining user — it beats reasoning about rules from the outside.** RPC
   authenticates as any account whose password you have, so prove or disprove the block in two calls:
   ```python
   TU, TP = 218, "<their password>"
   try:
       print(m.execute_kw(DB, TU, TP, 'sale.order', 'read', [[23178]], {'fields':['name','state']}))
   except xmlrpc.client.Fault as e:
       print("BLOCKED:", e.faultString[-400:])
   print("user thay:", m.execute_kw(DB, TU, TP, 'sale.order', 'search_count', [[]]))   # 400
   print("admin thay:", m.execute_kw(DB, uid, P,  'sale.order', 'search_count', [[]]))  # 4471
   ```
   The two `search_count`s quantify the scoping and reveal instantly whether a broad group is in
   play. Repeat the read per candidate model to find which one actually faults.

6. **A record-rule `domain_force` can only reference STORED fields.** A natural-looking proposal —
   `[('sale_order_ids.contact_creator_id','in',[user.id])]` on `res.partner` — is invalid because
   `sale_order_ids` is `store=False`. Rules compile to SQL subqueries; a non-stored field has no
   column to join on, so the rule errors or is silently skipped. It will still *look* correct when
   tested with `search_count` as admin, because the ORM path calls the field's `search` method —
   which record-rule evaluation never does. That false positive is the trap. **Check before
   proposing any dotted-path rule:**
   ```python
   f = m.execute_kw(DB, uid, P, 'res.partner', 'fields_get', [[], ['type','relation','store']])
   print(f['sale_order_ids'])   # {'type':'many2many', 'relation':'sale.order', 'store': False}
   ```
   Fix options, cheapest first: (a) grant an existing group whose rule already covers the case
   (here `97 Trưởng nhóm marketing` → `marketing_team_id = user.marketing_team_id`); (b) widen an
   existing rule's domain using stored fields only; (c) add a **stored** related/m2m field in the
   addon and point the rule at it — a dev change requiring deploy + backfill, not a config change.
   Present these as a table with the cost of each and let the user choose; granting a group is a
   production permission widening that affects every record that user touches, not just the one
   they complained about.

7. **Form crashes on a multi-company rule for records the user legitimately can't see — usually a
   computed x2many field in the view, not a bad rule.** Case (G10-QMS, `stock.picking` 6743, user
   thuy-ngt company 4): *"không có quyền đọc Kiện hàng (stock.quant.package) … vấn đề đa công ty"*.
   The rolls had since moved to another company (later SMHN pickings), so `stock_quant_package_comp_rule`
   (`company_id in company_ids + [False]`) correctly hid them. Culprit: a custom
   `stock_quant_package_ids = Many2many(compute=...)` placed `invisible="1"` on the picking form.
   Returning an x2many triggers `convert_to_record` → `filtered(_active_name)`, which **reads each
   co-record** → AccessError. M2o fields (`display_name` of `stock_quant_package_id` on move lines)
   still worked, so the fault is specific to x2many/active filtering.
   - **Find the offending field fast — as the user, per field, over the web session** (JSON-RPC,
     not XML-RPC: login via `/web/login` with csrf, then `/web/dataset/call_kw`):
     ```python
     v = kw('stock.picking','get_views',[],{'views':[[False,'form']],'options':{}})['result']
     pf = v['models']['stock.picking']; pf = pf.get('fields', pf)
     for n,d in pf.items():
         sp = {'fields':{'display_name':{}}} if d['type'] in ('many2one','one2many','many2many') else {}
         r = kw('stock.picking','web_read',[[6743]],{'specification':{n:sp}})
         if 'error' in r: print(n, r['error']['data']['message'][:200])
     ```
     Repeat for sub-models in `v['models']` (move lines, moves) using their ids. One field faulted.
   - Confirm ACL vs rule: `ir.model.access.check(model,'read',False)` → True means rule, not ACL.
     Infer the hidden record's company without reading it: `search_count` on a model you can read with
     a dotted domain (`('stock_quant_package_id.company_id','=',c)`) — domains on m2o paths are
     evaluated with sudo-joins, so they reveal it.
   - **Fix the code, not the rule:** drop the computed m2m (it was used only to build an `id not in`
     domain) and compute the ids directly (`picking.move_line_ids_without_package.stock_quant_package_id.ids`
     — `.ids` never reads the co-records). Don't widen the rule or `sudo()` the field.
   - **Ad-hoc verification without a matching local Python:** run the shipped `odoo-odoo:18` image
     on the local Postgres network, `pip install --break-system-packages` the repo's
     `requirements.txt` + manifest `external_dependencies` (+ `packaging` for `report_py3o`),
     `-i <module>` into a temp DB, then pipe an `odoo shell` script that: creates a user in company A
     (include the custom groups the form's fields need, else unrelated ACL faults mask the result),
     creates the record, forces the co-record to company B with raw SQL (package `company_id` is
     computed from quants), asserts the user can't read it, then `web_read`s the form spec as the user.
     Run it against the original code via `git stash -- <module>` first — it must reproduce the
     fault — then against the fix. Drop the temp DB afterwards.

8. **Team Configuration (`crm.team`) — "Not a Sales Team" Constraint:**
   If you try to add a user to `member_ids` on a `crm.team` via RPC (`models.execute_kw(DB, uid, PWD, 'crm.team', 'write', [[team_id], {'member_ids': [(6, 0, members)]}])`) and receive:
   `Fault 2: "Vi phạm ràng buộc dữ liệu. Người dùng '...'. Đội ngũ '...' không phải đội ngũ bán hàng"`
   * **Cause:** The `crm.team` record has `use_opportunities = True` or `use_leads = False` but is missing required flags or UI configuration (`team_type` or similar model constraints) that designate it as an active sales/marketing team able to hold sales members.
   * **Fix:** Direct the administrator to check the team under **CRM -> Configuration -> Sales Teams** in the Odoo UI and enable the "Opportunities" / "Sales Team" checkbox before assigning members for record rule scoping.
