---
name: metabase-expert
description: Edit the native SQL of a Metabase saved question (card) WITHOUT breaking its filters/parameters or mangling Vietnamese column names. Use whenever changing the SQL of an existing Metabase question — adding/removing WHERE clauses, renaming columns, editing CTEs. Triggers on "sửa báo cáo metabase", "edit metabase question", "update SQL báo cáo", or when a prior SQL edit broke the filter widgets or turned Vietnamese text into "?".
---

# Editing Metabase Question SQL Safely

## The two traps

Editing a Metabase card's SQL breaks things in two ways if done wrong:

1. **Filters die** — MCP tools (`construct_native_query` + `update_question`) re-parse the SQL and **regenerate all `template-tags` as `type: "text"`**. This wipes `date` (calendar), `dimension` (field dropdown + field-id mapping), and `boolean` tags. SQL ends up correct but every filter widget is broken.
2. **Vietnamese column names become `?` / `�`** — PowerShell 5.1 `Invoke-RestMethod` sends the request body as non-UTF-8. `"Doanh số"` → `"Doanh s?"`.

## The rule

**Only patch `stages[0].native`. Never let any tool rebuild `template-tags`.** Do it by GET → replace one field → PUT via the REST API, using Python for UTF-8.

Do **NOT** use the MCP `construct_native_query` / `update_question` tools for editing an existing question that has configured filters — they regenerate template-tags.

## Procedure

### 1. Get a session token (via curl, not urllib — urllib gets 403 without a browser UA)

```bash
SESSION=$(curl -s "https://fata2-metabase.doanvh.qzz.io/api/session" \
  -H "Content-Type: application/json" \
  -d '{"username": "<user>", "password": "<pass>"}' \
  | python -c "import json,sys; print(json.load(sys.stdin)['id'])")
```

Ask the user to run the curl if you don't have credentials. Session tokens expire — re-login on `403 Forbidden`.

### 2. Write the new SQL to a UTF-8 file using the **Write tool**

Bash heredocs corrupt UTF-8 and choke on `'` inside SQL (e.g. `'Tổng'`). `/tmp` is unreliable on this Windows bash. Use the Write tool to create a temp `.sql` file inside the repo, e.g. `E:\work\thinh_cuong\fata_crm\_tmp_sql.sql`. Keep every `[[{{param}}]]`, `{{date_from}}` etc. exactly as-is — those are the filter references.

### 3. GET the card, replace only `native`, PUT (Python, UTF-8)

```python
import json, urllib.request, re
SESSION = "<session>"
BASE = "https://fata2-metabase.doanvh.qzz.io/api"
UA = {"User-Agent": "Mozilla/5.0", "X-Metabase-Session": SESSION}

sql = open(r"E:\work\thinh_cuong\fata_crm\_tmp_sql.sql", encoding="utf-8").read()

# GET current card — keeps template-tags untouched
c = json.load(urllib.request.urlopen(urllib.request.Request(f"{BASE}/card/<ID>", headers=UA)))
dq = c["dataset_query"]
dq["stages"][0]["native"] = sql            # patch ONLY this field

body = json.dumps({"dataset_query": dq}, ensure_ascii=False).encode("utf-8")   # UTF-8 critical
h = dict(UA); h["Content-Type"] = "application/json; charset=utf-8"
urllib.request.urlopen(urllib.request.Request(f"{BASE}/card/<ID>", data=body, method="PUT", headers=h))
```

Run it with the `Bash` tool calling `python`. Do NOT use PowerShell `Invoke-RestMethod` (mangles UTF-8).

### 4. Verify — check bytes, not the console (console cp1252 lies)

```python
c = json.load(urllib.request.urlopen(urllib.request.Request(f"{BASE}/card/<ID>", headers=UA)))
n = c["dataset_query"]["stages"][0]["native"]
cols = [m.group(1) for m in re.finditer(r'AS "([^"]+)"', n)]
bad = [x for x in cols if chr(0xfffd) in x or "?" in x]
print("BAD_COUNT", len(bad))                      # must be 0
print("SAMPLE_HEX", cols[0].encode("utf-8").hex())  # e.g. "Doanh số" == 446f616e682073e1bb91
```
Never `print()` the Vietnamese strings directly — the Windows console (cp1252) raises `UnicodeEncodeError` or shows `?`, which is a display artifact, not the stored value. Check `chr(0xfffd)`/`"?"` membership and hex instead.

### 5. Delete the temp SQL file.

## Confirm the template-tags survived

Optional sanity check after PUT — every tag should keep its real type:

