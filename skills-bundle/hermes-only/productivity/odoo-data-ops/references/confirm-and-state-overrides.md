# Diagnosing custom `action_confirm` / state overrides (Fata & similar tenants)

## Symptom: `UserError: "Some orders are not in a state requiring confirmation."`
VN msgstr: `"Một số đơn sau hiện không ở trạng thái cần xác nhận."`

This string is **core Odoo**, `addons/sale/models/sale_order.py` → `_confirmation_error_message()`:
```python
def _confirmation_error_message(self):
    self.ensure_one()
    if self.state not in {'draft', 'sent'}:
        return _("Some orders are not in a state requiring confirmation.")
```
Raised from core `action_confirm()` (`if error_msg: raise UserError(error_msg)`).

## Two-layer confirm gate in custom tenants (Fata pattern)
Custom modules override `action_confirm` on `sale.order` and add a FIRST gate before `super()`:
```python
# salesf99/models/sale_order.py
def _constrains_action_confirm(self):
    if not self.is_show_action_confirm:
        raise UserError("Xác nhận đơn hàng thất bại. {}".format(self.is_not_show_action_confirm_reason))

def action_confirm(self):
    self.ensure_one()
    self._constrains_action_confirm()      # LAYER 1 (custom)
    res = super().action_confirm()          # LAYER 2 (core) -> raises the string above
    ...
```
`is_show_action_confirm` is computed from the tenant's custom `summary_state` field:
```python
if record.summary_state not in ["rfq", "to_reship"]:
    record.is_show_action_confirm = False
    record.is_not_show_action_confirm_reason = "Chỉ có thể xác nhận đơn hàng ở trạng thái 'Báo giá' hoặc 'Chờ giao lại'"
```

| Layer | Field checked | Allowed values | Message on fail |
|-------|---------------|----------------|-----------------|
| 1 (custom) | `summary_state` | `rfq` / `to_reship` | "Xác nhận đơn hàng thất bại. Chỉ có thể xác nhận..." |
| 2 (core Odoo) | `state` | `draft` / `sent` | **"Some orders are not in a state requiring confirmation."** |

## Root cause when the CORE message appears
The order **passed layer 1** (`summary_state` = `rfq`/`to_reship`) **but failed layer 2** (`state` ∈ `sale`/`cancel`/`done`). The two fields are **desynced**: the Fata summary field says "quotation/reship" while core `state` is already `sale` or `cancel`.

`summary_state` map (Fata `salesf99`): `rfq`=Báo giá, `confirmed`=Xác nhận, `chogiao`=Chờ giao, `shipping`=Đang giao, `completed`=Hoàn thành, `returning`=Đang hoàn, `returned`=Đã hoàn, `to_reship`=Yêu cầu giao lại, `chogiaolai`=Chờ giao lại, `reshipping`=Đang giao lại, `cancel`=Hủy. Core `state` only has draft/sent/sale/cancel/done — so the two are NOT 1:1.

Typical desync sources: raw SQL that set `summary_state` without `state`; a custom `action_cancel` that reset `summary_state`→`rfq` while core `state` stayed `cancel`; a shipping/warehouse flow flipping `summary_state` without calling core confirm.

## "Cập nhật trạng thái đơn về Hoàn thành": use the tenant flow, not a raw write
`summary_state` is a plain stored field, so writing it directly would work. The user corrected
that approach: *"có logic giao lại đơn thì sẽ hoàn thành được"*. Look for the tenant's own
transition first. On fabico, an order in `returned` (Đã hoàn) reaches `completed` through the
salesf99 reship flow. Verified on S24414, run in one temp `ir.actions.server` with sudo:
1. `so.action_reship()`. It requires `summary_state='returned'`, cancels open OUT pickings, and sets
   `to_reship`, `state='draft'`, `is_reship=True`.
2. `so.action_confirm()`. The vandonnhandon gate needs `van_don_nhan_don_id` set. Without sudo it
   also needs the stocker group. This creates a new PICK and sets the order to `confirmed`.
