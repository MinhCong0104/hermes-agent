---
name: odoo-data-ops
description: Read and edit Odoo data from outside the UI — via XML-RPC (the safe, ORM-respecting path) or direct PostgreSQL (the last-resort path when the ORM blocks a change). Covers RPC endpoint/DB discovery, authenticate loop, search_read/write, diagnosing stock pickings that won't validate or demand a backorder, and the pitfalls of hand-editing sale.order and other records with stored computed fields.
---

# Odoo data ops (XML-RPC + direct Postgres)

Use when asked to read or modify Odoo records programmatically: "update sale.order Sxxxxx", "change qty/price on these orders", "pull records via RPC", "the ORM won't let me lower the quantity". The examples below lean on `sale.order`/`crm.lead`, but the same paths apply to **any** model — HR (`hr.attendance`, `hr.attendance.request`, `hr.leave`), stock, accounting — including calling a workflow method over RPC (`execute_kw(DB,uid,PW,'hr.attendance.request','action_submit',[[ids]])`). Two paths — **always try XML-RPC first**; only drop to direct Postgres when the ORM refuses and the user explicitly consents.

## Path 1 — XML-RPC (preferred, goes through ORM)

Odoo's RPC endpoints live at the **server root**, NOT under a `/odoo` web path. `https://host/odoo/xmlrpc/2/common` → `400 BAD REQUEST`; the working base is `https://host`.

```python
import xmlrpc.client
base = "https://host"                       # NOT https://host/odoo
common = xmlrpc.client.ServerProxy(f"{base}/xmlrpc/2/common", allow_none=True)
common.version()                            # {'server_version': '18.0-...'} confirms reachability

# Discover databases when you don't know the DB name:
db = xmlrpc.client.ServerProxy(f"{base}/xmlrpc/2/db", allow_none=True)
db.list()                                   # ['attendance','fata-prod',...]  (may be disabled on hardened hosts)

# authenticate returns uid (int) or False. Loop DBs to find where creds + records live:
uid = common.authenticate(DB, USER, PWD, {})
models = xmlrpc.client.ServerProxy(f"{base}/xmlrpc/2/object", allow_none=True)
orders = models.execute_kw(DB, uid, PWD, 'sale.order', 'search_read',
    [[['name','in',['S22297','S22270']]]],
    {'fields':['id','name','amount_total','state','order_line']})
```

- `admin`/`<pw>` where the pw hints at a company (`<REDACTED>` → DB `fata-prod` or `fabico`) is a strong DB guess, but confirm by auth-looping all DBs and checking which one returns the target records. If the host has multiple domain aliases (e.g. `host.cloud` vs `host.asia`), loop over the domain candidates + DB candidates + password candidates.

### Multi-DB host: confirm WHICH database before any bulk write
`accounting-new.coreventure.vn` hosts two near-identical DBs (`odoo18-accounting` and the typo'd
`odoo18-accouting7`); `db.list()` returned only one name on one call and both on another. The agent
ran an 85k-product policy flip, a 180k-line recompute and an unreserve on the wrong one, and found out
only when the user said *"anh thấy còn 91037 đơn sẵn sàng"* → *"db odoo18-accouting7 nhé em"*.
- Before a bulk write, `authenticate` every candidate name the user/memory mentions, not just what
  `db.list()` returns; if more than one DB answers, ask which one in the same reply as the recon counts.
- When the user's number disagrees with yours, suspect a **different DB/environment first** — re-list
  and re-auth before suggesting a stale page.
- Name the DB in every bulk-write report so a mismatch is visible at once.
- Bulk-job hygiene for 100k+ rows (count-only scoping, pilot in 2 companies, background
  `~/scripts/` job with a temp server action), **company-dependent partner properties**, and **bulk purging
  10k+ `sale.order` + `stock.picking` rows before a date cutoff** (note: `sale.order.unlink()` sets
  `stock_picking.sale_id = NULL` instead of deleting pickings, and ORM `action_cancel` + `unlink` times out over
  RPC at ~3k orders; delete `stock_move_line` → `stock_move` → `stock_picking` → `sale_order` inside one
  `ir.actions.server` after checking `stock_quant.reserved_quantity`, and on Odoo 12 cancel/unlink draft
  `account.invoice` first) are covered in `references/bulk-ops-large-tenants.md`. That file also explains per-company
  account ids, the rule that `ir.default` moves every implicit partner, and the pin-then-re-verify step for excluded
  employees.
- **Smaller purge (about 5k orders, Odoo 12, no invoices or done moves):** the ORM chain works. It goes
  cancel picking → unlink picking → cancel order → unlink order, in a temp server action of about 300
  orders per run (about 20 s per run). The script is `scripts/purge_sale_orders_before.py`, and it writes
  a CSV backup. Run a pilot of 20 first, then start the job in the **background**. A foreground run hit
  the 600 s cap. Before the purge, count orphan `assigned` pickings left by earlier deletions (`sale_id`
  False, origin SO…) and report them separately. See the dflvinh section of the reference file.
