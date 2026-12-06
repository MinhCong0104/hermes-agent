# OWL SelectionField crash from removed keys + safely editing a Metabase native card

(Lead auto-assignment forensics → `lead-autofill-vs-report-counts-fabico.md`.)

## OWL crash `Cannot read properties of undefined (reading '1')` in `SelectionField`
Seen on crm.viecthientruong.vn (vtt-prod, Odoo 18) when opening certain `crm.lead` records. Cause: a stored
selection column holds a key that was later removed from the code's selection list. Here the field was
`missed_pv_tag`, and the keys were `cancelled_no_go`, `went_other_supplier` and `blocked_zalo_sale`. One
"update" commit added them and a later one removed them, with no data migration.

- **Reproduce.** Log in as the reporting user in the browser and open the record. In the error dialog,
  "Xem thông tin kỹ thuật" shows the `SelectionField.template` stack.
- **Find every bad value with SQL.** Loop over the model's stored selection fields in `ir_model_fields`
  (`ttype='selection'`, `store`). Compare each column's DISTINCT values against `ir_model_fields_selection`
  (`field_id`). A NULL allowed-set means a dynamic selection, so skip it. Count across the whole table.
- **Find the commit that dropped the key:** `git log -p -S'<key>' -- <module>`.
- **Offer these fixes:**
  - (a) Re-add the keys in code as deprecated, with no automation (deploy + restart).
  - (b) Remap or clear the data (immediate, but loses the classification).
  - (c) Do both.

## Editing a Metabase native question in the app DB (fata2 .240, metabase v0.63)
- **Where it lives.** App DB `metabase_app` on host Postgres; container `metabase_new`.
  `report_card.dataset_query` is a **text** column containing JSON. The SQL is at `#>> '{stages,0,native}'`
  (pMBQL) or `'{native,query}'` (legacy).
- **Test the change.**
  1. Dump the SQL to `~/scripts/q<id>.sql`.
  2. Bind `[[{{date_from}}--]] CURRENT_DATE` to literal dates and strip the other `[[...]]` blocks.
  3. Run old and new against the source DB via `ir.actions.server` + `ir.logging` (SELECT only).
  4. Diff the results cell by cell, and time both runs.
- **Write it.**
  1. Back up the row to `/root/backup/report_card_<id>_<ts>.json`.
  2. Use one transaction, with a `DO $$` guard that the needle occurs exactly once.
  3. `UPDATE ... SET dataset_query = replace(dataset_query::text, old, new), updated_at = now()`.
  4. Check that the result still casts to jsonb.
- **Verify.** An API check needs an admin `X-Metabase-Session`. Without one, ask the user to reload the card,
  and offer to restore from the backup.
- **Don't claim a perf gain without timing it.** The `mm.model='crm.lead'` fix on card 189 was a correctness
  fix (it removed phantom rows), not a speedup.

### Finding the card and the shell plumbing that failed 5 times (card 143, 07/11)
- Find the card by name, don't ask for the id: `select id,name,archived,database_id,collection_id,updated_at
  from report_card where name ilike '%biokama%'`. Same name appears in several collections/DBs
  (`database_id` 2 vs 8); the live one is non-archived in the recent collection. `visualization_settings`
  (`table.cell_column`) names the column label → map it to the SQL alias.
- Never inline SQL with quotes in `ssh '...'`: write a local `.sql`, `scp`, `chmod 644`, run
  `sudo -u postgres psql -d metabase_app -f`. (`ilike "%x%"` in double quotes → "column does not exist".)
- Always pass `-d metabase_app` (default DB has no `report_card`). Use `-q`/`grep -v '^Output format'` —
  `\pset format unaligned` prints a banner that corrupts base64/JSON pipes.
- Get the native SQL byte-exact: `encode(convert_to(<native>,'UTF8'),'base64')`, decode locally. Re-extracting
  via `jsonb_pretty` + regex/`json.loads` alters whitespace and the `= $old$…$old$` guard then fails (n=0).
- Build the new text with ONE `str.replace` that asserts `count == 1`; print a unified diff; assert neither
  dollar tag occurs in the SQL.
- Write in one psql file, dollar-quoted: `DO $chk$ … WHERE (dataset_query::jsonb)#>>'{stages,0,native}' =
  $old$…$old$ … IF n<>1 RAISE; UPDATE report_card SET dataset_query = jsonb_set(dataset_query::jsonb,
  '{stages,0,native}', to_jsonb($new$…$new$::text))::text, updated_at=now()` (column is text; `\set ON_ERROR_STOP on`).
- After saving, re-extract the SAVED native and re-run old vs saved (not vs your local copy) for "hôm nay" +
  the month; report only the cells that changed (Tổng row and the people affected).