3. Validate the assigned PICK:
   `pick.with_context(is_boquarangbuocnguoixuatkho=True).fill_qty_done_and_validate()`.
   `stock_picking._action_done` then sets `reshipping`.
4. Validate the new OUT the same way, running `action_assign()` first if it is not assigned.
   `_action_done` then sets `completed` and `latest_done_out_datetime`.

Guard each step with `raise UserError` when the picking count is not 1. Re-read the order and its
pickings over RPC afterwards. Setting `summary_state='completed'` also fires side effects:
- erpx_crm marks the lead won and syncs the partner name and address.
- apif99 moves the SOO state.

**Pitfall: a partial earlier return caps what gets reshipped.** S24414's return PICK brought back
only 1 of 20 X9000 and 1 of 4 PROBIOMAX, so the reship moved only those units. The order ended up
`completed` with `qty_delivered` below the ordered quantity, and the rest stayed in `<WH>/Đầu ra`.
- Before running the flow, check the return quantities.
- Afterwards, report delivered vs ordered.
- Offer two follow-ups: deliver the remainder from Đầu ra, or return it to Tồn kho.

## Detection query (RPC, read-only)
Find every desynced order that would throw this error:
```python
models.execute_kw(db, uid, pw, 'sale.order', 'search_read',
  [[['summary_state','in',['rfq','to_reship']], ['state','not in',['draft','sent']]]],
  {'fields':['name','state','summary_state']})
```
Count = number of broken orders. Fix = align the two fields (usually set `summary_state` to match `state`, or fix whichever flow left them out of sync).

## Forensics: determining HOW a record reached the desynced state
Detection tells you *which* orders are broken; the user's next question is always *why this one exists*. Work the evidence in this order — do NOT guess at a cause from the code alone.

**1. Read the marker fields the custom flow writes.** A custom `action_cancel` (Fata `salesf99`) writes a signature set:
```python
res = super().action_cancel()
self.write({"summary_state": "cancel", "confirmed_datetime": False,
            "confirm_uid": False, "cancel_datetime": fields.Datetime.now()})
```
So on a `state=cancel` order, if `cancel_datetime` is `False` **the custom `action_cancel` never ran** — core `state` was flipped by some other path. Same logic for confirm: `was_confirmed=False` + `confirm_uid=False` proves the order was never confirmed through the custom path. These absent-marker checks are the strongest single signal available over RPC.

**2. Read `mail.message` + `mail.tracking.value`.** Tracking rows show which fields changed, when, and by whom. If there is NO tracking row for `state` but rows exist for other fields, `state` was changed outside a tracked `write` (raw SQL, `_action_cancel()` internal call, or a field not flagged `tracking=True`).
```python
mids = models.execute_kw(db,uid,pw,'mail.message','search',
    [[['model','=','sale.order'],['res_id','=',ORDER_ID]]],{'order':'id asc'})
tids = models.execute_kw(db,uid,pw,'mail.tracking.value','search',[[['mail_message_id','in',mids]]])
rows = models.execute_kw(db,uid,pw,'mail.tracking.value','read',[tids],{})   # no 'fields' -> all
```

**3. Scope the blast radius before theorising.** Compare the desync count against the total:
```python
models.execute_kw(db,uid,pw,'sale.order','search',[[['state','=','cancel'],['summary_state','=','rfq']]])   # -> 1
models.execute_kw(db,uid,pw,'sale.order','search_count',[[['state','=','cancel']]])                          # -> 54
```
1-of-54 means a rare race/edge path, not a systemically broken override — that redirects the investigation away from "the override is wrong" toward "something bypassed the override".

