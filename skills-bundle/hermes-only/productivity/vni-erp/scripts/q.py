#!/usr/bin/env python3
"""Query erp.vni.edu.vn (Odoo 18 EE, DB vni3) qua XML-RPC.

Dùng:
  python3 q.py count sale.order '[["state","=","sale"]]'
  python3 q.py read sale.order '[["id","=",1]]' name,partner_id,amount_total
  python3 q.py group sale.order '[]' team_id amount_total
  python3 q.py fields sale.order tuition        # tìm field theo từ khóa
  python3 q.py call <model> <method> '<json args>'
Import: from q import x, ODOO
"""
import sys, json, xmlrpc.client, os

URL = os.environ.get("VNI_URL", "https://erp.vni.edu.vn")
DB = os.environ.get("VNI_DB", "vni3")
USER = os.environ.get("VNI_USER", "admin")
PWD = os.environ.get("VNI_PWD", "<REDACTED>")

_uid = None
_obj = None


def _conn():
    global _uid, _obj
    if _uid is None:
        _uid = xmlrpc.client.ServerProxy(f"{URL}/xmlrpc/2/common").authenticate(DB, USER, PWD, {})
        if not _uid:
            raise SystemExit("auth failed")
        _obj = xmlrpc.client.ServerProxy(f"{URL}/xmlrpc/2/object", allow_none=True)
    return _uid, _obj


def x(model, method, args, kw=None):
    uid, obj = _conn()
    return obj.execute_kw(DB, uid, PWD, model, method, args, kw or {})


def main(a):
    cmd = a[0]
    if cmd == "count":
        print(x(a[1], "search_count", [json.loads(a[2]) if len(a) > 2 else []]))
    elif cmd == "read":
        dom = json.loads(a[2]) if len(a) > 2 else []
        f = a[3].split(",") if len(a) > 3 else []
        lim = int(a[4]) if len(a) > 4 else 80
        print(json.dumps(x(a[1], "search_read", [dom], {"fields": f, "limit": lim}), ensure_ascii=False, indent=1))
    elif cmd == "group":
        dom = json.loads(a[2]) if len(a) > 2 else []
        gb = a[3].split(",")
        agg = a[4].split(",") if len(a) > 4 else []
        print(json.dumps(x(a[1], "read_group", [dom, agg + gb, gb], {"lazy": len(gb) == 1}), ensure_ascii=False, indent=1))
    elif cmd == "fields":
        kw = a[2].lower() if len(a) > 2 else ""
        r = x("ir.model.fields", "search_read", [[["model", "=", a[1]]]],
              {"fields": ["name", "field_description", "ttype", "relation", "store", "compute", "related"]})
        for d in sorted(r, key=lambda z: z["name"]):
            if kw and kw not in d["name"].lower() and kw not in (d["field_description"] or "").lower():
                continue
            print(f"{d['name']:38s} {d['ttype']:12s} {d['relation'] or '':26s} {d['field_description']}"
                  f"{'  [compute' + ('/store]' if d['store'] else '/NOTstore]') if d['compute'] else ''}"
                  f"{'  related=' + d['related'] if d['related'] else ''}")
    elif cmd == "call":
        print(json.dumps(x(a[1], a[2], json.loads(a[3]), json.loads(a[4]) if len(a) > 4 else {}), ensure_ascii=False, indent=1))
    else:
        raise SystemExit(__doc__)


if __name__ == "__main__":
    if len(sys.argv) < 2:
        raise SystemExit(__doc__)
    main(sys.argv[1:])
