# Pivot/graph crashes with `time zone "Asia/Saigon" not recognized`

## Symptom
A list view opens normally, but switching to **pivot** (or graph, or a date group-by) raises:
```
psycopg2.errors.InvalidParameterValue: time zone "Asia/Saigon" not recognized
```
Seen on accounting-new.coreventure.vn (`odoo18-accounting9`, action-408 Moves History,
`stock.move.line`). Only some users are affected.

## Cause
- When grouping by a date (`date:day`/`date:month`), `read_group` pushes the user's `tz` into SQL as
  `timezone(<tz>, ...)`.
- `Asia/Saigon` is a legacy alias of `Asia/Ho_Chi_Minh`. `pytz` still lists it, so Odoo offers it in
  Preferences and accepts it.
- The prod PostgreSQL does not recognise the alias. Most likely its tzdata ships without the
  backward/legacy names (Debian `tzdata-legacy`), but that is not verified on the server.

## Reproduce in one call (proves the cause per tz)
```python
for tz in ("Asia/Saigon", "Asia/Ho_Chi_Minh"):
    try:
        X("stock.move.line", "read_group",
          [[["state", "=", "done"]], ["quantity:sum"], ["date:month"]],
          {"lazy": False, "limit": 2, "context": {"tz": tz}})
        print(tz, "OK")
    except xmlrpc.client.Fault as e:
        print(tz, "FAIL")
```

## Data fix (done 2026-11-02)
Find the affected users with `res.users` `search [('tz','=','Asia/Saigon')]`, using
`active_test=False`. Write `tz='Asia/Ho_Chi_Minh'` on them. This is the same UTC+7 offset, so
displayed times do not change. 7 users were fixed.

Then verify in the browser:
1. Log in as an affected user.
2. Open `/odoo/action-<id>?view_type=pivot`.
3. Check that `.o_pivot table` exists and no error dialog appears.

## Why "edit the default user template" does NOT prevent it
The user asked whether this can be fixed in the user template. The answer is no.
- `base.default_user` only supplies the default **groups** for new internal users
  (`_default_groups`). Its `tz` is unused.
- `res.users._login` (`odoo/addons/base/models/res_users.py` ~938) runs:
  `tz = request.cookies.get('tz')`. If `tz in pytz.all_timezones` and the user has no `tz` or no
  `login_date`, it sets `user.tz = tz`.
- The browser sends its own zone in that cookie, and Chrome in Vietnam often reports `Asia/Saigon`.
  So the alias comes back on every first login.
- Users created in the UI take `tz` from the creator's context (`res.partner.tz` default).
- The portal template (`base.template_portal_user_id`) is copied only for portal signups.

## Durable options (offer as a numbered choice)
1. **Code:** normalise `Asia/Saigon` to `Asia/Ho_Chi_Minh` on `res.users`/`res.partner` write and
   create, and in the `_login` cookie path. Optionally filter the legacy aliases out of the
   `_tz_get` selection. About 10 lines plus one test, delivered as a PR.
2. **Infra:** install `tzdata-legacy` (or the full tzdata) on the PostgreSQL host so it accepts the
   alias. No code change, but it needs whoever runs the AWS DB.
