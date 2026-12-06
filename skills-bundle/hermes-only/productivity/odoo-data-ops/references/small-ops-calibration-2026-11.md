# Small ops seen 04–07/11 (calibration notes, one-liners worth reusing)

## vtt (crm.viecthientruong.vn): user pastes `recs = env[...].search(...); recs._compute_x(); env.cr.commit()`
- Run the snippet verbatim via `odoo shell` inside `vtt-odoo-18` on .199 (needs
  `--db_host=$HOST --db_user=$USER --db_password=$PASSWORD` from the container env; the conf has no db_host).
- Before: dump the field's current values to `/root/backup_vtt/<field>_before_<ts>.csv` (psql `\copy`);
  after: dump again and diff. Report changed ids as `Trước → Sau` plus a before/after distribution table.
  Selection values the code no longer produces (`ctv`, `external`) migrating to new keys is expected.

## fabico mass revert "do <user> chuyển nhầm lúc HH:MM"
Recipe: `references/revert-mass-edit-from-tracking.md`. Calibration: 1,527 leads moved in 2 minutes; 22 touched
since → user chose "revert only the untouched" (1,505); restored 9,613 archived chatter messages + 88 `note2`
rows with `is_khong_thong_bao=True`. A lead whose only later edit was a lost-reason still counts as touched —
list it separately.

## Pico invoice import files
`references/pico-invoice-import-template.md`. "Template lỗi nhiều dữ liệu KCT" = 14 same-named `KCT` taxes →
use the `Chi tiết hóa đơn/Thuế/ID cơ sở dữ liệu` column (`.id`: 36 = 10% tax-included, 7 = KCT purchase,
company 2). Deliver two xlsx (template-shaped + auto-map) and re-run `execute_import(dryrun=True)` after
every header change; 0 errors / 0 warnings is the bar.

## Dedup "tại sao số này lên đơn nhưng liên hệ mới không bị đóng"
The user wanted, after two rounds of "ngắn gọn hơn / không kỹ thuật": ONE table `Lúc | Chuyện gì | Vì sao`
plus a 1-line conclusion. Never open with the mechanism. Evidence queries: `references/crm-duplicate-dedup-fabico.md`.

## "Check quyền đóng cơ hội cho tài khoản này" (upcare.asia / fata-prod)
- Read the user's groups and `ir.model.access`/menu actions, but **prove it by acting as the user**: in a
  temp server action, `env['crm.lead'].with_user(u)` + `env.cr.savepoint()` → try `action_archive`,
  `action_set_failed`, the Mark Lost wizard (`crm.lead.lost.action_lost_reason_apply`), then
  `sp.rollback()` + `env.invalidate_all()`. Log the dict via `ir.logging`, unlink the action.
- **Deployed code ≠ local repo.** The repo said `action_archive` allows `crm_manager`; the server
  (`/opt/fata/fata_crm/erpx_crm/models/crm_lead.py`, bind-mount of `fata-odoo-prod`) had
  `if not self.env.su: raise`. So Mark Lost fails for everyone, whatever the groups — the first symptom was
  `has_group(...)` True but the call refused. Read the file on the host before concluding.
- The `Đóng cơ hội` button is `invisible="1"`/`base.group_system`; the `dongcohoi` wizard has no menu and
  writes `giaitrinhlydothatbai` onto `crm.lead`, a field that model lacks. Offer: (1) patch `action_archive`
  for managers (widens to all managers), (2) close a given list for this user, (3) system group (not advised).

### Shipping the permission fix as an MR to the tenant repo (fata_crm, "chỉ tạo MR, chưa đụng server")
- Local clone is on `fabico`; the prod server runs branch **`fata`** (`/opt/fata/fata_crm`, git remote
  `gitlab.com:minh.tu/eholding_crm`). `git show origin/fata:<file>` vs `origin/fabico:<file>` shows the
  drift (fabico already had the `crm_manager` clause since 07/2026). Work in `git worktree add /tmp/x -b fix/... origin/fata`
  so the dirty `fabico` tree is untouched; remove the worktree at the end.
- Before counting the blast radius, list active users in the group (`res.users` with `groups_id in [<manager id>]`):
  12 people, incl. the one who did the 03/11 mass transfer. Say this next to the MR.
