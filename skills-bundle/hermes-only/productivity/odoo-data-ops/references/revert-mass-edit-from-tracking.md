# Revert a user's mass edit using the tracking log (verified on upcare.cloud / fabico, 03/11/2026)

Typical request: *"check lại các data cơ hội bị chuyển nhầm do <user> lúc 9:39 hôm nay giờ VN, anh muốn back lại. lịch sử message có active nên check cả active=false"*.

## 1. Find the edit window (VN = UTC+7; mail.message.date is UTC)
- Resolve the user: `res.users` matching the name with `active_test=False`. There can be **two** users with the same name (ids 6 and 147 here). Collect every `partner_id`.
- `mail.message` search: `model='crm.lead'`, `author_id in partners`, `date` between ±10 min around the UTC time. Group by minute; the real batch here was 09:38–09:39 VN, 1,527 messages.
- Read `tracking_value_ids` in chunks of 500 to 1,000. Map `mail_message_id → res_id`. Group by `(field_id, old_value_char, new_value_char)` to show the user exactly what changed.
- Resolve field technical names via `ir.model.fields.read(field_ids, ['name','model'])`. The partner-side tracking used `crm_lead_user_id` / `crm_lead_team_id`, **not** `team_id`. Reading `team_id` on `res.partner` raises `Invalid field`.
- Old values come from `old_value_integer` (m2o id). Clearing to empty shows `new_value_char=''`.
- Also check the same author's messages on **other models** in the window (here `res.partner` × 1,527, one per lead).

## 2. Find the hidden side effects (custom code on fata_crm)
A reassignment on crm.lead triggers more than the tracked fields:
- `erpx_crm crm.lead.write`: when `user_id`/`team_id` change and `partner.crm_lead_id == lead`, it propagates to `res.partner.crm_lead_user_id/crm_lead_team_id` unless `propagate_to_res_partner=False`. Because of this, reverting the lead restores the partner automatically.
- `fata_extension crm.lead.write`: when the salesperson is removed or changed, `mail.message._archive_thread_history` sets `active=False` on **every chatter message except the first**, and `note2_ids` are archived too.
  - Find them with `mail.message` search on `active=False`, `write_date` in the window, `res_id in leads`, using `context active_test=False`. Here there were 10,045 messages, all with `write_uid` = the user.
  - `crm.lead.note2` has **no write_date**. Estimate which notes were archived by the batch: take archived notes with `create_date` earlier than the edit and later than the lead's previous archive event (the max `write_date` of older archived messages). That gave 88 notes; tell the user this is an estimate.
- `notify_assigned_user_team()` sends a bus notification per lead. Pass `is_khong_thong_bao=True` in the revert context so staff don't receive about 1,500 popups.
- The user explicitly asked to check `active=false`. Confirm that no leads were archived: there was no `active` tracking and every lead had `active=True`.

## 3. Partition: clean vs touched-since
- A lead is **clean** if its current values still equal the batch's new values (team empty, user empty, stage 'New customer') **and** `write_date <= end of window`.
- Leads with later edits by other people are **conflicts**. Show them as a table (old vs now vs who). Ask with `clarify`, offering 3 options: skip / overwrite all / overwrite except won. The user chose **skip**.
- Re-check `write_date` right before writing. One more lead (74295) had been edited at 10:04 (Lost Reason set), so the skip list grew from 21 to 22. Report the drift.

## 4. Execute (fabico: crm.lead write works for admin, but chatter/notes need sudo)
1. Back up the BEFORE state of leads and partners, plus the plan, to `~/.cache/<tenant>_<topic>_backup_<date>.json`.
2. Run one temporary `ir.actions.server`. Group the leads by `(team, user, stage)`, which gave 31 groups:
   ```python
   Lead = env['crm.lead'].sudo().with_context(is_khong_thong_bao=True)
   for (team, user, stage), ids in groups:
       recs = Lead.browse(ids).exists().filtered(lambda l: not l.team_id and not l.user_id and l.stage_id.name == 'New customer')
       recs.write({'team_id': team, 'user_id': user, 'stage_id': stage})
   env['mail.message'].sudo().with_context(active_test=False).browse(msg_ids).write({'active': True})
   env['crm.lead.note2'].sudo().with_context(active_test=False).browse(note_ids).write({'active': True})
   env.cr.commit()
   log('REVERT leads=%s msgs=%s notes=%s' % (...), level='info')
   ```
   - The re-check filter inside the action guards against edits that land mid-run.
   - Use `log(...)` (available in server-action context) for the result line. Read it from `ir.logging`, then unlink both the log row and the action.
3. Only restore archived messages and notes that belong to **reverted** leads. Leave the skipped leads' archived history alone and tell the user the count (about 430).

## 5. Verify and report
- Leads: compare `[team, user, stage]` to the plan → 1505/1505.
- Partners: compare `crm_lead_team_id/crm_lead_user_id` → 1505/1505.
- Messages and notes: `search_count(id in ..., active=True)`.
- Check for messages newly archived by the revert itself: `active=False` with `write_date` after the revert. Expect 0.
- Report a breakdown by stage and by salesperson, the skipped ids, and the backup path.

## Same pattern, other tenant: run a user-supplied ORM snippet ("rpc cho anh ... env[...]...; env.cr.commit()")
On vtt (`crm.viecthientruong.vn`, container `vtt-odoo-18` on .199) there is SSH access. Steps:
1. Snapshot the target field with `\copy (select id, field ...) to csv` via `sudo -u postgres psql`.
2. Run the snippet verbatim through `docker exec -i <c> sh -c 'odoo shell -c /etc/odoo/odoo.conf -d <db> --db_host="$HOST" --db_port="$PORT" --db_user="$USER" --db_password="$PASSWORD" --no-http'`. The conf has no `db_host`, so pass the container env.
3. Snapshot again, then `join` the before/after CSVs and report changed ids with old → new plus the distribution table.
4. Keep the before CSV in `/root/backup_<tenant>/` on the server.

Private `_compute_*` methods can't be called over XML-RPC. Use odoo shell when SSH is available, otherwise a temporary server action.
