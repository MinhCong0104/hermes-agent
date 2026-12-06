# Import says "trùng" (duplicate) — reproduce with a dry-run BEFORE you diagnose

Case: dev-cennos (`cennos_dev`). The user imported `hc.process` with a one2many sub-table
(`Goal Speed/...` columns → `cennos.process.goal.speed`) and got:
```
Found multiple matches for value "L2" in field "Goal Speed" (2 matches) at multiple rows
Process Coaster Company (Data Entry) already has a goal line with the same values. at multiple rows
```
The first answer blamed the duplicate level names. That was **wrong**, and the user had to
come back three times. Only the second line is an error. The first is a **warning**, and import
still succeeds with it. Lesson: run the user's actual file through `execute_import(dryrun=True)`
first, then explain.

## What each message means
| Message | Type | Meaning |
|---|---|---|
| `Found multiple matches for value "X" in field "Y"` | **warning** | The many2one name matches more than one record. `name_search` ignores the field domain and **takes the first match**. Import still goes through. |
| `<custom constraint> already has a ... with the same values` | **error** | The row collides with a record that already exists, or with another row in the same file. |

## Why re-importing a one2many duplicates rows
The file carries the parent's External ID, but **not** an id for each child line. Core
`ir_fields._str_to_one2many` turns every child row that has no id into `Command.create`. It never
updates or replaces the existing children. So importing the same file twice always collides
with the lines the first import created. Fixes:
1. Export again with the `<o2m>/ID` column ticked, edit that file, then import it. The rows are
   updated in place. This is the recommended fix and needs no code.
2. Delete the existing child lines and **Save**, then import. Before you say it is clean,
   re-read the children over RPC. The user said "anh xoá rồi" while both lines were still in the DB.
3. Code: replace the parent's whole o2m on import. This changes how Odoo import behaves, so
   offer it only when re-imports are frequent.

## Duplicate m2o names still matter (as a latent bug, not as the error)
`cennos.level.set.line` has `L1`/`L2`/`L3` in two level sets: Standard ids 1/3/7 and XO ids
8/27/28/(L4 29). Because the importer takes the first match, it always picks the Standard level.
For a process on the XO set you then get `Agent Level ... is not in the Level Set of Process`.
Fix: use a `<field>/Database ID` (`.id`) column, or resolve the level within the process's set in
code. `project.task` has 5,168 duplicated names, so a Task column has the same risk.

## Dry-run recipe (JSON-RPC, writes nothing)
```python
import csv, io
b = io.StringIO(); w = csv.writer(b); w.writerow(headers); w.writerows(rows)   # real CSV, real newlines
imp = kw('base_import.import', 'create', [{'res_model': MODEL, 'file': b.getvalue(),   # plain str for CSV
                                            'file_name': 't.csv', 'file_type': 'text/csv'}])
opts = {'quoting': '"', 'separator': ',', 'has_headers': True, 'encoding': 'utf-8', 'date_format': '',
        'datetime_format': '', 'float_thousand_separator': ',', 'float_decimal_separator': '.', 'fields': []}
res = kw('base_import.import', 'execute_import', [[imp], fields, headers, opts], {'dryrun': True})
for msg in res['messages']: print(msg['type'], msg['message'], msg.get('rows'))
```
- `fields` are technical paths (`id`, `goal_speed_ids/level_id`, …), and `headers` are the file's labels.
- Pitfalls hit here: putting base64 into `file` for a CSV, and hand-joined rows with no newline. Both
  give `all rows should be of the same size … title row has N entries while the first row has 1`.
  Uploading the `.xlsx` bytes over JSON gave `Unable to read file as 'xlsx'`. Read the xlsx locally
  with `read_file` and rebuild it as CSV.
- Test variants: the whole file, each row alone, and the row against the current DB state. Then
  report a table of variant → result, and quote errors and warnings separately.

## Access notes
- Some hosts return **404 on `/xmlrpc/2/*`** while the web works. Use JSON-RPC instead:
  `POST /web/session/authenticate {db, login, password}` with a cookie jar, then
  `/web/dataset/call_kw`. `/web/database/list` (JSON-RPC) still lists DBs.
- A DB that authenticates but answers `call_kw` with 404 is probably filtered by `dbfilter`
  for that hostname. Report it as unreadable rather than retrying.

## "Cảnh báo nhưng vẫn import thành công?" — the code answer
- `ir_fields.py` (~559 on Odoo 18, ~545 on 19): `name_search(name=value, operator='=')` with **no domain**,
  appends `ImportWarning`, then takes `ids[0]`.
