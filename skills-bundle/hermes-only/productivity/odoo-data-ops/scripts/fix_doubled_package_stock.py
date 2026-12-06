"""Fix packages doubled by the package-location relocation bug (see references/package-relocation-double-stock.md).

Per package with a negative quant at Vendors:
  Vendors quant -> 0, destination quant -> current - qty moved by the single "di dời thủ công" line
  whose source != destination. The plan is re-read live every run, so reruns are idempotent.
Packages that don't fit (several positive quants, no unique relocation line, reserved qty, negative
target) are SKIPPED and printed. Handle them by hand.

Usage (password via env, never argv; argv shows up in `ps` and in shell history):
  ODOO_URL=https://qms.garco10.com.vn ODOO_LOGIN=admin ODOO_PASSWORD=... \
    python3 fix_doubled_package_stock.py <N|all> [--apply]
Run 1 -> verify -> 10 -> verify -> all. Without --apply it only prints the plan.
"""
import collections, json, os, re, sys
import requests

URL, LOGIN, PWD = os.environ['ODOO_URL'], os.environ['ODOO_LOGIN'], os.environ['ODOO_PASSWORD']
VENDORS = int(os.environ.get('VENDORS_LOCATION_ID', 4))
RELOC_REF = os.environ.get('RELOC_REF', 'di dời thủ công')        # "Package manually relocated" (vi)
REASON = os.environ.get('REASON', 'Sửa tồn nhân đôi do di dời cuộn')

s = requests.Session()
tok = re.search(r'name="csrf_token" value="([^"]+)', s.get(URL + '/web/login').text).group(1)
s.post(URL + '/web/login', data={'login': LOGIN, 'password': PWD, 'csrf_token': tok})


def kw(model, method, args, kwargs=None):
    r = s.post(URL + '/web/dataset/call_kw', json={'jsonrpc': '2.0', 'method': 'call', 'params': {
        'model': model, 'method': method, 'args': args, 'kwargs': kwargs or {}}}).json()
    if 'error' in r:
        raise RuntimeError(r['error']['data']['message'][:400])
    return r.get('result')  # JSON-RPC omits 'result' when the method returns None (action_apply_inventory)


def plan(limit):
    neg = kw('stock.quant', 'search_read', [[('location_id', '=', VENDORS), ('package_id', '!=', False), ('quantity', '<', 0)]],
             {'fields': ['package_id', 'quantity'], 'order': 'id'})
    pkg_ids = [q['package_id'][0] for q in neg]
    quants = kw('stock.quant', 'search_read', [[('package_id', 'in', pkg_ids)]],
                {'fields': ['package_id', 'location_id', 'quantity', 'reserved_quantity']})
    rel = kw('stock.move.line', 'search_read', [[('result_package_id', 'in', pkg_ids), ('picking_id', '=', False),
                                                 ('state', '=', 'done'), ('reference', 'ilike', RELOC_REF)]],
             {'fields': ['result_package_id', 'location_id', 'location_dest_id', 'quantity']})
    by_q, by_rel = collections.defaultdict(list), collections.defaultdict(list)
    for q in quants:
        by_q[q['package_id'][0]].append(q)
    for m in rel:
        if m['location_id'][0] != m['location_dest_id'][0]:  # skip the dest->dest self-move
            by_rel[m['result_package_id'][0]].append(m)
    out, skipped = [], []
    for v in neg:
        p = v['package_id'][0]
        pos = [q for q in by_q[p] if q['quantity'] > 0]
        moved = by_rel[p]
        reason, target = None, None
        if len(pos) != 1:
            reason = f'{len(pos)} positive quants'
        elif len(moved) != 1 or moved[0]['location_dest_id'][0] != pos[0]['location_id'][0]:
            reason = 'relocation line not unique / not into current location'
        elif any(q['reserved_quantity'] for q in by_q[p]):
            reason = 'reserved'
        else:
            target = round(pos[0]['quantity'] - moved[0]['quantity'], 4)
            if target < -1e-6:
                reason = f'negative target {target}'
        if reason:
            skipped.append((v['package_id'][1], reason))
            continue
        out.append({'package': v['package_id'][1], 'vendor_quant': v['id'], 'dest_quant': pos[0]['id'],
                    'dest': pos[0]['location_id'][1], 'dest_qty': pos[0]['quantity'],
                    'relocated': moved[0]['quantity'], 'dest_target': max(target, 0.0)})
    return (out if limit == 'all' else out[:int(limit)]), skipped, len(neg)


def apply(items):
    ctx = {'inventory_mode': True, 'inventory_name': REASON}
    for it in items:
        kw('stock.quant', 'write', [[it['vendor_quant']], {'inventory_quantity': 0.0}], {'context': ctx})
        kw('stock.quant', 'write', [[it['dest_quant']], {'inventory_quantity': it['dest_target']}], {'context': ctx})
        res = kw('stock.quant', 'action_apply_inventory', [[it['vendor_quant'], it['dest_quant']]], {'context': ctx})
        if res:  # a wizard (conflict/outdated quant) means nothing was applied
            raise RuntimeError(f"{it['package']}: apply returned wizard {json.dumps(res)[:200]}")


if __name__ == '__main__':
    items, skipped, total_neg = plan(sys.argv[1])
    print(f'negative vendor quants now: {total_neg}; planned: {len(items)}; skipped: {len(skipped)}')
    for sk in skipped[:20]:
        print('  SKIP', sk)
    for it in items[:5]:
        print('  PLAN', it)
    if '--apply' in sys.argv[2:]:
        apply(items)
        print(f'APPLIED {len(items)}')
        after = kw('stock.quant', 'read', [[i for it in items for i in (it['vendor_quant'], it['dest_quant'])], ['quantity']])
        qty = {a['id']: a['quantity'] for a in after}
        bad = [it['package'] for it in items
               if abs(qty.get(it['vendor_quant'], 0)) > 1e-6 or abs(qty.get(it['dest_quant'], 0) - it['dest_target']) > 1e-6]
        print('verify mismatches:', bad or 'none')
