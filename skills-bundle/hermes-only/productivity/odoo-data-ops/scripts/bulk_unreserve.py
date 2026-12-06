"""Batch-unreserve outgoing 'assigned' pickings of one company.
Usage: python3 bulk_unreserve.py <base_url> [db] [login] [password] [company_id]
"""
import sys, time, xmlrpc.client
B = sys.argv[1]
DB = sys.argv[2] if len(sys.argv) > 2 else "odoo18-accounting"
LOGIN = sys.argv[3] if len(sys.argv) > 3 else "admin"
PW = sys.argv[4] if len(sys.argv) > 4 else "admin"
CO = int(sys.argv[5]) if len(sys.argv) > 5 else 1
uid = xmlrpc.client.ServerProxy(B + "/xmlrpc/2/common", allow_none=True).authenticate(DB, LOGIN, PW, {})
if not uid:
    sys.exit("auth failed")
m = xmlrpc.client.ServerProxy(B + "/xmlrpc/2/object", allow_none=True)
ctx = {'allowed_company_ids': [CO]}
D = [('company_id', '=', CO), ('picking_type_code', '=', 'outgoing'), ('state', '=', 'assigned')]
print("TARGET", B, "START", m.execute_kw(DB, uid, PW, 'stock.picking', 'search_count', [D], {'context': ctx}), flush=True)
done = fails = 0; t0 = time.time()
while True:
    ids = m.execute_kw(DB, uid, PW, 'stock.picking', 'search', [D], {'limit': 500, 'order': 'id', 'context': ctx})
    if not ids:
        break
    try:
        m.execute_kw(DB, uid, PW, 'stock.picking', 'do_unreserve', [ids], {'context': ctx})
    except xmlrpc.client.Fault as e:
        if 'cannot marshal None' not in e.faultString:  # do_unreserve returns None -> committed OK
            fails += 1; print("FAULT", ids[0], e.faultString[-200:], flush=True)
            if fails >= 3:
                break
            continue
    done += len(ids)
    print(f"{done} done, {time.time()-t0:.0f}s", flush=True)
print("REMAINING", m.execute_kw(DB, uid, PW, 'stock.picking', 'search_count', [D], {'context': ctx}), flush=True)
