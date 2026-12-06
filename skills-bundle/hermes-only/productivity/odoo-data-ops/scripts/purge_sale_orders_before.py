"""Delete sale.order with date_order < CUTOFF + their stock.picking, via ORM in a temp server action.
Verified Odoo 12 (dflvinh, 5,598 orders). Edit BASE/DB/PW/CUTOFF. Run in background (>10 min for 5k).
Usage: python3 purge_sale_orders_before.py <batch> [max_runs]   (pilot: 20 1, then 300)"""
import sys, csv, time, xmlrpc.client
BASE = "https://HOST"; DB = 'DB'; PW = 'PASSWORD'; uid = 2
CUTOFF = '2026-09-25 00:00:00'
BATCH = int(sys.argv[1]); MAX = int(sys.argv[2]) if len(sys.argv) > 2 else 999
m = xmlrpc.client.ServerProxy(BASE + "/xmlrpc/2/object", allow_none=True)
X = lambda *a, **k: m.execute_kw(DB, uid, PW, *a, **k)
DOM = [('date_order', '<', CUTOFF)]

bk = 'so_before_%s_%s.csv' % (DB, CUTOFF[:10])
try:
    open(bk).close()
except FileNotFoundError:
    rows = X('sale.order', 'search_read', [DOM], {'fields': ['name', 'date_order', 'partner_id', 'amount_total', 'state']})
    with open(bk, 'w', newline='') as f:
        w = csv.writer(f); w.writerow(['name', 'date_order', 'partner', 'amount_total', 'state'])
        for r in rows:
            w.writerow([r['name'], r['date_order'], r['partner_id'] and r['partner_id'][1], r['amount_total'], r['state']])
    print('backup', len(rows), bk, flush=True)

code = """
orders = env['sale.order'].sudo().search([('date_order','<','%s')], limit=%d)
picks = env['stock.picking'].sudo().search([('sale_id','in',orders.ids)])
if picks.filtered(lambda p: p.state == 'done'):
    raise Warning('done picking in batch')
picks.filtered(lambda p: p.state not in ('done','cancel')).action_cancel()
picks.unlink()
orders.filtered(lambda o: o.state != 'cancel').action_cancel()
orders.unlink()
env.cr.commit()
""" % (CUTOFF, BATCH)
mid = X('ir.model', 'search', [[('model', '=', 'sale.order')]])[0]
act = X('ir.actions.server', 'create', [{'name': 'tmp_purge_so', 'model_id': mid, 'state': 'code', 'code': code}])
try:
    for i in range(MAX):
        n = X('sale.order', 'search_count', [DOM])
        if n == 0:
            break
        t = time.time()
        try:
            X('ir.actions.server', 'run', [[act]])
        except xmlrpc.client.Fault as e:
            if 'marshal None' not in e.faultString:  # run() returning None = success
                raise
        print('run', i, 'before', n, 'after', X('sale.order', 'search_count', [DOM]), '%.1fs' % (time.time() - t), flush=True)
finally:
    X('ir.actions.server', 'unlink', [[act]])
print('DONE remaining', X('sale.order', 'search_count', [DOM]))