```python
for t in dq["stages"][0]["template-tags"]:
    print(t["name"], t["type"], t.get("widget-type",""))
# expect: date_from date | cty dimension string/= | team dimension string/contains | is_marketing boolean ...
```

If any tag shows `type: text` that used to be `date`/`dimension`/`boolean`, something rebuilt them — you used the wrong tool. Revert and redo via GET→patch→PUT.

## Adding a NEW filter (widget must appear in the UI)

A native filter needs **two** things in sync, both keyed by the same `id`:

1. `dataset_query.stages[0].template-tags` — the SQL param definition (type/widget/dimension).
2. `card.parameters` — the **widget registration**. Without this the filter works in SQL but **no widget shows in the UI**.

So after adding a `[[ AND {{warehouse}} ]]` reference + its template-tag, you MUST also append a matching entry to `card.parameters`:

```python
c = json.load(urllib.request.urlopen(urllib.request.Request(f"{BASE}/card/<ID>", headers=UA)))
params = c.get("parameters", [])
tags = c["dataset_query"]["stages"][0]["template-tags"]
wtag = next(t for t in tags if t["name"] == "warehouse")

if not any(p.get("slug") == "warehouse" for p in params):
    params.append({
        "id": wtag["id"],                                        # MUST equal the template-tag id
        "type": "string/=",                                      # match the tag's widget-type
        "target": ["dimension", ["template-tag", "warehouse"]],
        "name": "Kho hàng",
        "slug": "warehouse",
    })

body = json.dumps({"parameters": params}, ensure_ascii=False).encode("utf-8")
h = dict(UA); h["Content-Type"] = "application/json; charset=utf-8"
urllib.request.urlopen(urllib.request.Request(f"{BASE}/card/<ID>", data=body, method="PUT", headers=h))
```

You can PUT `{"parameters": ...}` alone (separate from the SQL PUT) — Metabase patches only the fields you send.

For a `dimension` template-tag, the `dimension` value is `["field", {"lib/uuid": "<uuid>", "base-type": "type/Text", "effective-type": "type/Text"}, <field_id_int>]` (numeric field id + options map, NOT `["field", {}, int]` which silently reverts, and NOT a portable FK array which 400s). Look the id/uuid up from DB metadata or a known-good card (see below).

## If filters ARE broken and must be rebuilt

A `dimension` tag needs the numeric **field id** PLUS a `lib/uuid` options map. Two wrong forms:

- `["field", {}, <id_int>]` — PUT returns 200 but Metabase **silently reverts the tag to `type: text`** on next read (this bites: the save looks successful, filters stay broken).
- `["field", {}, ["db","schema","table","col"]]` (portable FK tuple) — rejected: `should be a positive int` / `should be a string`.

The ONLY form that sticks:
```python
["field", {"lib/uuid": "<uuid>", "base-type": "type/Text", "effective-type": "type/Text"}, <field_id_int>]
```

Get the field id from DB metadata; copy `lib/uuid` from a known-good card's tag (e.g. card 201) or from the metadata field's `lib/uuid`:

```python
m = json.load(urllib.request.urlopen(urllib.request.Request(f"{BASE}/database/<db_id>/metadata", headers=UA)))
for tbl in m["tables"]:
    if tbl["name"] in ("res_users","crm_group","crm_team","erpx_crm_system"):
        for f in tbl["fields"]:
            if f["name"] == "name": print(tbl["name"], f["id"], f.get("lib/uuid"))
```

Then a dimension tag is:
```python
{"id": "<uuid>", "name": "cty", "display-name": "Công ty",
 "type": "dimension", "widget-type": "string/=",
 "dimension": ["field", {"lib/uuid": "<uuid>", "base-type": "type/Text", "effective-type": "type/Text"}, <field_id_int>]}
# add "options": {"case-sensitive": False} for string/contains
```

Known Fabico DB (id=9) name fields: `crm_group.name`=43354, `crm_team.name`=44068, `erpx_crm_system.name`=44649, `res_users.name`=51783. Their `lib/uuid`s are recorded in card 201's template-tags (fd35657d…=system, 111e80db…=cty, 558b4724…=team, 0b7e103f…=nvien) — copy from there rather than guessing.

**After ANY rebuild: always re-GET and re-check the tag types.** A PUT can return 200 while the tags were reverted to `text`; only the read-back proves the filters survived.

## Reference

- DB "Fata" = id 8; DB "fabico" = id 9.
- Dashboard 44 "Phòng MKT - Báo cáo Marketing FBC" → cards 179, 180, 181.
- Filter widget types seen: `date`, `boolean`, `dimension` + `string/=` (exact dropdown), `dimension` + `string/contains` (case-insensitive text).