- `models.py:1587`: an exception subclassing `Warning` becomes type `warning`, everything else `error`.
- `models.py:1435` (Odoo 19: `odoo/orm/models.py:1059`): rollback **only if any message is `error`**.

## User pushback: "domain trên field sẽ tự thêm vào search ở server"
This is wrong for Odoo 17–19, and you should say so with evidence instead of agreeing:
- A field `domain=` is only shipped to the client via `fields_get` and used by the many2one widget.
  The ORM does not apply it in `name_search`, `search`, or `write`. You can write an out-of-domain id
  over RPC and it will save.
- The proof is in this case: `level_id` **already had** `domain="[('set_id.process_ids','in',process_id)]"`,
  and the import still reported 2 matches.
- Server-side enforcement uses other mechanisms: `check_company=True`, `@api.constrains`, or record rules.
- Give the user a self-check: import an XO-set process with `L2`. If the domain applied, it would succeed.

## Shipped fix (cennos MR !251, `cennos_timesheet_qa`)
Add `create`/`write` on the abstract `cennos.qa.process.line`, so it covers Goal Speed and Goal Quality.
If the chosen `level_id.set_id` is not the process's `level_set_id`, swap it for the line with the same
`level` in the process's set. If there is no line with that name, keep the value so
`_check_level_in_process_set` still raises. One2many import passes `process_id` in the child vals, so
the remap in `create` covers import.
- The warning stays, because it fires in core before the module code runs. Say so up front.
- Verify it with a real `execute_import` in `odoo shell`, using two level sets you build yourself (a
  cloned DB may have none). Check that a Standard process gets Standard L2/L3 and an XO process gets
  XO L2/L3. Then stash the fix and confirm the new test errors.

## Follow-up: "có cách nào không hiện cảnh báo?" — the option menu
The user asked this right after the MR, then floated "đổi display name". Answer with these facts:
- **Making `name_search` choose the right set during import is not feasible.** It receives only the
  string. For an o2m import, the child value is converted before the parent row is written, so there
  is no process to scope by. The only route is overriding core `load`/`_extract_records`, which is
  fragile.
- **Suppressing the warning is cheap (~6 lines).** Override `name_search` on the m2o comodel only
  when `self.env.context.get('import_file')` is set, and collapse exact-name duplicates to one id. The
  `create`/`write` remap still fixes the set. Trade-off: any *other* model importing that m2o loses
  its warning and silently gets the first match.
- **Changing `display_name` alone does nothing.** Import matches via `_search_display_name`, which
  searches `_rec_names_search` or `_rec_name` (`level`), not the computed label. Pair
  `_compute_display_name` → `L2 (XO 0–2–6–12)` with a `_search_display_name` that also accepts the
  long form. Then re-exported files carry the unique label and import cleanly, while old `L2` files
  still work (with the warning, remapped by !251). Cost: the long label appears everywhere the m2o is
  shown (forms, reports, group-by). Ask whether that is acceptable or only wanted on forms/dropdowns.
- **Not viable:** a global unique constraint on the name. The sets legitimately need their own
  L1–L3 with different tenure ranges. Renaming XO levels to `XO-L1` is data-only, but it changes the
  label everywhere too.

## Running cennos (Odoo 19) tests locally
- PG local is `127.0.0.1:5433`, user `doan`/`doan`. `~/PyCharmMiscProject/odoo/cennos/run.sh test`
  clones DB `cennos`. Only `its_*` DBs have `cennos_timesheet_qa` installed, so clone
  `its_taskcode`: `createdb -T its_taskcode gl_t`. Dropping/creating a DB needs user approval.
- Run Odoo with a clean env, because the Hermes venv hides `~/.local` site-packages
  (`No module named 'babel'`):
  `env -i HOME=$HOME PATH=/usr/bin:/bin LANG=C.UTF-8 /usr/bin/python3.11 odoo19/odoo-bin -c conf ...`.
- A cloned DB is behind `dev`. Upgrade the parent module too
  (`-u cennos_recruitment,cennos_timesheet_qa`), otherwise you get an xpath `page_rework_history`
  ParseError that has nothing to do with the fix.
- If the user's working branch is dirty, run `git worktree add /tmp/cennos-wt -b <fix> upstream/dev`.
  Remove the worktree and drop the test DB afterwards.
- For the MR, push to `origin` (fork `doanvh/odoo-portal`), then run
  `glab mr create -R cennos/odoo-portal --head doanvh/odoo-portal --source-branch <b> --target-branch dev --yes`.