**4. Enumerate EVERY module that overrides the method.** Multiple custom addons inherit the same model; the MRO chains them. Check each one actually calls `super()`:
```bash
grep -rn --include=*.py "def action_cancel\b\|def _action_cancel" . | grep -v '\.venv'
```
Then confirm which are installed on **this** tenant — a module present in the repo may not be installed:
```python
models.execute_kw(db,uid,pw,'ir.module.module','search_read',
  [[['state','=','installed'],['name','in',['salesf99','erpx_crm','apif99','vandonnhandon','fata_extension']]]],
  {'fields':['name','state','latest_version']})
```
A wrapper that only calls `super()` and touches an unrelated flag (e.g. `apif99.action_cancel` → `super()` + `is_to_confirm=False`) is NOT the culprit; keep looking for a path that never enters `action_cancel` at all.

**5. Check scheduled/automated writers.** `ir.cron`, `base.automation`, and `ir.actions.server` with `model_id.model='sale.order'` can flip state server-side with no UI trace:
```python
models.execute_kw(db,uid,pw,'ir.cron','search_read',[[]],
  {'fields':['name','model_id','state','active','nextcall','code']})
models.execute_kw(db,uid,pw,'ir.actions.server','search_read',
  [[['model_id.model','=','sale.order']]],{'fields':['name','state','code','usage']})
```

**6. Server log / host access.** Steps 1–5 narrow it; the traceback path in any RPC `Fault` reveals the addons mount point (e.g. `/mnt/fata_crm/apif99/models/sale_order.py`), which tells you where the code and logs live on the host. Ask for SSH rather than continuing to speculate — say plainly that RPC evidence is exhausted. Then work step 7.

**7. Host-side forensics on a dockerized Odoo.** Once you have SSH:

```bash
docker ps --format "{{.Names}}\t{{.Image}}\t{{.Status}}"        # find the tenant container
docker inspect <ctr> --format "{{json .Mounts}}"                 # config / logs / addons bind paths
docker inspect <ctr> --format "{{json .Config.Env}}"             # env may be masked in inspect output
docker exec <ctr> printenv PASSWORD                              # ...but printenv returns the real value
```
- **`odoo.conf` usually has the DB lines commented out** (`;db_host`, `;db_user`, `;db_password`) because an `entrypoint.sh` injects them from env at boot (`check_config "db_password" "$PASSWORD"`). Read the env, not just the conf. `dbfilter = <tenant>` in the conf confirms the DB name.
- Run `psql` **from inside the container** so you inherit network reachability:
  `docker exec -e PGPASSWORD=<pw> <ctr> psql -h <host> -U <user> -d <db> -A -F"|" -c "SELECT ..."`
  Filter the noisy `perl: warning: Setting locale failed` preamble out of the output.
- **`docker logs` is the wrong source** — it is capped/rotated and may only hold a couple of days. The bind-mounted host file (`/opt/<tenant>/logs/server.log`, often hundreds of MB) holds the real history. Grep that.
- **`log_db_level = error` / a non-INFO log level means per-record lines were never written.** Grepping the log for an order id or `action_cancel` around the event returns nothing — that is an absence of logging, NOT evidence the code didn't run. Check the configured level before concluding anything from an empty grep.
- What *does* survive at WARNING level is the `UserError` itself:
  `2026-07-27 08:15:24 WARNING <db> odoo.http: Một số đơn sau hiện không ở trạng thái cần xác nhận.`
  That timestamps when a **user hit the error** — which is not when the state changed. Don't conflate the two.

### Pitfall: `write_uid` / `write_date` are the LAST writer, not the culprit
A desynced record often shows `write_uid=1` (OdooBot) with a `write_date` days after `create_date`. That is usually a later cron, a recompute, or your own diagnostic `write` — not the actor that flipped `state`. Anchor the investigation on `create_date` and the marker fields from step 1 instead.

### Concluding when no positive trace exists
It is a legitimate, defensible answer to say the state was set by a path that leaves no trace, **provided you show the absences**. The proof shape that holds up:

| Evidence | Finding |
|---|---|
| custom marker fields (`cancel_datetime`, `was_confirmed`, `cancel_reason_id`) | all empty → custom `action_cancel` never ran |
| `mail.tracking.value` | rows exist for other fields, none for `state` → `state` isn't `tracking=True`, so a plain `write` leaves no vestige |
| `mail.message` | only "created" + unrelated stage notes → no cancel notification |
| repo grep for `write({'state': 'cancel'})` on the model | 0 hits → not the installed custom code |
| desync count vs total (1 of 54) | isolated incident, not a systemic override bug |

Conclusion that follows: `state` was flipped by raw `write()` over external RPC or by direct SQL — both bypass every ORM override and neither is tracked. Present it as an evidence table, then offer (a) the data fix and (b) the code hardening, and let the user choose.

### Case study: S21419 on fabico

After a user asked "tại sao lại sinh được đơn hàng này ở trạng thái cancel?", the evidence table (following the procedure above) built up as follows:

| Evidence | Finding |
|---|---|
| `cancel_datetime` | `NULL` |
| `cancel_reason_id` | `NULL` |
| `was_confirmed` | `NULL` |
| `mail.tracking.value` rows | 2 rows, both for "Giai đoạn (Sales Order)" only — no `state` tracking |
| `mail.message` | 3 rows: "created" + 2 stage changes — no cancel notification |
| repo grep for `"state":"cancel"` on `sale.order` | 0 hits in custom code |
| `summary_state` | `rfq` (not "cancel") |
| Desync count | 1 of 54 cancelled orders |

→ `state=cancel` set by a path that bypassed `action_cancel` entirely. Likely: raw SQL `UPDATE` or external RPC `write()` that set `state` without calling any custom override. The user accepted the fix: data patch (`state → 'draft'`) + code hardening (add `state` to `_compute_is_show_action_confirm`).

## Code fix — harden the compute to prevent future desyncs

In **all modules** that override `_compute_is_show_action_confirm`:

```python
@api.depends_context("uid")
@api.depends("summary_state", "state")      # ← added "state"
def _compute_is_show_action_confirm(self):
    for record in self:
        # ... existing checks ...
        if record.summary_state not in ["rfq", "to_reship"]:
            record.is_show_action_confirm = False
            record.is_not_show_action_confirm_reason = "..."
        elif record.state not in ["draft", "sent"]:       # ← NEW block
            record.is_show_action_confirm = False
            record.is_not_show_action_confirm_reason = "Dữ liệu đơn hàng không nhất quán: trạng thái hệ thống là '{}' nhưng trạng thái đơn là '{}'. Liên hệ quản trị viên.".format(record.state, record.summary_state_display)
```

Modules that need this fix: `salesf99`, `erpx_crm`, `vandonnhandon` (each has its own `_compute_is_show_action_confirm`).

## Method for locating any such override quickly
1. Grep the custom addons tree for `def action_confirm` on models with `_inherit = 'sale.order'`.
2. Grep for the exact core English msgid to find the raise site + whether custom code re-raises it.
3. Grep for the custom gate field (`is_show_action_confirm`, `_confirmation_error_message`) to see the tenant's extra conditions.
4. `grep -rn --include=*.py` — restrict extensions and exclude `.venv`; a bare recursive grep over an Odoo checkout scans thousands of binary `.pyc`/`.pack`/`.so` files and **times out (~918 MB output, exit 124)**. Always pass `--include=*.py --include=*.xml --include=*.po` and pipe through `grep -v '\.venv'`.
5. Searching for the **Vietnamese** message text in the custom addons tree returns 0 hits when the string is core Odoo — the VN text lives only in `addons/<module>/i18n/vi.po` as a `msgstr`. Search the **English `msgid`** in the core checkout instead. Confirm both sides:
   ```bash
   grep -rn "state requiring confirmation" addons/sale/models/sale_order.py   # raise site
   grep -rn "trạng thái cần xác nhận" addons/sale/i18n/vi.po                  # translation
   ```
   Stale variants of the msgid can linger in some locale files (e.g. `en_AU.po` keeping an older `"The following orders are not in a state requiring confirmation: %s"`) — ignore those, they are not the active string.