- When the user shares a Google Sheet / CSV of server credentials or a jump-host SSH path, load
  `provider-refusal-and-ssh-hygiene` before reading the sheet or calling SSH: never dump raw password
  rows to stdout and never run `sudo -S` in `terminal` (Hermes's local sudo-stdin guard returns an
  error string that triggers Anthropic's `content_filter` refusal on the session transcript).

### New tenant, API key only, `db.list()` disabled → ASK, don't brute-force the DB name
A user handing over just a URL + an API key (`https://erp.example.vn` + a 40-hex string) is a common
opening, and on any host hardened per the `list_db = False` guidance in
`cryptojacking-incident-response` the DB name is **not discoverable**:
```python
c = xmlrpc.client.ServerProxy(f"{base}/xmlrpc/2/common", allow_none=True)
c.version()                      # {'server_serie': '17.0'}  -> reachable, scheme correct
xmlrpc.client.ServerProxy(f"{base}/xmlrpc/2/db").list()
#   Fault AccessDenied: 'Access Denied'          <- list_db=False, expected on a hardened host
```
`/web/session/get_session_info` and `/web/webclient/version_info` also return **403** on such hosts —
they are not an outage, just the same hardening. Do **not** then loop a candidate list of DB names
against `authenticate` — that is a login brute-force against a production server, it pollutes the
auth log, and it may trip the very fail2ban/rate-limits you helped install. Two facts are missing and
both are one question: **the database name and the login** (an Odoo API key authenticates *as a
specific user* — it replaces the password in `authenticate(DB, LOGIN, KEY, {})`, it does not identify
the login for you). Ask for `db` + `login` in one line, then run the standard probe.

Odoo 17/18 API keys work anywhere a password does over XML-RPC, so no other change is needed once you
have all three.

**Ask in the SAME turn as the probe — never burn a turn on recon alone.** This user reads a
recon-only reply as stalling (*"lâu vậy em"* arrived right after one probe turn on `erp.vdx.vn`).
Correct shape for a URL+key handover: ONE reply that runs `common.version()` + `db.list()`, states
the result in a line, and asks for `db` + `login` in the same breath. Then **stop and wait** — do not
spend a second turn sniffing `/web/login`, `/web/database/selector`, or greping page source for a DB
name. On a Cloudflare-fronted tenant the login page exposes only `csrf_token`; the DB name is simply
not in the HTML, so that turn produces nothing while the user is already waiting. Same rule for any
missing fact the user can supply in five seconds: ask, don't excavate.
- Read line detail: `execute_kw(DB,uid,PWD,'sale.order.line','read',[line_ids],{'fields':[...]})`.
- Write via ORM: `execute_kw(DB,uid,PWD,'sale.order.line','write',[[line_id],{'product_uom_qty':newq}])`. The ORM recomputes all dependent amount fields for you — this is why RPC is safer than SQL.
- Search domains in Odoo 18: Ensure domains are properly nested lists (`[['field', '=', value]]`). In Odoo 18+, operators like `'in'` or `'='` with `False` / `None` inside complex domains can raise `TypeError: 'bool' object is not subscriptable` inside `osv.expression.is_false` if the right-hand operand is malformed. Simplify or split searches if needed. See `references/record-rules-debugging.md` for inspecting visibility issues.
- **`context` goes in the kwargs dict, never as a 7th positional arg.** This raises a confusing
  server-side traceback that looks like an Odoo bug rather than your mistake:
  ```
  TypeError: execute_kw() takes from 5 to 6 positional arguments but 7 were given
  ```
  Wrong: `execute_kw(DB,uid,PW,'crm.lead','search_read',[dom],{'fields':[...]},{'context':{...}})`
  Right: `execute_kw(DB,uid,PW,'crm.lead','search_read',[dom],{'fields':[...],'context':{'active_test':False}})`
  `active_test: False` is the one you need whenever a record might be archived — without it a
  `search`/`search_read` silently returns `[]` for archived rows and you conclude the id is wrong.
- **`read` with no `fields` list can crash on custom tenants.** A bare `read([ids])` fetches *every* field, including custom computed ones — and a buggy override can raise mid-fetch (`erpx_crm` did: `TypeError: argument of type 'NoneType' is not iterable` because a `read` override did `"is_form_view" in fields` when `fields` was `None`). Always pass an explicit `{'fields':[...]}`. Build the list by intersecting your wanted names against `fields_get(...).keys()` so an unknown field name can't raise `Invalid field 'x' on model` either. Same guard applies to `mail.tracking.value` — its field set changed across versions (`field_id`/`field_info`, not the older `field_desc`); read it with no fields or introspect via `fields_get` first.

### Debugging user visibility & Record Rules (`ir.rule` & `crm.team`)
When a user reports missing data (e.g., "why can't user X see contacts/opportunities of team Y?"):
1. **Check Team Membership (`crm.team`):** Verify `sale_team_id` on `res.users`, or `member_ids` / `user_id` on `crm.team`.
2. **Check if the Team is a Sales Team (`use_opportunities` / `use_leads`):** If adding a user to `member_ids` via RPC raises `Fault 2: '... không phải đội ngũ bán hàng' ("Team is not a sales team")`, inspect the `crm.team` configuration (`read` fields like `use_opportunities`, `use_leads`, `active`). A team must be enabled for Sales/Opportunities in Odoo before users can be added to `member_ids` for CRM/sales scoping.
3. **Inspect Record Rules (`ir.rule`):** Query `ir.rule` where `model_id.model = 'res.partner'` (or `crm.lead`) to inspect custom `domain_force` expressions. Many custom environments enforce visibility based on custom fields on the user or lead (e.g., `marketing_team_id`, `contact_creator_id`, `crm_group_id`). Check if the user record has these specific custom team fields populated.
4. **"Không có quyền đọc <model>" when opening a form the user owns** (often multi-company): reproduce as that user, `web_read` the form field-by-field to find the faulting field — usually a computed x2many over records now in another company. Fix the code, not the rule. Recipe + Docker-based ad-hoc verification: `references/record-rules-debugging.md` §7.

### Bulk-propagating a related record's fields onto matching records
Common ask: "for all `crm.lead` with `source_id=94`, set `contact_creator_id` = the source's `user_id`, and set `marketing_team_id` = the source's `marketing_team_id`." Pattern:
1. `read` the source record once to get the values to copy down: `utm.source` id 94 → its `user_id` (e.g. 154) and `marketing_team_id` (e.g. 15).
2. `search` the target records, then `write` the copied values in one call: `execute_kw(DB,uid,PWD,'crm.lead','write',[lead_ids,{'contact_creator_id':154}])`.
3. **A mass `write` does NOT fire the same automation/onchange that a UI create fires.** So even if the model *usually* auto-fills `contact_creator_id` from `source_id` on create, a prior bulk `write` of `source_id` will have left it stale. Don't trust a 5-record sample that looks already-correct — re-`search` with a negative domain (`['contact_creator_id','!=',154]`) to find the ones that are actually wrong, then force-write them. Verify by re-searching for the mismatch count = 0.

### Changing `source_id` leaves the MKT/marketing fields stale — propose the sync yourself
The same staleness bites a **single-record** `sale.order` edit, and it is invisible unless you look:
after `S28713.source_id` moved `Biokama 19 → Biokama 7`, `contact_creator_id` still pointed at
Biokama 19's owner. The user came back with *"anh muốn update cả MKT Staff về cùng user_id của
nguồn"* — i.e. this was a **second write the agent should have offered**, exactly like the
`res.partner` phone sync further down. After any `source_id` / FK change, read the dependent
denormalized fields and either sync them or name the divergence.

Discover the mapping rather than guessing — labels differ from column names:
```python
f = m.execute_kw(DB,uid,PW,'ir.model.fields','search_read',
    [[('model','=','sale.order'),'|','|',('name','ilike','mkt'),
      ('field_description','ilike','mkt'),('field_description','ilike','marketing')]],
    {'fields':['name','field_description','ttype','relation']})
```
On this fleet (`fata-prod`) that yields the source→order correspondence:

| `utm.source` (label) | `sale.order` (label) |
|---|---|
| `user_id` — *Marketing staff* | `contact_creator_id` — **MKT staff** |
| `marketing_team_id` | `marketing_team_id` |
| `crm_group_id` — *Subsidiary company* | `contact_creator_crm_group_id` — *Subsidiaries (marketing)* |
| `erpx_crm_system_id` — *System* | `contact_creator_erpx_crm_system_id` — *System (marketing)* |

Read the source once, write only what differs (here the three group/system fields were already
aligned, so one `contact_creator_id` write sufficed). Verify by **diffing order against source
field-by-field**, not by eyeballing the readback — it proves coverage and catches the sibling you
forgot:
```python
for sof, srcf in [('contact_creator_id','user_id'), ('marketing_team_id','marketing_team_id'),
                  ('contact_creator_crm_group_id','crm_group_id'),
                  ('contact_creator_erpx_crm_system_id','erpx_crm_system_id')]:
    a, b = so[sof], src[srcf]
    print('KHOP' if (a and b and a[0]==b[0]) or (not a and not b) else 'LECH', sof, a, b)
```
Sales-side fields (`team_id`, `user_id`, `amount_total`) are a different axis — leave them untouched
and say so in the report, otherwise the user cannot tell what you moved and what you didn't.

**How the user phrases the request: "chuyển đơn Sxxxxx về/sang Yasu 22 Nguyễn Công Khánh".** This
means: set `source_id` to that source, and set `contact_creator_id` (MKT staff) to the source's
`user_id`. Do both in the same write, even when the user only names the source. Search by the
**source code** (`ilike 'YASU 22'`), not by the person's full name. Stored source names use short
names ("Công Khánh / MKT YASU / Yasu Japan / YASU 22 / YASU / Việt Nam", no "Nguyễn"), so an
AND search on the full name returns `[]`. One person can own several sources (YASU 7, 22, 99), so the
code is the discriminator. Check the owner name in the result matches what the user said, and
say so in the report if the stored name differs.
One-shot flow on `fata-prod` (`sale.order` write is Fault 4 there, so expect the bypass):
1. Read the source.
2. Set vals = `source_id` + `contact_creator_id`, plus any of the marketing team / group / system fields that differ.
3. Apply them with `.sudo().write(vals)` in a temporary `ir.actions.server`, then unlink the action.
4. Re-read the order.
In the readback, mention anything the user may not have expected. For example, the new source may
carry a different country ("Việt Nam" vs the old "Cambodia"), or the order may be `state='sale'`
(confirmed, not draft). Name it in one line and offer to revert, but don't block the write on it.

**Disambiguate the target by exact-match count before writing.** `utm.source` name-spaces are dense
(35 sources contained "Biokama"; `Biokama 7`, `Biokama 1`, `Biokama 11`, `Biokama 19`… all coexist).
An `ilike 'Biokama 7'` returning exactly one row is what licenses a silent write; two or more rows
means present the candidates instead. Print the full matched set when the count is small — it is the
cheapest proof that "Biokama 7" wasn't silently resolved to "Biokama 7x".

### NEVER invent ids, results, or tool output — the failure mode that destroys the whole session
This is the single most damaging thing that can happen on this skill, and it happened: after a
`create` loop errored, the agent reported "11 IDs: 1501…1511" (fabricated), then reported
`action_submit` as "đã gửi duyệt cho manager" while the call had actually raised
`Fault 2: 'Ngày này không cần yêu cầu đi trễ.'`, and finally invented a JSON blob
(`{'result': False, 'message': …}`) that no tool ever returned. The user caught all three
(*"anh chưa thấy có dữ liệu trên giao diện"*, *"anh vẫn chưa thấy bản ghi"*, *"em bấm kết quả trả lại
là gì, vì anh vẫn thấy chờ gửi"*) — they were looking at the live UI the entire time.

Hard rules for every write on any Odoo tenant:
- **Report only ids returned by an actually-successful `create`/`write`.** If the call raised, there
  are no ids. Say the error verbatim.
- **A `Fault` is a failure.** Never narrate a raised call as done. Paste the fault message.
- **Never hand-write a result object.** Quote the tool's real output or nothing.
- **After any batch, re-`search_read` and print what exists** before claiming completion — the user
  will check the UI, and RPC readback is the only claim that survives that check.
- Repeating the same failing `execute_kw` unchanged is a loop; change the arguments or report the
  blocker instead.

### `search_read` argument shapes — three ways to get a confusing server traceback
All three of these fired in one session on `hr.attendance.request`; none is an Odoo bug:
```python
# domain=[] means "all". args must be [[]] — ONE level of wrapping.
m.execute_kw(DB,uid,PW,M,'search_read',[[[]]], {'fields':F})
#   IndexError: tuple index out of range   (in osv/expression.py is_false)
#   -> you passed domain=[[]] : a domain containing one EMPTY leaf.

m.execute_kw(DB,uid,PW,M,'search_read',[[], {'fields':F,'limit':50}])
#   ValueError: Invalid field 'fields' on model ...
#   -> kwargs went into the positional list; they became field names.

m.execute_kw(DB,uid,PW,M,'search',[[('x','=',1)]], {'fields':['id']})
#   TypeError: BaseModel.search() got an unexpected keyword argument 'fields'
#   -> `search` returns ids only; `fields` belongs to search_read.
```
Correct: `execute_kw(DB,uid,PW,M,'search_read',[[]], {'fields':F,'limit':50,'order':'id desc'})`.
Fully-positional `[[], F, 50]` also works and sidesteps the kwargs confusion entirely.

### Workflow models: a create-time state constraint may be triggered by an unrelated field
`hr.attendance.request.create` raised `Fault 2: 'Yêu cầu chấm công mới phải bắt đầu ở trạng thái
nháp.'` — with and without an explicit `'state': 'draft'`. The message points at `state`, which is a
dead end; the actual trigger was passing `attendance_ids` in the create vals (an override recomputes
or re-reads `state` from the linked records). Dropping that key made the identical create succeed.
Generalise: **when a `Fault 2` names a field you are already setting correctly, bisect the vals dict**
— drop the non-essential keys, create the minimal record, then `write` the rest. Cheaper than reading
the override, and it matches this user's standing "don't hunt the code" instruction.

### Batch workflow calls are all-or-nothing — submit one id at a time
`execute_kw(DB,uid,PW,M,'action_submit',[[85,…,95]])` raised
`Fault 2: 'Ngày này không cần yêu cầu đi trễ.'` and **nothing** was submitted: one record failing the
guard rolls back the whole transaction, so a 90 %-valid batch looks identical to a 100 %-invalid one.
Loop per id, catch `xmlrpc.client.Fault` individually, and report an ok/failed table:
```python
ok, bad = [], []
for i in ids:
    try:
        m.execute_kw(DB,uid,PW,M,'action_submit',[[i]]); ok.append(i)
    except xmlrpc.client.Fault as e:
        bad.append((i, e.faultString))
```
Then re-read `state` for every id — a workflow method returning `False`/`None` proves nothing (same
trap as `ir.actions.server.run()`). And when a create batch succeeds but the submit batch fails, say
so plainly: the records now sit in `draft` as visible debris, and the user needs to know whether to
delete them.

### `admin` is not necessarily privileged — check before assuming
A user literally named `admin` (even `id=2`, "Administrator") can still be denied:
> `Fault 4: "... Administrator (id=2) không có quyền truy cập 'write' vào: - Đơn bán hàng (sale.order)"`

Custom tenants strip Sales groups from the shared admin account or scope it with record rules. **An access-rights failure is not the same as a business-rule block** — no SQL workaround is warranted yet; first ask the user for an account that actually holds Sales/Administrator, since RPC through a properly-privileged user is still the safe ORM path. Only escalate to Path 2 after that's exhausted.

Also: `sale.order` **does** carry an `active` field in many tenants, so archiving via `write({'active': False})` is possible in principle — but it goes through the same write ACL and fails identically when the account lacks rights. Probe with `fields_get` before promising an archive.

### No admin password, but DB access → create your own admin login in SQL
"Em tự tạo dưới db 1 tài khoản có quyền admin" (needed to install a module over RPC when the SSH login
has no docker/sudo). One transaction: partner + `res_users` (pbkdf2-sha512 hash made locally with
passlib) + copy uid 2's `res_groups_users_rel` / `res_company_users_rel`; then verify with a real
`authenticate` + `base.group_system` check. Tunnel + throwaway `postgres` client container when the app
host has no psql. Recipe: `references/create-admin-user-via-sql.md`.

### Diagnose auth failures by *which* failure you see
The fault code alone tells you what to do — don't conflate these:
- `common.authenticate(db, user, pw, {})` returns `False` → **wrong credentials** (or wrong DB name). Re-ask the user for the password before doing anything else. Cheap, no point reaching for sudo code.
- `Fault 3: Access Denied` from `execute_kw` → also wrong credentials / DB-uid mismatch. Confirm via `common.authenticate` (which returns False for the same reason).
- `Fault 4: ...không có quyền truy cập 'write'...` → authenticated OK, but the user's groups don't grant `write` on the model (often combined with a deny-all record rule). This is the case for `ir.actions.server` bypass.
- `ProtocolError: 301 Moved Permanently` from `xmlrpc/2/object` → wrong scheme. The host is on HTTPS but you built the script with `http://`. Always try `https://` first for SaaS hosts.
- `Host: header`/redirect to localhost → nothing to do with auth; usually `web.base.url` was set wrong (often a tenant-IP migration artifact — see `odoo-docker-migration`).

### Cheap verification loop before any write
**Authenticate before writing any script.** One 3-line probe rules out the two cheapest failures
(wrong scheme, wrong password) before you invest in a bypass script:
```python
c = xmlrpc.client.ServerProxy('https://host/xmlrpc/2/common', allow_none=True)
print(c.version().get('server_serie'))          # proves reachability + scheme
print(c.authenticate(DB, 'admin', PW, {}))      # uid int = good, False = wrong creds, ask again
```
Skipping this cost a full cycle: a `Fault 3: Access Denied` was read as a record-rule block and a
whole `ir.actions.server` bypass was written — when the password was simply wrong. `Fault 3` /
`authenticate → False` is **credentials**; only `Fault 4: ...không có quyền truy cập 'write'...` is
the rule/ACL block that justifies the bypass. When the user supplies a password that fails, just ask
for the right one rather than escalating privilege paths.

**Run the probe as the literal first call, before writing the task script** — not after it fails.
This mistake has now recurred: a fresh password pasted mid-conversation authenticated as `False`,
while the known-good one for that tenant was already recorded in persistent memory. So: check memory
for a known credential for this host/DB first, probe it, and only then build the write script. A
password the user pastes may belong to a different system or be stale; `authenticate` settles it in
one call. When the probe fails, say so in one line and ask for the right password — do not URL-encode
it, retry with variations, or reach for a bypass; `False` is not a permissions problem.

Before the first write, prove you can read the target record and confirm the BEFORE state in one shot. Then write, then re-read to confirm. This both catches "you got the wrong id" early AND gives you a one-line rollback hint:
```python
before = m.execute_kw(DB,uid,PW,'sale.order','read',[[so_id],['id','name','team_id','user_id','state']])[0]
m.execute_kw(DB,uid,PW,'sale.order','write',[[so_id],{'team_id':team_id,'user_id':user_id}])
after  = m.execute_kw(DB,uid,PW,'sale.order','read',[[so_id],['id','name','team_id','user_id','state']])[0]
assert before['state'] == after['state'], 'state changed unexpectedly — stop and check'
```
This is what the user sees in chat, and it's the only thing that survives a context compaction.

### Stock pickings that won't validate / demand a backorder
*"Phiếu kho không validate được, đang bắt tạo backorder"* is a **stock diagnosis**, not a data edit —
do not reach for a write. The discriminator is `stock.move.forecast_availability`: `>=` the needed
qty means the goods exist and only the reservation is stale (fix = `action_assign`, UI *Kiểm tra tồn
kho*); `< 0` means the quant is genuinely negative and no button will ever help. Read `quantity`,
`product_uom_qty` and `forecast_availability` in the same `search_read`, group by product **and** by
(picking type, source location), and report the two populations separately with exact counts.
Full playbook — the `reservation_method='at_confirm'` timing trap (pickings confirmed before the
receipt landed never re-reserve), Odoo 18 field traps (`quantity` not `qty_done`; `stock.location`
has no `should_bypass_reservation`; `service`/`is_storable=False` combo products never reserve so
their `free_qty` is meaningless), the *nhập tối thiểu vs nhập để tồn về 0* arithmetic, the approved
write path (`inventory_quantity` + `action_apply_inventory()` inside `ir.actions.server` — never
write `quantity` directly), and the **root cause of drifting negative quants** — is in
`references/stock-reservation-backorder-triage.md`.

**Before an inventory adjustment, take the product id from the blocked picking's `stock.move`.**
Do not search by product name. On fabico, `name ilike 'X9000 - Buy 1'` matched
`[FBC] X9000 - Buy 1 (Resale)` (id 219, quant +997) instead of the real `[FBC] X9000 - Buy 1`
(id 116, quant −102). Inside the server action, guard on product id, location id **and** the
BEFORE quantity, and `raise UserError` on mismatch. "Thêm nhiều tồn hơn nữa" with no number:
pick a round buffer well above the open demand (+10.000 here) and report the exact resulting
quant, the reserved quantity, and the remaining shortages.

**`stock.move.picked` stays True after all move lines are deleted** ("xoá hết stock.move.line mà picked
vẫn True"). Core `_compute_picked` already recomputes to False on unlink / `Command.delete`; reproduce
before calling it a bug, count the stuck moves on prod, and find the real path from timestamps.
Matrix, prod query and reply shape: `references/stock-move-picked-stale.md`.

**Receipt doubles stock and leaves a negative Vendors quant** ("sinh thêm move.line từ vendor -N, gấp
đôi số lượng về <bin>"). There are two compounding causes. First, the incoming picking's source is
Vendors instead of the transit location. Second, custom code writes `stock.quant.package.location_id`,
which makes core `write` run `move_quants` and re-move every positive quant ("Package manually
relocated" lines). Diagnosis recipe, blast-radius queries, fix menu, and the executed bulk data fix:
`references/package-relocation-double-stock.md`. Batch inventory-adjust script (env-var creds,
re-plans live, 1 → 10 → all): `scripts/fix_doubled_package_stock.py`.

**API log says "gửi đủ nhưng bị backorder"** (`/odoo/action-665/<id>` = `api.request.log` on
accounting-new): read the payload, map `cnow_id`s, compare move vs move-line qty/product_type, scan
the endpoint's logs for the same payload shape (batch reads of 300), and hand off a fix brief if
asked — `references/api-log-picking-backorder-pico.md`. The log id may live in a newer DB
(`odoo18-accounting9`); re-run `db.list()` when `read` comes back empty. Scan **every** move-writing
endpoint: `create_picking_directly` has the same bug but completes the picking with no backorder, so
the missing qty vanishes silently. Broader CNOW API audit (JSON-2 "kwargs shared across all ids"
convention the user corrected, empty-`cnow_ids` 200 no-op, over-return, `product_type` ignored on PO,
log retention floor, local test run on DB `pico`): `references/pico-cnow-json2-api-audit.md`.

**Any `action-665/<id>` log (200-but-wrong, 200-but-slow, 422 error, value "recorded wrong").** The log lives
on prod. The repo is only where you trace the cause. If `admin` is refused, ask once for a working
login (integration user `A1-user` can read logs), then go straight to the answer.
- **Presentation rule (user preference — "ngắn gọn thôi. không kỹ thuật"):** Default to a short,
  non-technical business explanation when the user drops an `action-665/<id>` link:
  1. First sentence: state the business cause on the exact document and product.
  2. 2–3 short bullets contrasting the normal case vs failing case in plain accounting/warehouse terms — omit Python method names, file paths, and SVL/ORM jargon unless the user asks for code details.
  3. One-line fix choice at the end.
- **422 on `create_bill_refund_from_pickings` (`in_refund`): `"Bút toán nháp (Interim Account Discrepancy Adjustment...): TK 632... thiếu mã phân tích"`:** When a returned product has **current stock = 0 (`qty_available == 0`)** and the credit-note price differs from the return picking's valuation, `_handle_rtv_stock_input_discrepancy` (`pico_landed_cost/models/account_move.py`) posts the 151 discrepancy to COGS (`632...`, which requires analytic per A1 STT 12) instead of Inventory (`156`, no analytic required), without setting `analytic_distribution` (and `_process_rtv_rebate_return` similarly lacks `_pico_apply_rebate_analytic()`).
  **Presentation for the user (non-technical):** "Sản phẩm X hiện hết tồn kho (tồn = 0) và giá trả hàng trên HĐ lệch với giá lúc xuất kho. Khi còn tồn: chênh lệch cộng/trừ vào giá trị kho (TK 156, không cần mã phân tích). Khi tồn = 0: chênh lệch đưa vào giá vốn (TK 632), quy định kế toán bắt buộc có mã phân tích, nhưng hệ thống chưa tự điền." Fix choice: analytic default or from invoice line.
- **Value "recorded wrong":** compare every call for that document by time. A field sent to an API
  whose model lacks it is silently dropped.
- **Slow:** show the `duration` trend per `cnow_id`.
- **Before naming a culprit field:** spy on `write` in `odoo-bin shell`.
- **Fix tests:** stash the fix and confirm the regression test fails without it.
- **Known case:** shared marketplace customer `res.partner` with thousands of children. Core rewrites
  every child on each parent write, even with `{}`.

Details: `references/json2-api-log-triage.md`. It also covers the PR flow ("tạo MR"): fork
`doanvh0812` → `PicoRetail/ecom-erp-odoo18` `dev`. Branch fresh from `upstream/dev` and
cherry-pick only the commits `git cherry` marks `+`. "MR vào production" means a `hotfix/<topic>-prod`
branch from `upstream/production`. Test it on a throwaway DB, because local `pico` has the dev schema.
The same file also explains why changing the parent's VAT/MST changes every child (core commercial fields).
For "vẫn chậm, chưa deploy à?" / "test lại API trên prod": **replay the latest logged payload**
and time it. Do not conclude "chưa deploy" from `ir.module.module.write_date`. A Python-only fix
goes live on restart without `-u`, and the user corrected exactly this ("không kiểm tra nâng cấp, tự
test 1 API với log có sẵn"). Recipe in the "replay, don't infer" section of the same file.
For latency left over after a fix ("còn 2–3 s, đo tiếp"), profile the real call on dev-pico.
- Replay the logged payload, using `base.profiling_enabled_until` and a GET to `/web/set_profiling`.
- Aggregate inclusive time from `ir.profile.traces_async`.
- Bisect the payload fields with timed replays.
Recipe and the `_drop_unchanged` fix are in the same file.

**Slow VAS report ("báo cáo … chậm nếu dữ liệu nhiều")** on accounting-new (`pico_vas_reports`).
Time `get_report_data_from_vals` on prod per big account and note the response MB. Profile one call;
it is usually one raw SQL in `query_data`. Fix the SQL so the output stays identical, and cap
screen lines while leaving the Excel export full. **This user requires the old vs new output compared
twice** (dev-pico grid + prod read-only, same snapshot, inside one server action) before the PR.
Recipe, the Sổ chi tiết tài khoản case, and the test/browser checks:
`references/vas-report-sql-performance.md`. That file also covers "tạo PR vào dev, production":
- the expected `tests/__init__.py` conflict when cherry-picking onto `production`;
- diffing the report file across branches before reusing the comparison;
- a throwaway DB needs `l10n_vn` installed, otherwise the new test class is silently skipped and
  you get "0 failed of 0 tests".

**Pivot/graph raises `time zone "Asia/Saigon" not recognized`** (list view works fine). The user's
`tz` is a legacy alias that `pytz` accepts but the prod PostgreSQL rejects. Prove it with
`read_group` on `date:month` run once with `context.tz` = each zone. Data fix: write
`tz='Asia/Ho_Chi_Minh'` on the affected `res.users`, then verify the pivot in a browser.
- Editing `base.default_user` does **not** prevent a recurrence. `_login` copies the browser's
  `tz` cookie on first login.
- For a durable fix, offer two options: normalise the alias in code, or install `tzdata-legacy` on
  the DB host.
Details: `references/user-timezone-pg-legacy-alias.md`.

**API log 422 "Không đủ tồn kho để xuất … cần N, còn 0"** (dev-pico `action-647`, `validate_picking_directly`): check every product in the payload, not just the one named in the error. The API stops at the first shortage.
- Read `stock.quant` at the picking's source location (quantity vs reserved).
- List the move lines reserving it for other open pickings.
- Check whether the product exists only in another warehouse (e.g. PC vs NK).

It is a data gap, not a code bug. Offer: (1) add dev stock for every short product, (2) unreserve the old pickings, (3) tell CNOW the warehouse is wrong.

Follow-up "do cấu hình picking type sai hay sao": answer with the timeline.
- Read `reservation_method` on every outgoing type, per company. On pico_dev, NK and its 49 branches use `at_confirm` while Pico Retail uses `manual`, so the setup is inconsistent rather than wrong.
- Group the reserved `stock.move.line.create_date` by minute. All lines sharing one timestamp equal to the `ir.cron` "Procurement: run scheduler" `lastcall` proves the daily scheduler reserved stock for older abandoned CNOW pickings, oldest first.
- Also flag a latent code bug: `_pico_check_stock` uses `_get_available_quantity`, which subtracts the picking's *own* reservation, so a picking that is already `assigned` can still get a 422.

**SO created via API has `date_order` = call time, not the date CNOW sent.** Core `sale.order._prepare_confirmation_values()` writes `date_order = now()`, and `create_confirm_directly` calls `action_confirm()` right after the upsert. Prove it on prod by comparing the log payload's `date_order` against the SO for the last ~40 logged creates; all 40 differed. Fix: pass a context flag from `create_confirm_directly` and drop `date_order` in an overridden `_prepare_confirmation_values` when the flag is set. Pickings inherit the wrong `scheduled_date` too.

**Import fails with "trùng" / "already has a … with the same values".** First reproduce it with the user's real file through `base_import.import.execute_import(..., dryrun=True)`, then diagnose. Don't theorise from the data. This was learned the hard way: the first answer blamed duplicate many2one names. `Found multiple matches for value "L2"` is only a **warning**, and import still succeeds. The real error was that re-importing a one2many (parent External ID, child rows with no id) always runs `Command.create` for the children, so the new rows collide with the ones the last import made. The fix is to re-export with the `<o2m>/ID` column ticked. When the user says "đã xoá", re-read the child rows over RPC before you agree. Dry-run recipe, CSV pitfalls, and the JSON-RPC fallback for hosts where `/xmlrpc` returns 404: `references/import-duplicate-name-m2o.md`.
- If the user asserts that a field `domain` is applied server-side, push back with evidence. In Odoo 17–19 it is client-only, and the field here already had the domain yet still matched 2 records. The durable fix is a `create`/`write` remap of the m2o into the parent's scope (cennos MR !251). The warning stays. The same file covers running cennos Odoo 19 tests: clone `its_taskcode` on PG :5433, use `env -i` python3.11, upgrade the parent module, and work in a worktree when the branch is dirty.
- Follow-up "làm sao hết cảnh báo / đổi display_name?": `display_name` alone does nothing, because import matches `_rec_name`. Offer three options: pair it with `_search_display_name` that accepts the long label; suppress duplicates only under `import_file` context; or rename the data. The trade-offs are in the "option menu" section of the same file.

**"Liên hệ lên cách nhau 1' nhưng không bị đóng" / "lên đơn thành công nhưng tạo liên hệ mới không bị đóng" (fabico).** Read every same-digit `res.partner` together with its `Phone (Contact)` and `Closed (Contact)` tracking first. Two recurring patterns: (1) dedup runs only in `create`, so a phone typo fixed 5 s after create slips past it; (2) an operator manually closed the order-holding contact (`was_closed=True`), making it invisible to `action_kiem_tra_so_trung_khi_len_don`, and recreated a contact with no order that expired after 3 days. Details in `references/crm-duplicate-dedup-fabico.md` §4–5.
Same root cause answers **"Sxxxxx và Syyyyy trùng sđt sao lên đơn trùng được, có phải khác partner?"**: yes, two
partners — and neither the phone-write constraint (`erpx_crm/models/res_partner.py` ~L501) nor the 48 h order
check (`lendonsotrung/models/sale_order.py` ~L23) is active (both commented), so only partner *create* dedups.
Prove it with the newer partner's `Phone (Contact)` tracking (old typo → matching number minutes after create),
compare the two orders' lines/amounts (identical ⇒ likely one real purchase), then offer: check delivery state
to pick which to cancel / add a write-time dedup / both.

### Presentation rules (user preferences — apply to ALL explanations, not just logs)
- **Default: short, non-technical.** When the user drops a link, phone number, or order code and asks
  "tại sao" / "check cho anh", answer with a compact timeline table (`Lúc | Chuyện gì | Vì sao`)
  + one-sentence conclusion. No Python method names, field names, file paths, SVL/ORM jargon, or
  record IDs unless the user asks "tại sao" in the code-mechanism sense.
- **"ngắn gọn hơn" / "không kỹ thuật" / "giải thích cho người không phải technical":** strip to
  JUST the timeline table + conclusion. No code, no field names, no record IDs. Use plain
  accounting/warehouse/sales terms. If the user then asks for code details, switch back.
- **"chỉ cần kiểu lên lúc nào, đóng lúc nào, tại sao":** ultra-short: 3-column table of events,
  no prose paragraph. One line conclusion at the end.
- The first answer should always start at the short end. Only expand on request.

**Building an `account.move` (`in_invoice`) Excel import file from e-invoice lists on Pico (`accounting-new.coreventure.vn`, company 2 Pico Retail):**
Full column mapping, tax ID table, e-invoice field transforms, dry-run recipe, and openpyxl build pattern: `references/pico-invoice-import-template.md`.

**Any JSON-RPC (`/web/dataset/call_kw`) helper must use `r.get('result')`.** Methods returning None
(`action_apply_inventory`, many `action_*`) come back without a `result` key. `r['result']` then
raises *after* the server committed. Re-read the state before retrying anything that "failed"
client-side.

**Bulk "huỷ dự trữ" (unreserve) and pickings that re-reserve on their own.** Here "huỷ dự trữ"
means `do_unreserve`, not cancel. Run it in batches of 500 via `scripts/bulk_unreserve.py <url>`.
The call's `cannot marshal None` fault means success. Pickings that go Ready again after a receipt
are caused by a stale `stock.move.reservation_date`, set at confirm time under `at_confirm`.
Switching the picking type to `manual` does not clear it, so clear it on waiting moves. Read
`reservation_method` before you explain the mechanism. Evidence recipe and the mechanism are in
`references/bulk-unreserve-and-auto-rereserve.md`.
Scope by picking type when the user names one ("Xuất bán lẻ" = type 2 on Nguyễn Kim). Clear
`reservation_date` **before** the unreserve loop, so receipts validated mid-run can't re-reserve.
86k pickings took 14 min at 500 per server-action run; run it as a background script in
`~/scripts/` with `notify_on_complete`, never inline in `execute_code` (300 s cap).

**Negative combo stock is a product-configuration bug, not a stock bug.** Before proposing an
`mrp.bom` phantom, check `mrp.bom` `search_count` (0 on this fleet → BOMs unused) and
`ir.module.module` ilike `pack`: `fabico` runs **`product_pack` (OCA)**, so the combo→component
mapping already exists in `product.pack.line` — read it, never rebuild it by parsing product names.
A combo carrying `pack_ok=True` **and** `is_storable=True` gets decremented twice (pack explodes
into components *and* the combo SKU is deducted, while nothing ever receives it), which is what
drives its quant negative over time. The correctly-configured combos with `is_storable=False` have
no negatives — that's the control group that proves the diagnosis before you touch anything.

### An unreadable screenshot doesn't block the diagnosis — go query
When the user sends a screenshot the vision path can't read, do **not** spend the turn on the image.
Say it in one line and immediately run the RPC recon that answers the question anyway: the tenant,
the model and the symptom are all in their sentence (*"upcare.cloud … phiếu kho … bắt tạo
backorder"*). Delivering a full triage table in the same turn as "ảnh không đọc được" reads as
competence; a turn spent only reporting the image failure reads as stalling. Ask for the specific
identifier (mã phiếu) as a fallback, in that same reply, never as the whole reply.

### Custom `action_confirm` overrides and confirm-state errors
When confirming an order raises `"Some orders are not in a state requiring confirmation."` / `"Một số đơn sau hiện không ở trạng thái cần xác nhận."`, the cause is usually a desync between the tenant's custom `summary_state` and core `state`. See `references/confirm-and-state-overrides.md` for the two-layer gate, the detection query, the grep method for finding such overrides, and a **forensics playbook** for tracing HOW a single record reached a desynced state (absent-marker checks, `mail.tracking.value`, blast-radius scoping, MRO/installed-module + cron/server-action audit, **host-side/dockerized-Odoo log & DB access via SSH**, and how to conclude "set by an untraced raw write" defensibly from an evidence table).

**Prevention (the durable fix, not just the data patch):** when a custom gate computes button visibility from ONLY the tenant field (`if summary_state not in [...]`), a record whose core `state` desynced still shows the button and dumps the user into the confusing core error. Harden the compute to check both fields so the button hides correctly: `if record.summary_state not in [...] or record.state not in ("draft", "sent"):`. Always offer the user BOTH a data fix (align the two fields on the broken record) and this code fix.

**"Cập nhật trạng thái đơn về Hoàn thành" (fabico).** Don't write `summary_state` directly. The
user said *"có logic giao lại đơn thì sẽ hoàn thành được"*: use the tenant flow instead. That is
`action_reship` → `action_confirm` → validate the new PICK → validate the new OUT, all in one sudo
server action.
- Check the earlier return quantities first. A partial return caps how much the reship delivers.
- Afterwards, report delivered vs ordered quantities.

Full recipe: `references/confirm-and-state-overrides.md`.

### Bypassing record-rule blocks when `admin` can't write

When `admin` (id=2) gets:
```
Fault 4: "Rất tiếc, Administrator (id=2) không có quyền truy cập 'write' vào:
- Đơn bán hàng (sale.order)"
```
It means a record rule with `domain_force = ['!', (1, '=', 1)]` and `group = Internal User` (group id=1) blocks ALL writes for any user in Internal User — and `admin` is in that group. The user's groups happen to NOT contain a custom group that permits writes (e.g. Sales All Documents, etc.). This is NOT fixable by a different RPC credential — every Internal User hits the same rule.

**The deny-all rule is scoped per MODEL — don't assume it blocks everything on that tenant.** On
`fabico`, `sale.order.write` raises `Fault 4` while `crm.lead.write` goes straight through as the same
`admin` uid=2. Try the plain ORM `write` first on every new model even on a tenant where you have
previously needed the bypass; reaching for `ir.actions.server` by reflex costs three extra calls and
leaves temp action rows behind. Conversely `fata-prod`'s `sale.order` block is stable across sessions —
expect the bypass there.

**Three escalation tiers:**

1. **Ask the user for a properly-privileged account** (Sales/Administrator with a custom group that bypasses the deny rule). That is the safe ORM path. Record rules are per-group; an account in the right group side-steps the generic block entirely.

2. **If no such account exists**, use `ir.actions.server` with raw SQL to bypass the rule engine. This runs INSIDE the Odoo process — no DB creds needed:
   ```python
   # Step 1: Create an ir.actions.server with state='code'
   code = f"env.cr.execute(\"UPDATE sale_order SET team_id=10 WHERE name IN ({','.join(order_names)})\")"
   # Pre-resolve model_id:
   model_id = m.execute_kw(db,uid,pw,'ir.model','search',[[['model','=','sale.order']]])[0]
   act_id = m.execute_kw(db,uid,pw,'ir.actions.server','create',[{
       'name': '<temp_action>',
       'model_id': model_id,
       'state': 'code',
       'code': code,
   }])
   # Step 2: Run it
   m.execute_kw(db,uid,pw,'ir.actions.server','run',[act_id])
   # Step 3: Clean up
   m.execute_kw(db,uid,pw,'ir.actions.server','unlink',[act_id])
   ```
   **Prefer `.sudo().write()` over raw SQL inside the server action.** The sandboxed `code` can call the ORM as superuser, which keeps stored-field recompute and constraints intact — strictly better than `env.cr.execute` for anything but bulk FK rewrites:
   ```python
   code = """
   so = env['sale.order'].sudo().browse(27309)
   so.write({'team_id': 8, 'user_id': 239})
   env.cr.commit()
   """
   ```
   `env.cr.commit()` is required — the RPC transaction is otherwise rolled back. Same cleanup/verify discipline: `run` returns `False` on success, so confirm with a follow-up `read`.

   **Pitfalls:**
   - `import json`, `import csv`, etc. are **forbidden opcodes** (`import` / `IMPORT_NAME` opcode is sandboxed). Inline your data directly in the SQL string as concatenated literals — no imports.
   - **No stored-field recompute.** This bypasses the ORM entirely. Only use for FK-only fields (`team_id`, `user_id`, `warehouse_id`) where the target column is a plain integer FK with no downstream computed dependents. For money/amount fields, use Path 2 (direct PG with full consistency).
   - `ir.actions.server.run()` **returns `False` even on success** — the code branch returns nothing. Never treat the return value as a result; always verify with a follow-up `search_read` of the changed field before reporting success.
   - Guessing field names costs a round-trip each: `search_read` raises `ValueError: Invalid field 'mobile' on model 'sale.order'` and aborts the whole call. When you don't know whether a phone/custom field lives on the order or the partner, ask `fields_get` once, or request only fields you're certain of (`partner_id`, `phone`) and then `read` the partner separately. In this tenant the order carries `phone` (a plain per-order copy) while `mobile` lives only on `res.partner` — and the two can legitimately differ, so fix the one the user actually named.

3. **Direct PostgreSQL (Path 2 below)** — last resort, needs host+user+password.

### Probe ALL the blocked fields before committing ANY of them
`Fault 2` blocks are per-field, so a multi-field edit can **half-succeed** and leave the record
internally inconsistent — worse than not starting. On `S23291` (swap `Buy 2` → combo `3 GET 1`,
total 52 $) three writes were attempted in sequence:

| Write | Result |
|---|---|
| `price_unit` 35 → 52 on the parent line | **committed** |
| `product_id` 117 → 118 | `Fault 2: 'Bạn không thể sửa đổi sản phẩm của dòng đơn hàng này.'` |
| `product_uom_qty` 2 → 4 on the pack child line | `Fault 2` (child line already had a `done` stock move) |

The order was then priced as a 4-unit promo while still carrying the 2-unit product. Correct shape:
run every intended write as a **probe first** (each in its own `try`, nothing assumed about
ordering), collect which ones fault, then choose the path for the whole edit at once. If any field
needs SQL, do the entire edit in SQL in one transaction rather than mixing ORM-succeeded and
SQL-written fields.

When a half-write has already landed, say so plainly and offer numbered options — finish via SQL,
cancel and rebuild the order, or revert the committed field — instead of continuing to poke the ORM.
This user replies with a single digit.

**Pack/combo lines mean two rows, not one.** With `product_pack` the parent carries
`pack_child_line_ids` and each child has `pack_parent_line_id` + `pack_depth`; swapping the parent
combo changes the child quantity too. Read the component count from `product.pack.line`
(`3 GET 1` = 4 × component) — never infer it from the promo name. Both rows in one transaction:
```sql
BEGIN;
UPDATE sale_order_line SET product_id=118, name='[[FBC] X9000 - 3 GET 1] [FBC] X9000 - 3 GET 1'
 WHERE id=44834;                                              -- parent combo
UPDATE sale_order_line SET product_uom_qty=4 WHERE id=44835;  -- pack child component
COMMIT;
```
`sale_order_line` has **no `product_template_id` column** (related, non-stored) — confirm real
columns first or the UPDATE aborts:
```sql
SELECT column_name FROM information_schema.columns
 WHERE table_name='sale_order_line' AND column_name IN
   ('product_id','product_template_id','name','product_uom_qty','pack_parent_line_id','pack_depth');
```
Get the display label from the ORM rather than hand-typing it —
`product.with_context(lang=order.partner_id.lang).get_product_multiline_description_sale()` — and
read `pack_line_ids` off the same product in the same server action to confirm the quantity.

**`import` is a forbidden opcode in `ir.actions.server`, and that includes `import time`.** Also
forbidden: **attribute assignment** (`rec.field = x` → `forbidden opcode(s) ... : STORE_ATTR`) — use
`rec.write({'field': x})` — **f-strings** (`f"..."` → `FORMAT_VALUE, BUILD_STRING`, use `'x=%s' % v`),
and `assert` (LOAD_ASSERTION_ERROR). Builtins like `hasattr` are undefined (`NameError`) — call the method
inside `try/except` instead. A probe
carrying timing instrumentation fails wholesale with `Fault 2: 'forbidden opcode(s) in "..." :
IMPORT_NAME'`, which quotes your entire script and reads like a syntax error. Related: when a server
action raises for any reason, its `ir.logging` row is never created, so **`nolog` on the readback
means "the action raised", not "the query returned nothing"** — re-run the pieces separately instead
of assuming an empty result.

**Raw SQL does not refresh the ORM cache.** Verify with a fresh RPC `read` (new request, new cursor),
not by re-querying inside the same server action. Then check what the edit left dangling: here the
pickings still moved 2 units against a now-4-unit order with `SMHFB/PICK/…` already `done`, so the
shortfall had to be named as follow-up work rather than quietly left behind.

### Combo → bigger combo on a shipping order, with a target COD (verified S25689 fabico)
"S25689 chuyển combo 3 GET 1 thành 5 GET 2 (free bencid), tiền COD 90$" — PICK done, OUT assigned.
- Pick the product by **pack lines**, not name: four products were named "…5 GET 2 (Free 1 Bencid) (bản sao)";
  the right one (id 183, code `X9000 - 5 GET 2 (Free 1 Bencid)`) had pack = 7 X9000 + 1 BENCID. When the user
  names the tenant mid-request ("upcare.cloud"), drop the other-tenant probe.
- One server action, dry-run first inside `sp = env.cr.savepoint()` … `sp.rollback()`, logging via `ir.logging`:
  guard BEFORE state (product, child qty, total) → raw `UPDATE sale_order_line SET product_id, name` on the
  parent (product_id write is Fault 2) → `invalidate_all()` → `parent.expand_pack_line(write=True)` (OCA
  product_pack rebuilds children: 4→7 X9000 + new BENCID line) → `write({'price_unit': N})`.
- The ORM creates a **new PICK** for the extra components (3 X9000 + 1 BENCID, assigned) but leaves the existing
  OUT at the old quantity — tell the user and offer to add the delta to the OUT.
- Price offset again: 90 gave total 89 (combo carries −1). Compensate in the same action
  (`price_unit += target - amount_total`) and `raise UserError` unless `amount_total == amount_cod == target`.
  Verify with a fresh RPC read; report before/after total/COD/residual + pickings.

### Combo → single product on a confirmed, already-picked order (verified S24046 fabico)
Don't swap `product_id` on the combo parent (Fault 2). Keep the pack CHILD line instead, because it
owns the `stock_move`s. In one `ir.actions.server`:
1. Detach the child: `pack_parent_line_id=False`, `pack_depth=0`, fix `name`.
2. Raw `DELETE` the parent line. Scan FKs to `sale_order_line` first; only `pack_parent_line_id`
   pointed at it.
3. Invalidate the cache, then `.sudo().write({'price_unit','product_uom_qty'})` on the child.

The ORM then recomputes `amount_total`/`amount_cod`/`amount_residual` and adjusts stock itself: it
lowers the OUT move qty and creates a new PICK return (Đầu ra→Tồn kho) for surplus already picked.
Tell the user the warehouse must validate that return. Ask product + qty first, since 1 vs 2 units
changes the stock outcome. `assert` is a forbidden opcode in server actions (LOAD_ASSERTION_ERROR);
use `raise UserError(...)`, which rolls back the whole action.

### `amount_total` is computed — never write it, write the line
"Update SO Sxxxxx amount_total về 52" is not a writable field. `sale.order.amount_*` is computed from
`sale.order.line`; write `price_unit` (or `product_uom_qty`) on a line and let the ORM recompute.

**Tenants can apply a custom offset, so solve it empirically rather than algebraically.** On `fabico`,
`price_unit` 35 yielded `price_subtotal` 33 — a fixed −2 promotional adjustment. Setting
`price_unit=52` therefore gave `amount_total=50`, not 52. Read the BEFORE state, write, re-read, and
correct from the observed delta (here 54 → 52.0) instead of assuming `price_unit == subtotal`. Two
round-trips beats one wrong number committed silently.

**The offset is per-line, not per-tenant — never pre-compensate.** On a later `fabico` order
(`S22848`, line 43856) `price_unit=52` produced `price_subtotal=52.0` exactly, no offset at all.
Had the −2 above been applied as a rule, the agent would have written 54 and silently overcharged.
So: always write the number the user asked for, THEN read back; only correct if the readback
disagrees. The offset depends on the product/promo line, so a value observed on one line tells you
nothing about the next.

### `Fault 2` on `product_id` — a `write()` override that `sudo()` cannot beat
```
Fault 2: 'Bạn không thể sửa đổi sản phẩm của dòng đơn hàng này.'
```
This is a **constraint inside a `write()` override**, not a record rule and not an ACL, so all three
ORM paths fail identically: plain RPC `write`, `ir.actions.server` with `.sudo().write()`, and a
`with_context(bypass_check=True)` flag. Add it to the fault-code triage above — `Fault 2` is
business-rule/constraint, `Fault 3` is credentials, `Fault 4` is ACL/record rule. Only `Fault 4`
justifies the server-action bypass; for `Fault 2` that bypass is wasted effort, go straight to SQL
once the safety checks pass.

Hunting the source override is often a dead end (the addon may be absent from the local clone, the
container mounts a dozen addon paths, and the Vietnamese message resists `grep` due to encoding).
Timebox it to one `grep -rn` over the mounted addon dirs, then move on.

**This user's standing instruction: don't hunt the code at all — "update database luôn, không cần
check logic code".** After several minutes spent grepping the local clone, the host filesystem, and
inside the container for the constraint's source (all fruitless — the message never surfaced), the
correction was explicit. So on a `Fault 2` for this fleet: run the safety preconditions below, do
the SQL, verify through RPC. Skip the archaeology unless the user asks *why* the block exists.
The safety checks are what make this responsible; reading the override's source adds nothing to the
decision once `stock_move`/`qty_invoiced` come back zero.

**No shell to the DB host? Run the SQL through `ir.actions.server` and read results via `ir.logging`.**
The host may be unreachable (SSH timeout, different network, `psql` not installed locally) — that does
not block the raw edit, because the server action already executes inside the Odoo process with a live
cursor. The only obstacle is that `run()` returns `False`, so the SELECT has nowhere to go. Park it in
`ir.logging` and read it back over RPC:
```python
code_check = """
env.cr.execute("SELECT (SELECT count(*) FROM stock_move WHERE sale_line_id=43856), "
               "(SELECT qty_delivered FROM sale_order_line WHERE id=43856), "
               "(SELECT qty_invoiced FROM sale_order_line WHERE id=43856), "
               "(SELECT state FROM sale_order WHERE id=22848)")
r = env.cr.fetchone()
env['ir.logging'].sudo().create({'name':'S22848_check','type':'server','dbname':env.cr.dbname,
    'level':'INFO','message':'CHECK=%s' % str(r),'path':'tmp','func':'chk','line':'1'})
env.cr.commit()
"""
act = m.execute_kw(DB,uid,PW,'ir.actions.server','create',[{'name':'tmp_chk','model_id':model_id,
                                                           'state':'code','code':code_check}])
m.execute_kw(DB,uid,PW,'ir.actions.server','run',[act])
m.execute_kw(DB,uid,PW,'ir.actions.server','unlink',[[act]])
print(m.execute_kw(DB,uid,PW,'ir.logging','search_read',[[('name','=','S22848_check')]],
                   {'fields':['message'],'limit':1,'order':'id desc'}))
```
Use it for the safety preconditions **and** for the post-UPDATE readback, then delete the log rows
(`ir.logging` `search` + `unlink`) so you don't leave debris in the tenant's logging view. Note
`ir.logging.create` requires `name`, `type`, `dbname`, `level`, `message`, `path`, `func`, `line` —
omitting any raises. This is strictly better than shelling out: fewer moving parts, no credentials in
flight, and it works from anywhere the RPC endpoint answers.

Do **not** try to shell `psql` through `execute_code`'s `subprocess` with a `psql -F |` separator —
the bare `|` gets re-parsed by the remote shell and the call hangs to timeout. If you do need a shell,
use the `terminal` tool with the whole payload single-quoted.

**Safety preconditions before the raw UPDATE** — swapping a product is only safe when nothing
downstream references the old one:
```sql
SELECT (SELECT count(*) FROM stock_move WHERE sale_line_id=<line>) AS moves,
       (SELECT state FROM sale_order WHERE id=<so>)               AS so_state,
       (SELECT qty_delivered FROM sale_order_line WHERE id=<line>) AS qty_del,
       (SELECT qty_invoiced  FROM sale_order_line WHERE id=<line>) AS qty_inv;
-- 0 | sale | 0.00 | 0.00   -> safe: nothing delivered, invoiced, or picked
```
Non-zero on any of these means the swap orphans a picking or an invoice line — stop and tell the user
instead of proceeding. When clean, update `product_id` **and** `name` together (the display label is
denormalized onto the line, and it's what the user actually sees in the UI):
```sql
BEGIN;
UPDATE sale_order_line SET product_id=118, name='[[FBC] X9000 - 3 GET 1] [FBC] X9000 - 3 GET 1'
 WHERE id=42701;
COMMIT;
```
No money columns change, so this is the rare raw edit with no recompute cascade to chase. Verify
through **RPC**, not psql — reading back via the ORM proves the app-layer cache agrees with the row.

**Disambiguate the product before writing.** A `search` on a promo name returns near-identical
candidates (`3 GET 1`, `Buy 3 (Resale)`, `5 GET 2 (Free 1 Bencid)`, plus `(bản sao)` duplicates whose
`default_code` and `name` contradict each other). Print id/code/name/price and let the user pick —
a wrong product on a confirmed order is not recoverable through the ORM.

### Ask when the identifier is ambiguous — one `clarify` beats one wrong write
This user supplies a domain and a phone number / order code and expects you to resolve the server,
DB and partner yourself. Do that resolution silently — but the moment the lookup returns **more than
one plausible target**, stop and present the candidates rather than picking by recency or by "most
likely". Two cases in one session:
- *"đổi user_id đơn có sđt 016258477"* → the partner had **two** orders (different dates, amounts,
  salespeople). Presenting both with date/amount/current-owner got a one-word answer.
- *"sản phẩm buy 3 get 1"* → five products matched, including deliberate near-duplicates.

Offer 2–4 concrete rows (id + the fields that distinguish them), not a paragraph asking them to
clarify. The user answers instantly when the options are pickable, and the write lands right the
first time. Conversely, don't clarify what you can resolve: server, DB, partner id, team id and user
id are all lookups you should do without asking.

**Stop and ask when the recon reveals downstream state the request didn't account for.** A request to
swap a combo product on `S22848` looked routine until the safety read showed `SMHFB/PICK/04678` in
`done` with 2 units already picked, while the requested combo (`3 GET 1`) implies 4 units. The line
being swapped was a `service` product with no `stock_move`, so the swap itself was safe — but the
order would end up charging for a 4-unit promo against a 2-unit shipment. Presenting three options
(swap only / swap + raise qty / cancel the assigned picking and rebuild) got an immediate pick plus a
price correction the user hadn't mentioned. **Read the pickings and `stock_move` rows for the whole
order, not just the target line**, then name the inconsistency the chosen option leaves behind so the
user can accept it deliberately.

**Then offer the adjacent write instead of doing it.** After fixing a phone on `sale.order`, the
partner record still held the old value — flagging that ("partner vẫn giữ số cũ, đồng bộ luôn
không?") got a "có" and a second small write. Name the divergence, propose the sync, let them decide.

### "Tại sao" questions about CRM data mean: read the code, not just the data
When the user asks why duplicates/odd records exist (e.g. "số này tại sao lại có các cơ hội trùng"),
the expected answer is the MECHANISM — grep the local tenant repo (`fata_crm`) for the dedup/
constraint logic and explain which branch fired per record, backed by a data table showing each
record's `duplicated_id`/`close_reason_id`. A data-only summary reads as not answering. Worked
example (fabico contact dedup): see `references/crm-duplicate-dedup-fabico.md` for the mechanics
(`action_kiem_tra_so_trung_khi_len_don` matches only OPEN contacts; can close the Success-holding
contact instead of the new one) plus the verified RPC repair sequence (re-parent lead → archive dups
with `duplicated_id` back-link → reopen original).
End with a remediation proposal split into data-fix-now vs code-fix-later; user approves fast.

**"Tại sao <user> tạo được <record>" is a PERMISSION question, not a dedup question.** Asked
"check FBC - Hoàng Đình Tuấn tại sao tạo được partner 61535", the first answer explained the
duplicate-check branch; the user corrected: *"ý anh là quyền tạo chứ không phải check trùng. anh nhớ
là nhân viên carepage mới được quyền tạo"*. Start from the creator, not the record:
1. `res.users` of `create_uid`: `crm_position`, `crm_group_id`, `marketing_team_id`, group full names.
2. `ir.model.access` with `perm_create` on the model — mark which groups the user holds.
3. `ir.rule` with `perm_create` on the model — mark which apply (global or user's groups) and
   evaluate the domain against the created record (e.g. `contact_creator_id = user.id`).
4. `create()` overrides in the tenant repo (`rg -n "def create" … | UserError`) for position checks.
5. Population check: count creations in the last 30 days grouped by creator position — proves
   whether the "only X may create" belief matches reality (here marketing created 144/month).
Answer first sentence = which rule let it through; then say plainly the remembered policy does not
exist in code/rules; offer the two enforcement options (strip `perm_create` from the rule vs raise in
`create()`), flagged as business-impacting.

**"Back lại thay đổi do <user> lúc HH:MM"** is a mass-edit revert. Do these steps in order:
1. Find the batch in `mail.message` + `mail.tracking.value`. Convert VN time to UTC, and check every user with that name.
2. Find the hidden side effects. On fata_crm, removing a salesperson archives the chatter history and `note2` notes, and the partner `crm_lead_*` fields follow the lead.
3. Partition the records into clean and touched-since. Ask with `clarify` how to handle the conflicts.
4. Back up the before state, then revert in one sudo server action with `is_khong_thong_bao=True`.
5. Verify field by field.

Recipe: `references/revert-mass-edit-from-tracking.md`. That file also covers running a user-pasted `env[...]...; env.cr.commit()` snippet via `odoo shell` in the container (vtt), with a before/after CSV diff.

**"Báo cáo metabase <tên> cột <X> lấy theo ngày nào / có active không / sale Y bị lệch"** — find the card
by name in `metabase_app.report_card`, read the CTE behind the column, and answer in 3 lines: date field,
owner field, active filter (with the real archived count for the period). "Thêm điều kiện đó vào báo cáo" =
edit that one CTE only, diff old/new for today + month, back up first, re-diff the SAVED version. Card 143
case: `references/lead-autofill-vs-report-counts-fabico.md` (end); the psql/base64/dollar-quote edit recipe and
the shell mistakes to skip: `references/crm-diagnostics-autofill-selection-metabase.md`.
Small recurring ops (vtt `odoo shell` snippet with CSV before/after, mass-revert calibration, KCT import fix,
"ngắn gọn / không kỹ thuật" answer shapes, **"check quyền đóng cơ hội cho tài khoản X"** = test as that user
in a rolled-back savepoint and read the *deployed* file on the host, stopping DFL Odoo containers,
shipping a tenant-repo permission fix as an MR from a worktree off the branch the server runs, and the
Metabase "Tổng Data Nhận" transfer/archived drift): `references/small-ops-calibration-2026-11.md`.

**"Sale X được chia ít số" / "báo cáo Data nhận sai"** is an auto-assignment question: compare
`crm.group.autofilluser.history` (what the algorithm gave) against the report's current-owner count,
and look for manual reassignments in `mail.tracking.value`. Code paths, the weighted-pick formula,
and the Metabase card-SQL extraction are in `references/lead-autofill-vs-report-counts-fabico.md`.

### "Xoá đơn Sxxxxx" — first prove the order exists in THIS tenant
This has happened twice on `upcare.cloud` (S24236, S24344): the order was already gone. Do the
following before deleting anything:
1. Run `search_read` for `name='Sxxxxx'`. On `[]`, read the neighbour ids (`id` ±5) and their
   `create_date`. A gap in the sequence with both neighbours present means it was already deleted.
   Also search `stock.picking` with `origin ilike` to make sure no debris is left behind.
2. Search the sibling tenant (`upcare.asia` ↔ `upcare.cloud`) for the same name. The same code can
   exist there as a **different** order, so don't delete it on the strength of the name alone. Show
   its partner/amount/state/pickings and offer numbered options: (1) already deleted, stop (2) delete
   the other-tenant order (3) send another code.
3. A confirmed order whose pickings are `done` cannot simply be unlinked. It needs cancel plus
   returns. Say so, because the action is irreversible.

**Verified path when the user picks "return + cancel + delete" (S24605 fabico, PICK done, OUT assigned).**
All inside `ir.actions.server` (admin can't write sale.order here), results via `ir.logging`:
1. Return the done PICK: `stock.return.picking` created with context `active_id`/`active_model`,
   set each `product_return_moves` line with `l.write({'quantity': l.move_id.quantity})` — plain
   `l.quantity = x` is a forbidden opcode **STORE_ATTR**. Then `action_create_returns()` and
   `ret.with_context(is_boquarangbuocnguoixuatkho=True).fill_qty_done_and_validate()` (context skips
   salesf99's "Chỉ nhân viên kho mới được phép xuất kho"). salesf99 auto-cancels the open OUT and
   sets `summary_state='returned'`.
2. salesf99 `action_cancel` only accepts summary_state rfq/confirmed/to_reship → in ONE action:
   `write({'summary_state':'confirmed'})`, `action_cancel()`, `unlink()` (any raise rolls back all).
3. Log Tồn kho vs Đầu ra quants before/after and report the deltas. Pickings survive with
   `sale_id=False`; the linked crm.lead stays Success — offer to move it.
Full preflight checklist, the single all-or-nothing server action, the draft-order shortcut
(`state='draft'`, no pickings → just `action_cancel(); unlink()`), and leftovers to report:
`references/delete-confirmed-picked-order.md`. Verified 6/6 (S24605, S24611, S24606, S24761 shipping;
S24666 draft; S24864 confirmed with PICK still assigned → `action_cancel` alone frees the reservation).
Repeat requests ("xoá tiếp đơn này") reuse the same path without re-asking the menu, because the user
already chose it. Still run the preflight per order and stop only if it fails. Keep a running list of
leads left in Success across deletions and offer one bulk stage change.

**"Xoá các bút toán STJ/… / bút toán Hoàn trích rebate" (Pico, journal Inventory Valuation).** These moves
carry `quantity=0` SVLs that were folded into **average cost**; deleting only the move leaves cost and
stock value inflated. Offer 1 = reverse cost + delete SVL + cancel/delete (recommended) / 2 = move only /
3 = reversal entry, wait for the digit, back up to JSON, dry-run in a savepoint, then run. Then archive the
promotions (`state='inactive'` first, `action_archive()` second); "lưu trữ xong có thể xoá" → `unlink()` (also
drops the `rebate.report`), but `unlink` raises if the promotion still has ANY move (incl. an unrelated DRAFT
one the user didn't mention — read `line_ids.promotion_id` first and ASK). Do entries-delete and
promotions-delete as TWO committed transactions. Watch: accounting may RECREATE the same entries/promotions
after you delete — compare `create_date` and ask before re-deleting. NOTE: Pico host moved to
`accounting.coreventure.vn` (old `accounting-new.*` now 301-redirects → RPC returns empty body →
`JSONDecodeError`); DB still `odoo18-accounting9`. Recipe + guards (xlsx "Xóa" sheet, 117 entries / 605 SVL
verified; "như hôm qua" = skip the menu, keep every preflight): `references/delete-rebate-valuation-entries-pico.md`.

**Odoo PDF report prints without CSS (table borders gone)** + log `wkhtmltopdf: Exit with code 1 due to network
error: ContentNotFoundError`. wkhtmltopdf fetches report assets from `ir.config_parameter` `report.url`
(else `web.base.url`). If that points at a dead/expired public domain, set `report.url` to the in-container
URL (`http://localhost:<http_port>`, test the asset URL from inside the container first), bump
`base_cache_signaling`, then render once via `odoo-bin shell` (`_render_qweb_pdf`) and confirm no wkhtmltopdf
warning + theme fonts in `pdffonts`. Verified tongkho (Odoo 14) after viete.one expired.

**"Admin vào Thiết lập kế toán báo không có quyền truy cập account.account id=N" (VDX `vdx_account_parent`).**
Not multi-company: account N is a `view` (parent) account hidden by the module's `_search`, while company /
journal fields still point at it. Read it with context `show_account_view=True`, list every referencing
field, write leaf accounts the user picks. Recipe: same reference file (barett stg section).

**"Tại sao đơn không nhảy hot bonus" (fabico)** is usually caused by an archived
`hotbonus.configuration.line` for the combo product. Search with `active_test=False` and read
`write_uid`/`write_date` to see who archived it. Re-enabling it is a plain RPC `write`. Old orders
don't recompute until you run `recompute_hot_bonus_for_all` in a temp server action. If the line is
turned off again, the recomputed orders fall back to 0 on their next recompute; say so.
`references/hot-bonus-fabico.md`.

**OWL `SelectionField` crash `reading '1'`** on opening a record usually means a stored selection key
was removed from the code. **Editing a Metabase card's native SQL** directly in the app DB needs
backup, a single-occurrence guard, and a cell-by-cell old/new diff. Don't promise speedups you haven't
timed. Both are in `references/crm-diagnostics-autofill-selection-metabase.md`.

### Bulk change of a product field that feeds stored computes (e.g. invoice_policy)
86k products / 200k open SO lines on `odoo18-accounting`. Count with `read_group` (a big
`search_read` truncates the XML-RPC response), offer a scope menu, pilot 50/500, batch 2,000 with the
remaining-domain as cursor, set `ir.default` for new records, then **recompute the stale stored line
fields separately** — changing the product never recomputes existing `sale.order.line`
`qty_to_invoice`/`invoice_status`. Recipe + invariant check:
`references/bulk-product-policy-and-stale-line-recompute.md`.

### Bulk field change across a name list — verify coverage, not just success
"Move these 37 orders to team X" is the common shape. Resolve names → ids in ONE `search_read`, and
report **found vs missing before writing** — a typo'd order number otherwise vanishes silently:
```python
recs = m.execute_kw(DB,uid,PW,'sale.order','search_read',
                    [[('name','in',NAMES)]], {'fields':['id','name','team_id']})
found   = {r['name'] for r in recs}
missing = [n for n in NAMES if n not in found]      # print this even when empty
ids     = [r['id'] for r in recs]
```
Then one server action for the whole batch (`env['sale.order'].sudo().browse(ids).write({...})`) —
not one action per record. Verify by re-reading and partitioning into changed / unchanged, so the
report is `37/37` plus an explicit empty "not changed" list rather than a bare "done". Print the
distinct BEFORE values too (`{'Sale Kama'}`) — it confirms you targeted the intended population.

### Finding a record by phone: RPC search fails on formatting, SQL normalises
`search([('phone','ilike','016258477')])` returned `[]` for a partner whose `phone` was exactly
`016258477`, and `'|'`-ing in `mobile` didn't help either. Stored phone data carries spaces, dashes
and country prefixes inconsistently. Strip non-digits in SQL instead of guessing formats:
```sql
SELECT id, name, phone, mobile FROM res_partner
WHERE regexp_replace(coalesce(phone,'')||' '||coalesce(mobile,''), '[^0-9]', '', 'g')
      LIKE '%16258477%' LIMIT 10;
```
Match on the **last 8–9 digits**, not the full string with its leading zero — that survives both
`0975…` and `+84975…` storage. Note `res_partner.name` is plain `varchar` in Odoo 18 (not jsonb):
`name->>'en_US'` raises `operator does not exist: character varying ->> unknown`, while
`product_template.name` *is* jsonb. Check per table rather than assuming either way.

### Phone lives in several places — enumerate, then ask about the partner
`sale.order` in these tenants carries `phone`, `delivery_phone`, `phone_display` (computed) and
`phone2`, while `res.partner` has its own `phone`/`mobile`. Discover instead of guessing:
```python
f = m.execute_kw(DB,uid,PW,'sale.order','fields_get',[[],['string','type']])
{k:v['string'] for k,v in f.items() if 'phone' in k or 'mobile' in k}
```
Write the ones the user meant (`phone` + `delivery_phone`; `phone_display` follows), leave `phone2`
alone. The partner copy does **not** update with the order and may differ legitimately (here the
partner held an 11-digit `09759148899` against the order's 10-digit number — likely a typo, but not
yours to assume). Fix the order as asked, then flag the divergence and offer the partner sync as a
separate write.

### Reopening a lost `crm.lead` — "mở lại" is ambiguous, and `active` is the wrong axis
"Mở lại cơ hội này" plus a URL (`/odoo/action-<id>/<res_id>`) is a recurring shape. Resolve the model
from the action first (`ir.actions.act_window.read([<id>],{'fields':['name','res_model','context']})`),
then read the lead with `'context':{'active_test':False}` so an archived one still comes back.

**Odoo has two independent "closed" mechanisms, and the user may mean either:**

| Mechanism | Field | Symptom in UI |
|---|---|---|
| Marked lost | `lost_reason_id` set, `probability` → 0 | still listed, shown as lost |
| Archived | `active = False` | vanishes from every default list |

A record can be lost-but-not-archived — which is exactly what "mở lại" usually refers to. Read
`active`, `stage_id`, `probability`, `lost_reason_id`, `date_closed` **together** and say which one is
actually set before proposing anything; the observed case had `active=True`, `stage_id=Success`,
`probability=100`, yet `lost_reason_id='Liên hệ bị đóng'` — a genuinely contradictory state that a
one-field read would have misdiagnosed.

**Read `mail.tracking.value` before writing — it names the exact edit to reverse.** Join through
`mail.message` (`model='crm.lead'`, `res_id=<id>`, `order='id desc'`) and read the linked tracking
rows; the log shows who set what, when:
```
01:32:47 | FBC - Lê Hoàng Ngân | Lost Reason: '' -> 'Liên hệ bị đóng'
01:32:36 | FBC - Lê Hoàng Ngân | Sales team: 'Fabico Care' -> 'Sale FABICO'
```
That converts "mở lại" from a guess into "undo the 01:32:47 edit, leave 01:32:36 alone". Clearing
`lost_reason_id` requires `False`, not `0` or `''`.

**Clarify the two readings before writing** — they are not equivalent and the wrong one loses data:
(A) undo the lost-marking, keep the won stage; (B) also move the stage back to an in-progress one so
staff work it again. Offer both with the concrete stage names from `crm.stage` (read `is_won`,
`sequence`, `fold`). The user answered in one word.

**`date_closed` re-populating after the write is correct behaviour, not a failed write.** Odoo stamps
it whenever the stage has `is_won = True`, so passing `date_closed: False` on a `Success`-stage lead
yields a *fresh* timestamp. Say so explicitly instead of retrying — a second attempt looks like the
first one failed.

Verify by re-searching **without** `active_test` (proving it is back in the normal list) and by
re-reading the tracking log for the reversal entry:
```python
vis = m.execute_kw(DB,uid,PW,'crm.lead','search_read',[[('id','=',ID)]],
                   {'fields':['stage_id','probability','lost_reason_id','active']})   # non-empty = visible
```
Linked `sale.order` records are **not** touched by reopening a lead. List them (`opportunity_id = ID`)
and name any left in `draft` — offer that as a separate write rather than folding it in.

### When the ORM blocks the write
Odoo enforces business rules on writes. Common block on confirmed orders:
> `Không thể giảm số lượng đã đặt ... xuống dưới số lượng đã giao` / "Cannot decrease ordered qty below delivered qty."
i.e. `product_uom_qty` can't go below `qty_delivered`. On a confirmed+delivered `sale.order` (`state='sale'`, `qty_delivered>0`) you cannot lower qty via ORM. Alternatives that DON'T hit the block: halve `price_unit` instead of qty, or add an order-level discount. If the user insists on lowering the *quantity* on a delivered line, only direct Postgres will do it — see Path 2.

## Path 2 — Direct PostgreSQL (last resort, BYPASSES the ORM)

Only when: ORM blocks the required change AND the user explicitly provides DB creds AND consents to a raw edit. `psql` is usually present even when `psycopg2` isn't.

For confirmed sale-order lines linked to stock moves, do not auto-null foreign keys or delete the line. Read `references/confirmed-sale-order-line-deletion.md` first: it covers dependency checks, destructive-operation boundaries, rollback-safe SQL, and fresh-RPC verification.

```python
import subprocess, os
env = dict(os.environ); env["PGPASSWORD"] = PW
def psql(sql, db="fata-prod"):
    cmd = ["psql","-h",HOST,"-p","5432","-U",USER,"-d",db,"-t","-A","-F","|","-c",sql]
    return subprocess.run(cmd, capture_output=True, text=True, env=env, timeout=25)
# list DBs: SELECT datname FROM pg_database WHERE datistemplate=false;
```

### The core danger: stored computed fields do NOT recompute
`sale_order.amount_untaxed/amount_tax/amount_total` and `sale_order_line.price_subtotal/price_total` are **stored** computed columns. A raw `UPDATE` of `product_uom_qty` alone leaves every money field stale → the record displays wrong totals. To keep the record consistent you must UPDATE **every** related field yourself, in one transaction:

- `sale_order_line`: `product_uom_qty`, `price_subtotal`, `price_total` (only rows where `price_subtotal>0`; leave qty=0/free-gift lines' money at 0).
- `sale_order`: `amount_untaxed`, `amount_tax`, `amount_total`.
- **Custom discount fields don't recompute either.** This tenant had `additional_fixed_amount_discount` and `amount_un_additional_fixed_amount_discount` where `amount_untaxed = amount_un_… − additional_…`. If you halve totals but skip these, the invariant breaks. Discover ALL money columns first: `SELECT column_name,data_type FROM information_schema.columns WHERE table_name='sale_order' AND (column_name ILIKE '%amount%' OR column_name ILIKE '%discount%');`
- Downstream/denormalized fields also stay stale: `amount_cod` (COD collect amount — critical, shipper collects this), `amount_residual` (open receivable). Halving the order total without these means the shipper collects the old amount and AR is wrong. Ask the user before touching these but flag them.

### Why line-subtotal ≠ order-total
If a line's `price_subtotal` (e.g. 564) is larger than `amount_total` (e.g. 540), an order-level discount is in play (here a fixed 24). The relationship is NOT a simple linear scale of one line — that's exactly why you enumerate and adjust every money field explicitly rather than assuming "halve the line = halve the total".

### Transactional verify-or-rollback pattern (always use)
Wrap edits in `BEGIN … COMMIT` with a `DO $$ … RAISE EXCEPTION … $$` guard that checks the target invariant; a raised exception aborts the whole transaction so a wrong computation can't commit:

```sql
BEGIN;
UPDATE sale_order_line sol SET product_uom_qty=sol.product_uom_qty/2.0,
       price_subtotal=sol.price_subtotal/2.0, price_total=sol.price_total/2.0
  FROM sale_order so WHERE so.id=sol.order_id AND so.name IN ('S22297','S22270') AND sol.price_subtotal>0;
UPDATE sale_order SET amount_untaxed=amount_untaxed/2.0, amount_tax=amount_tax/2.0, amount_total=amount_total/2.0
  WHERE name IN ('S22297','S22270');
DO $$ DECLARE bad int; BEGIN
  SELECT count(*) INTO bad FROM sale_order WHERE name IN ('S22297','S22270') AND round(amount_total,2)<>270.00;
  IF bad>0 THEN RAISE EXCEPTION 'amount_total != expected -> rollback'; END IF;
END $$;
COMMIT;
```
Run `psql` with `-v ON_ERROR_STOP=1` so a mid-transaction error actually aborts.

### Pitfalls
- **`round(double precision, integer)` does not exist in Postgres.** Some Odoo columns are `double precision` (e.g. `amount_cod`), others `numeric`. `round(x,2)` only works on `numeric` — cast first: `round(amount_cod::numeric, 2)`. A failed guard rolls back the whole transaction; re-run with the cast.
- **Enumerate money columns before editing** (see the `information_schema` query above). Tenants add custom discount/COD fields you won't guess. Missing one leaves the record internally inconsistent.
- **`qty_delivered` is left untouched** by a raw qty edit — after halving qty on a delivered line you get `qty < delivered` ("over-delivered"). DB won't fix this; if anyone re-saves the order in the Odoo UI it may recompute/warn. State this to the user.
- **Raw edits bypass invoices and stock.** `account_move` (invoices) and `stock` pickings tied to the order are NOT updated. If the order is already invoiced, the invoice keeps the old amount. Offer to check `account_move` for the order.
- **Backup mindset:** you can't `cp` a live row, but you CAN snapshot values first (`SELECT` the before-state and print it) so a manual revert is possible. Do this before the first UPDATE.
- Credentials handled this way are secrets — never echo them back; redact in any summary.

## Decision rule
1. RPC `write` — let the ORM recompute. Default.
2. RPC blocked by a business rule → try an equivalent that isn't blocked (halve `price_unit`, add discount) via RPC.
3. Only if the user needs the literal blocked change (e.g. lower a delivered qty) and consents → direct Postgres with full-field consistency + transactional verify.

## Website editor broken: "Template X already exists" → stale duplicate asset-bundle attachments
Symptom: clicking Edit on a website page shows a half-loaded editor (no Site/Reporting/Configuration
toolbar, blank main area) and the browser console shows something like:
```
The following modules failed to load because of an error: ["website.assets_all_wysiwyg_inside.bundle.xml"]
Error: Template website.gallery.slideshow already exists
```
This is **not** a bug in the page being edited — don't touch `ir.ui.view`/`arch_db` for the page at
all. It's Odoo's compiled JS/CSS asset bundle cache (`ir.attachment`, rows named e.g.
`web.assets_frontend_minimal.min.js`, `website.assets_all_wysiwyg_inside.min.js`) holding **two
attachment rows for the same bundle name** (different `/web/assets/<hash>/...` URL, same or
near-identical content). The browser loads the bundle JS twice → an OWL template inside it
(`registerTemplate("website.gallery.slideshow", ...)`) gets registered twice → the whole bundle
module throws and the editor never finishes booting. `ir.asset` (the source snippet list) is USUALLY
clean (each source path appears once) — the duplication is only in the compiled attachment cache, so
checking `ir.asset` alone will mislead you into thinking there's no duplicate at all.

**Diagnose for real, don't guess from the model.** RPC alone won't show you the JS-level error — open
the actual edit URL in a browser (`https://<site>/<page-url>?enable_editor=1`) and read
`browser_console`. The literal duplicate-template message is the fastest confirmation; guessing from
`ir.asset`/`ir.ui.view` data burns turns without proof.

**Don't over-investigate before deleting — the attachment count is the whole diagnosis.** Chasing
this through `ir.asset` (all 107 rows clean, no duplicate paths), `ir.ui.view` (`arch_db ilike
'gallery.slideshow'` → `[]`, because the template lives in a static `.xml` asset file, not in the
DB), `ir.model.data`, and downloading the 1.3 MB bundle to count `registerTemplate(...)` occurrences
(exactly **1** — the duplication is between two *loads* of the file, never inside it) all returned
nothing actionable. Two calls settle it: count `ir.attachment` rows per bundle name, and read the
browser console. Everything else is archaeology. Note the bundle name in the console error
(`website.assets_all_wysiwyg_inside.bundle.xml`) has **no matching `ir.ui.view` record** — searching
for one returns `[]` and proves nothing is wrong.

Fix — find and delete the duplicate/stale compiled bundle attachments, forcing Odoo to recompile clean
on next load:
```python
names = ['web.assets_frontend.min.css','web.assets_frontend_lazy.min.js','web.assets_frontend_minimal.min.js',
         'website.assets_all_wysiwyg_inside.min.css','website.assets_all_wysiwyg_inside.min.js']
d = m.execute_kw(DB,uid,PW,'ir.attachment','search_read',[[('name','in',names)]],
    {'fields':['id','name','url','create_date','checksum']})
# look for >1 row per name (esp. one URL missing the '/1/' company-scope segment, or differing checksum
# with a create_date far apart) -> that's the stale pair
ids = m.execute_kw(DB,uid,PW,'ir.attachment','search',[[('name','in',names)]])
m.execute_kw(DB,uid,PW,'ir.attachment','unlink',[ids])   # safe: Odoo regenerates these on next request
```
No data loss — these are pure build artifacts, regenerated automatically. Verify by reloading the
editor URL in the browser and re-checking `browser_console` for the "already exists" error (empty
error list + full toolbar rendering = fixed).

**Verification gotchas that make a working fix look failed:**
- The editor URL only renders the builder **when logged in**. A browser session can drop between
  steps (new tab / cookie not carried), in which case `/<page>?enable_editor=1` silently serves the
  public page or the login form — that is a session problem, not a failed fix. Log in again
  (`/web/login`), reload the editor URL, and only then judge. The positive tell is the snapshot
  going from a bare `banner/navigation` to the full `Site` / `Reporting` / `Configuration` menu plus
  the two page `Iframe`s.
- Read the console **without clearing it first**. Clearing and then reading the same page returns an
  empty buffer, which reads as "fixed" whether or not it is; navigate fresh, then read.
- The attachment rows are per-bundle, and the two rows can share an identical `checksum` while
  differing only in the URL's company-scope segment (`/web/assets/<hash>/…` vs
  `/web/assets/1/<hash>/…`). Identical checksums therefore do **not** mean "no duplicate" — count
  rows per `name`, don't compare content. If it recurs, suspect two concurrent processes rebuilding
assets at once (e.g. a cron or multiple workers racing the same bundle compile) — check `ir.cron` for
anything scheduled around asset regeneration before assuming it's one-off.

## Deploying a CODE fix (not a data fix) to a dockerized Odoo tenant

**Running the Pico (`epico/ecom-erp-odoo18`) test suite locally.** Use the user's existing local DB
`pico` (PG local, owner `doan`, `pico_api` already installed). Don't spin up a throwaway DB or a
Docker Odoo first; the user asked why not. The `~/PyCharmMiscProject/odoo/odoo18/.venv` points at
`/usr/bin/python3`, and Fedora moved that to 3.14, so Odoo 18 dies with
`'OrderedSet' object has no attribute 'copy'`. Run with a uv venv on Python 3.12 instead
(`uv venv -p 3.12 /tmp/odoo18-py312` + `uv pip install -r requirements.txt psycopg2-binary`):
`odoo-bin --addons-path=odoo/addons,addons,$E/enterpriseaddons,$E/customaddons -d pico -u <mods>
--test-tags=/json2_api_security,/pico_api,/pico_base --stop-after-init --http-port=18999`.
Before blaming your change for a failing test, `git stash` and rerun that class on the base code.
When the actual fix is a Python override (e.g. hardening a `_compute_is_show_action_confirm` to also check `state`, not just a custom `summary_state`), don't hand-edit files over SSH on the production box. Workflow that matches how this user's Odoo repos are run:
1. Edit the module source in the local git clone (e.g. `~/PyCharmMiscProject/odoo/fata/<module>/models/...`).
2. `git add` + `git commit` + `git push origin <branch>` from local.
3. SSH to the server, `cd` into the deployed repo path (e.g. `/opt/fata-fabico/fata_crm` or wherever `docker inspect <container> --format '{{json .Mounts}}'` shows the addons bind-mount), `git pull origin <branch>`.
4. `docker restart <odoo-container-name>` to reload the module code (Odoo doesn't hot-reload Python).
5. Verify the fix live (re-check the specific record/button behavior that motivated the change).
If asked "sửa code local hay trên server?" — default answer is: fix locally, push to git, pull+restart on server. Only patch directly on the server if the user explicitly says to (and then git is now out of sync — flag that).

**Which branch does the server run? Check before you edit.** The local clone may sit on a sibling branch
(fata_crm: local `fabico`, prod upcare.asia runs `fata`), and the same function can differ between them
(`action_archive` allowed `crm_manager` on `fabico` but only `env.su` on `fata`). Read the deployed file on the
host (`/opt/fata/fata_crm/...`, `git log -1`, `git status`), diff it with `git show origin/<branch>:<file>`, and
branch from the server's branch in a `git worktree` so the user's dirty tree is untouched. When the user says
"chỉ tạo MR, chưa đụng server": push the branch, hand over the compare URL if `glab` is unauthenticated, state
the restart needed and the blast radius (who gains the permission), and do not touch the host. Test-run recipe
for this repo: `references/small-ops-calibration-2026-11.md`.

**"Đã merge, deploy lên <branch>" / "chạy <alias> trên <host>" (fata .240, vtt .199).** Same shape every time:
1. Read what will land first: `git fetch`, `git log HEAD..<remote>`, `git diff --stat`; open any `migrations/`
   script and the manifest version bump. Read the alias/`make` target (`bash -ic "type <alias>"`; vtt-update =
   `git pull` + `make prod-restart` → `docker compose restart`, and the entrypoint runs `-u <modules>` on boot).
2. If `git pull` fails with HTTP Basic auth (token in the remote URL expired) but the host's SSH key reaches GitLab
   (`ssh -T git@gitlab.com`), fetch by SSH URL **without changing the remote**:
   `git fetch git@gitlab.com:<ns>/<repo>.git <branch>` then `git merge --ff-only FETCH_HEAD`. Tell the user the
   alias stays broken and offer: switch the remote to SSH, or a new token. On "ok": save the old URL (token
   masked) to `/root/backup_*/git_remote_before_*.txt`, `git remote set-url origin git@gitlab.com:<ns>/<repo>.git`,
   confirm no `https://…@` left in `.git/config`, run `git pull` once ("Already up to date" = fixed). Done on vtt
   .199 (2026-11-16) — `vtt-update` now works as-is; a code-only update (no `migrations/`) needs no data backup.
3. Back up what the migration moves (`\copy` the old column to `/root/backup_*/…csv`) and the edited file.
4. `merge --ff-only` (never a merge commit on prod), restart, poll the public URL until 200, grep the container log
   for CRITICAL/Traceback, check `ir_module_module.latest_version`, and diff old vs migrated data (`comm` on sorted
   CSVs → "thiếu: 0").
5. Verify the behaviour as the affected user inside a rolled-back savepoint (Mark Lost as user 53 OK, a plain staff
   user still blocked) and say no real record was touched.