- Test needs a local DB cloned from `fata` (PG :5433) and the repo's python deps in the py3.12 venv:
  `uv pip install --python /tmp/odoo18-py312/bin/python Unidecode pika httpagentparser PyJWT pycryptodome pandas`
  (find the rest by `ast`-scanning imports of basef99/salesf99/erpx_crm/apif99, not by trial runs).
  Run `-u erpx_crm,zh` once (zh's view validation fails if only erpx_crm is upgraded: `muc_tieu_follow`),
  then re-run tests without `-u`. Upgrade of the cloned DB takes ~7 min: use `background=true` +
  `notify_on_complete`, a fresh `--http-port` each time, and `kill -9` an orphaned run before retrying
  ("Port in use"). Put the test under `erpx_crm/tests/` (needs `__init__.py`), tag `post_install`.
- Prove the test bites: restore the old line → manager test errors; restore the fix → 0 failed.
- `glab` may be unauthenticated for gitlab.com (401) while SSH push works: push, then give the
  `…/-/merge_requests/new?merge_request[source_branch]=…` link and save the MR text to `~/mr_*.md`.

## Metabase "sale X bị lệch cột Tổng Data Nhận" (card 143 BioKama, fata-prod)
- Column = COUNT(DISTINCT lead) with `first_date_open` (VN tz) in range, grouped by the lead's **current**
  `user_id`; no `active` filter (only the order CTE has one). So two kinds of drift: archived leads still
  counted (1 for Din Hou today, 3 in the month) and **transfers** (Din Hou: 37 sent away, 8 of them
  first-opened this month, 8 received from others → the number moves every time someone is reassigned).
  Evidence: `mail.tracking.value` field `user_id` old/new = name, month-to-date.
- "Chỉ hôm nay lệch 1 data lưu trữ, thêm điều kiện đó": add `crm_lead.active = true` in the `lead_data` CTE
  ONLY. Old/new diff for today + month + last month: only Din Hou/Tổng (and 2 others) changed, rate columns
  follow. Re-diff the **saved** card, not just the draft; backup `report_card_<id>_<ts>.json` first.
- Editing the card over SSH: scp a `.sql` file (never inline quotes), `-d metabase_app` explicitly,
  read the native SQL as base64 and `grep -v '^Output format'` before decoding (psql prints that banner into
  the stream and breaks the decode by one char), apply with `jsonb_set(...'{stages,0,native}', to_jsonb($new$…$new$))`
  guarded by `= $old$…$old$` equality check.
- Offer the sibling cards (112 Doanh số sale, 137 Yasu) as a follow-up; do not edit them unasked.

## Deploy after the user merges ("đã merged, em deploy lên fata")
On the host: `git fetch origin <branch>`, show `HEAD..origin/<branch>` (must be only the MR's files), back
up the touched file to `/root/backup/`, `git merge --ff-only`, `py_compile`, `docker restart <container>`,
poll web 200 and grep logs for CRITICAL/Traceback, then re-run the same as-user savepoint probe used for the
diagnosis (Trung Kiên: Mark Lost OK; ordinary user still blocked). Python-only → restart, no `-u`.

## "Chạy <alias> trên <server>" (vtt-update on .199)
- Read the alias: `bash -ic "type vtt-update"` → `git pull` in `/opt/vtt_employ/vtt_employ/vtt_employee` +
  `make prod-restart` (= `docker compose restart`). The entrypoint runs `-u vni_master,…,vtt_extension,…` on
  every start, so a restart also upgrades modules and runs migrations.
- Before pulling: fetch, list incoming commits/files, read `migrations/*/post-*.py`, back up the rows it
  migrates (here m2o `interested_company_id` → m2m rel, 8 rows → CSV in `/root/backup_vtt/`).
- Remote URL had an expired HTTPS token (`HTTP Basic: Access denied`). The host's SSH key works:
  `git fetch git@gitlab.com:minh.tu/eholding_crm.git vtt && git merge --ff-only FETCH_HEAD`. Don't edit the
  remote unasked; report the alias stays broken and offer to switch it to SSH.
- Verify: web 200, `RestartCount` 0, `ir_module_module.latest_version` bumped, before/after CSV diff of the
  migrated rows (`comm -23` = 0 missing). The first poll loop may time out (exit 28) during the -u; re-poll.

## Combo upgrade on a picked order (S25689 fabico: 3 GET 1 → 5 GET 2 Free 1 Bencid, COD 90)
- Candidate products share labels; pick by `product.pack.line` (7 X9000 + 1 BENCID = id 183, `default_code`
  `[FBC] X9000 - 5 GET 2 (Free 1 Bencid)`, 142 recent lines) — the `(bản sao)` ones pack Mini Pack/Probiomax.
- One sudo server action: guard BEFORE state → raw UPDATE parent `product_id`+`name` → `invalidate_all` →
  `expand_pack_line(write=True)` (rewrites child qty 4→7, adds the Bencid line, auto-creates a new PICK for
  3 X9000 + 1 Bencid) → `price_unit` 90 gave total 89 → wrote 91 → guard total == COD == 90.
- Dry-run the same code first with `sp = env.cr.savepoint()` … `sp.rollback()`; `hasattr` raises NameError.
- Leftover to report: OUT still carries the old 4 units; offer to add 3+1 to the OUT or leave to warehouse.

## Stopping a service fleet (DFL Odoo 12) — three hosts
`docker update --restart=no <c>` first (otherwise a host reboot restarts it), then `docker stop`. `.129`
containers had already exited but still carried `restart=always`. A container with no nginx vhost and zero
`HTTP/1` log lines in 72 h (`o_odoo12_dflmining` on .199) is safe to stop without asking again. Do not delete.

## Pico API log "SO không nhận date_order" / "422 thiếu mã phân tích 632"
Both are already in SKILL.md; when the user then says "ngắn gọn thôi, không kỹ thuật", answer with: the
business cause on the exact document, 2–3 plain bullets (normal vs failing case), and a one-line choice.

## Odoo "Thiết lập kế toán báo không có quyền truy cập account.account id=N" (barett stg, Odoo 18)
- Admin, one company, and the message even says "chuyển sang công ty X" — that hint is misleading. Read
  account N with context `show_account_view=True`: it was `1121`, `account_type='view'`. `vdx_account_parent`
  adds the `view` type and its `_search` filters `account_type != 'view'` unless that context flag is set, so
  the multi-company rule check finds nothing → AccessError on any form whose m2o points at a view account.
- Root cause = data: someone added children under a chart account (1121 Bank Suspense, 2421) and turned it
  into View while company/journal fields still referenced it. The module has no guard against that.
- Find every reference (the user asks "liệt kê các màn hình"): in a temp server action loop
  `ir_model_fields` with `relation='account.account'` (m2o stored + company_dependent jsonb via
  `jsonb_path_exists(col, '$.* ? (@ == N)')`, plus m2m rel tables), skip `account.account.parent_id`,
  and report model label + field label + record names. Here: company `account_journal_suspense_account_id`,
  company `deferred_expense_account_id`, journals BNK1/CSH1 `suspense_account_id`.
- Fix = plain RPC `write` with the user's chosen leaf accounts (111 was itself View → offered children via
  `clarify`). Verify like the UI: `res.config.settings` `create({})` + `web_read` with a spec of all
  account m2o fields → no error, names shown. `onchange` needs 4 positional args in Odoo 18
  (`[[], {}, [], spec]`).
- Offer the code fix: block switching an account to View while referenced by company/journal settings.
- Server-action sandbox: `__name__` is forbidden (no `type(e).__name__`); `account_account` has no
  `active` column in 18 (`deprecated` instead); `code_store` is jsonb per company (`code_store->>'1'`).

## "Xoá các bút toán STJ/… trên pico" — rebate (Hoàn trích) inventory-valuation entries
- These `entry` moves in journal *Inventory Valuation* (ref `PROMO-C1-…`) carry SVLs with `quantity=0`,
  `value≠0`, `promotion_id`/`rebate_report_id` set: they were added into the **average cost** of every
  product. Deleting only the move leaves standard_price and SVL value inflated (here 987.311.008đ vs 1561).
- Present 3 options (1 = reverse cost + delete SVL + cancel/delete move, 2 = delete move only, 3 = reversal
  entry), recommend 1, wait for the digit.
- Preflight guards inside the server action: exactly N moves posted, no reconciled lines, SVL count matches,
  every product `cost_method='average'` with `qty_available≠0`, and **no other SVL for those products after
  the moves' create_date** (otherwise reversing cost is no longer exact). No lock date.
- Execution mirrors module `_reverse_stock_input_adjustments`: per SVL
  `standard_price -= svl.value / qty_available` with `disable_auto_svl=True`, `svls.unlink()`,
  `moves.button_draft(); button_cancel(); with_context(force_delete=True).unlink()`.
  Save a JSON backup locally first; dry-run in `env.cr.savepoint()` → rollback, check
  Σ(old SVL total − new) == move total and |std×qty − Σ SVL| ≈ rounding (≤ ~40đ); then run for real.
- Then archive the promotions: `promotion.write({'active': False})` raises "Chỉ có thể lưu trữ chương trình
  Dự thảo/Không hoạt động/Đã hết hạn" → `write({'state':'inactive'})` then `action_archive()`.
  Leave sibling promotions with the same code ("bản tạo 28/10, 03/11") alone unless asked.
- In server actions on this host, `lambda` closures are forbidden (`LOAD_CLOSURE, MAKE_CELL`) — use loops
  instead of `.filtered(lambda …)` referencing outer names.

### Batch delete from an xlsx list of entries (117 moves), repeat of the same ask
- Read the xlsx with openpyxl (`/home/doan/.local/lib/python3.11/site-packages` on PATH). The user's file
  had a `Sheet1` detail dump + a `Xóa` sheet listing `bút toán`/`chương trình`; cross-check the two name
  sets match before trusting either. 117 moves = 605 SVLs here, 28 moves had **no** SVL (they post straight
  to 632/138, so they need no cost reversal — only delete).
- Same preflight + per-SVL `standard_price -= value/qty` reversal as the single case, but note SVL value can
  be **negative** (the move lowered cost); reversing then **raises** standard_price. Say which direction.
- The move's RPC `search` can take tens of seconds on this tenant; wrap `urllib` calls in a small retry
  (server returns empty body → `JSONDecodeError` on a transient blip, not a real error).
- **Host URL renamed mid-week: `accounting-new.coreventure.vn` now 301-redirects to `accounting.coreventure.vn`.**
  The old host answers `/web/login` with 301 and `authenticate` POST follows into a 400 CSRF page → empty
  JSON. When a previously-working RPC base suddenly returns empty/301, re-probe `/web/login`'s
  `redirect_url` and switch base; DB name (`odoo18-accounting9`) is unchanged.
- **Deleting a confirmed promotion fails if ANY move still references it**, even a *draft* one you weren't
  asked about: `unlink` raises "còn N bút toán liên quan: STJ/…. Vui lòng đưa về nháp và xoá hết". Scope the
  promotion delete separately from the move delete, and when a blocker move surfaces, stop and ask — don't
  delete a move the user didn't name. Draft move + no SVL = safe to delete, but still confirm.
- **Two-transaction pattern beats one** for move+promotion: delete moves & reverse cost in server-action #1
  (commit), then archive+unlink promotions in #2. A single savepoint that deletes the move *and* then checks
  `account.move.line.promotion_id` still sees the line (cache), so the "còn đang dùng" guard false-positives.
- Promotion archive→delete also cascades its `rebate.report` rows (1 per promotion). Report that count.

### An approved-and-repeated destructive op does NOT need re-confirmation, but the entity DOES
When the user already chose "xoá + trả giá vốn" yesterday and drops a new list ("xoá như hôm qua"), run the
same path without re-showing the menu — but still READ each entity first and surface anything the list
doesn't account for: entries already re-created by an accountant (same STJ number, same amount, new
promotion id — the previous day's delete was undone by someone), a promotion dragging an unrelated draft
move, a mismatch between the move's promotion and the promotion codes the user pasted. Name these before
acting; they change the scope.

### More forbidden server-action opcodes / fields (accumulating)
`hasattr` (NameError), `__name__`/`__class__` attribute access (`Access to forbidden name`), `lambda`
closures (`LOAD_CLOSURE`), `import` (`IMPORT_NAME`), f-strings (`FORMAT_VALUE`), `assert`
(`LOAD_ASSERTION_ERROR`), attribute assignment `rec.x = v` (`STORE_ATTR` — use `rec.write({'x':v})`).
A server action that raises writes NO `ir.logging` row, so "no log" = "it raised" — bisect by wrapping each
step in its own `try/except` that logs the exception string.
