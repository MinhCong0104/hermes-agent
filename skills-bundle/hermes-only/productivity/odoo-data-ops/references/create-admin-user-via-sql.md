# Create an extra admin login directly in PostgreSQL (no admin password known)

Ask shape: "em tự tạo dưới db 1 tài khoản có quyền admin khác đi" — the agent has DB creds (from the
instance's `odoo.conf`) but no Odoo admin password, and needs one to install a module / use RPC.
Verified on mrpig (Odoo 12, PG on a LAN host .118, reached via the .98 gateway). Same SQL works on 13–17
(check columns first — they drift).

## 1. Get to the DB without leaking creds
- Read `db_host/db_port/db_user` from the configured conf; pull `db_password` into a local `umask 077`
  file, never echo it. Delete the file when done.
- No psql/psycopg2 on the app host? Tunnel from the workstation through the gateway and use a throwaway
  client container:
  ```bash
  sshpass -e ssh -N -L 15432:<db_lan_ip>:5432 app2@<gateway>     # background=true
  docker run --rm -i --network host -e PGPASSWORD postgres:16 \
    psql -h 127.0.0.1 -p 15432 -U <db_user> -d <db> -v ON_ERROR_STOP=1 -tA
  ```
  Kill the tunnel after.

## 2. Recon (read-only)
```sql
SELECT string_agg(column_name||case when is_nullable='NO' then '!' else '' end, ', ')
  FROM information_schema.columns WHERE table_name='res_users';   -- required cols per version
SELECT count(*) FROM res_groups_users_rel WHERE uid=2;             -- groups to copy
SELECT left(password,14) FROM res_users WHERE id=2;                -- hash scheme ($pbkdf2-sha512)
```
Guess-free: a `res_partner` column you assume (e.g. `notify_email`) may not exist in that version —
ON_ERROR_STOP + one transaction means the failed attempt wrote nothing; drop the column and rerun.

## 3. Hash the password locally (same scheme Odoo uses)
```bash
umask 077; openssl rand -base64 18 | tr -d '/+=' | cut -c1-16 > /tmp/.pw
uv run --with passlib python -c "from passlib.context import CryptContext as C
pw=open('/tmp/.pw').read(); h=C(['pbkdf2_sha512']).hash(pw); assert C(['pbkdf2_sha512']).verify(pw,h)
open('/tmp/.hash','w').write(h)"
```

## 4. One transaction: partner + user + copy admin's groups and companies
```sql
BEGIN;
WITH p AS (
  INSERT INTO res_partner (name, display_name, active, company_id, customer, supplier, employee,
        is_company, type, lang, tz, email, create_uid, write_uid, create_date, write_date)
  SELECT 'Hermes Admin (VDX)','Hermes Admin (VDX)',true,company_id,false,false,false,false,'contact',
        lang,tz,'hermes.admin@local',2,2,now() at time zone 'utc',now() at time zone 'utc'
  FROM res_partner WHERE id=(SELECT partner_id FROM res_users WHERE id=2) RETURNING id
), u AS (
  INSERT INTO res_users (login,password,active,company_id,partner_id,share,notification_type,
        odoobot_state,create_uid,write_uid,create_date,write_date)
  SELECT 'hermes.admin', :'h', true, a.company_id, p.id, false,'inbox','disabled',2,2,
        now() at time zone 'utc', now() at time zone 'utc'
  FROM res_users a, p WHERE a.id=2 RETURNING id
), g AS (INSERT INTO res_groups_users_rel (gid,uid) SELECT r.gid,u.id FROM res_groups_users_rel r,u WHERE r.uid=2 RETURNING 1
), c AS (INSERT INTO res_company_users_rel (cid,user_id) SELECT r.cid,u.id FROM res_company_users_rel r,u WHERE r.user_id=2 RETURNING 1)
SELECT 'uid='||(SELECT id FROM u)||' groups='||(SELECT count(*) FROM g)||' companies='||(SELECT count(*) FROM c);
COMMIT;
```
Pass the hash with `psql -v h="$(cat /tmp/.hash)"` (quoted `:'h'`). `customer/supplier` exist on ≤12 only.
Odoo ≥13: drop them; ≥17 `res_partner.name`/`display_name` handling differs — check columns.

## 5. Verify with a real login (read-only)
```python
uid = xmlrpc.client.ServerProxy(f'{url}/xmlrpc/2/common').authenticate(db,'hermes.admin',pw,{})
gid = x('ir.model.data','xmlid_to_res_id',['base.group_system'])
x('res.users','search_count',[[('id','=',uid),('groups_id','in',[gid])]])   # 1
```
(Odoo 12 `execute_kw` args: `[args_list]`, kwargs dict — not `*args`.)

## Report
Login/password, groups count copied, "admin untouched", footprint (local pw file, memory entry, DB pw
file deleted, tunnel closed), and how to disable (Settings › Users › untick Active).

## Typical next step: install a module over RPC with that login (verified mrpig)
```python
x('base.module.update','update_module',[[x('base.module.update','create',[{}])]])  # = Update Apps List
mid = x('ir.module.module','search',[[('name','=','<module>')]])                     # state 'uninstalled'
x('ir.module.module','button_immediate_install',[mid])                               # returns an action dict
x('ir.module.module','read',[mid],fields=['state','latest_version'])                 # 'installed'
```
Grep the configured logfile for `<module>:` load lines + ERROR after it. Odoo 12 still needs a container
restart before a freshly copied module's QWeb templates load in the browser — see
`odoo-local-feature-development` §6.
