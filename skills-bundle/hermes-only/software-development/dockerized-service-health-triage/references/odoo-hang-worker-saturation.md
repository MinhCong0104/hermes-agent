# Odoo "trang quay tròn / không vào được": all HTTP workers stuck in a Python loop

Worked case: erp.vni.edu.vn (Odoo 18 EE, `workers = 2`, `limit_time_cpu = 600`). Every URL timed out,
container `Up`, PG healthy. Root cause was **data**: two `hr.employee` rows whose `parent_id` was set to
themselves, so `search_panel_select_range` on `pti.class` (its left filter panel walks the parent
hierarchy) spun forever, using 100% CPU.

## Signature (recognise in 1–2 calls)
- `curl` to `/web/login`, `/odoo`, `/web/webclient/version_info` → `000` after 20s. The same from
  the host to `127.0.0.1:<odoo-port>` hangs too, so nginx is not the cause.
- `top`: N odoo processes at ~100% CPU, where N = `workers` from the conf.
- `pg_stat_activity`: the workers' sessions are `idle in transaction` with `wait_event=ClientRead`.
  The DB is waiting on Python, not the other way round. `pg_blocking_pids` is empty.
- nginx access log: the *first* `499` in the window names the poisoning request (here
  `POST /web/dataset/call_kw/pti.class/search_panel_select_range 499`). Group 499s by path for today.
- Odoo log: `Worker (N) Exception occurred, exiting... CPU time limit exceeded.`, repeating. The
  traceback only shows `signal_time_expired_handler` and does NOT name the request. Odoo respawns the
  worker, the next user reopens the page, and it is stuck again, so the site flaps.

## Get the stack: py-spy, not SIGQUIT
Odoo's `kill -QUIT <worker>` (dumpstacks) printed nothing to the logfile when `log_level = warn`.
py-spy is a static binary and runs from the host on the container PID (no install in the container):
```bash
uv tool install py-spy            # local; binary at ~/.cache/uv/archive-v0/*/bin/py-spy
scp <py-spy> root@host:/root/py-spy
for W in $(ps -eo pid,pcpu,cmd --sort=-pcpu | grep "[o]doo --db_host" | awk '$2>20{print $1}'); do
  /root/py-spy dump --pid $W | grep -vE "threading.py|werkzeug|socketserver" | head -40; done
```
The `workthread` frame names the loop (`get_parent_id (web/models/models.py:448)` →
`_search_panel_sanitized_parent_hierarchy` → `search_panel_select_range`). Tell the user it was
copied, and remove `/root/py-spy` afterwards.

## Parent-cycle check (any model that has parent_id)
```sql
SELECT id,name,parent_id,write_date,write_uid FROM hr_employee WHERE parent_id=id;   -- self-loops
WITH RECURSIVE t(id,start,depth,path) AS (
  SELECT id,id,0,ARRAY[id] FROM hr_employee WHERE parent_id IS NOT NULL
  UNION ALL SELECT e.parent_id,t.start,depth+1,path||e.parent_id
  FROM t JOIN hr_employee e ON e.id=t.id
  WHERE e.parent_id IS NOT NULL AND NOT e.parent_id=ANY(path) AND depth<50)
SELECT DISTINCT t.start,t.path FROM t JOIN hr_employee e ON e.id=t.id WHERE e.parent_id=ANY(t.path);
```
- `hr.employee.parent_id` is computed from `department_id.manager_id`. An employee who is the
  manager of their own department gets themselves as manager. Here `write_uid=1` (`__system__`)
  rewrote 20 employees in the same second. Check `hr_department.manager_id` for the same ids. That
  config is the root to patch; nulling `parent_id` alone may come back.
- Custom `_get_all_parent_managers` loops carrying `max_levels = 10` are safe. Core search-panel and
  `child_of` hierarchy walks have no such guard.

## Fix (prod, ask first)
1. `UPDATE hr_employee SET parent_id=NULL WHERE id IN (...) AND parent_id=id;` Record the old values
   in the report so it can be reverted.
2. `kill <stuck worker pids>`. The prefork master respawns them in about 2s with no container restart.
   A worker in a pure-Python loop may ignore SIGTERM; `kill -9` is fine. The master logs the death
   and forks a replacement (`ps` shows a new pid with the same PPID).
3. Verify `/web/login` returns 200 from outside. Then **replay the poisoning call** over XML-RPC
   rather than opening a browser: for every many2one on the model that points to the cyclic model
   (`fields_get` → `relation=='hr.employee'`), call
   `execute_kw(DB,uid,PW,'pti.class','search_panel_select_range',[field],{'enable_counters':True})`.
   It should return in under 1s. Fixing the data without replaying the call proves nothing.
4. Watch for the cycle being re-written. If it is, fix the department manager config.

## Reporting
Per the user's `/root/CLAUDE.md` rule: the first sentence states the concrete cause (the data cycle
plus all workers saturated), then the evidence table (records and their current values), then the
numbered fix list awaiting approval. Don't list "có thể do A/B/C".
