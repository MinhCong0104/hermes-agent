# Mock of an external HTTP API (e.g. Viettel S-Invoice) for demos. Never calls the real service.
# Run inside the Odoo container: docker compose exec -d odoo python3 /tmp/mock_external_api.py
# Request number FAIL_AT returns HTTP 500 to demonstrate per-record failure + retry.
import json, time
from http.server import BaseHTTPRequestHandler, HTTPServer

PORT, FAIL_AT, DELAY = 9999, 3, 0.9
n = {'i': 0}


class H(BaseHTTPRequestHandler):
    def do_POST(self):
        self.rfile.read(int(self.headers.get('Content-Length') or 0))
        n['i'] += 1
        time.sleep(DELAY)  # visible "processing" state in the UI
        if n['i'] == FAIL_AT:
            self.send_response(500)
            self.end_headers()
            self.wfile.write(b'mock: service busy, retry later')
            return
        body = {'errorCode': None, 'description': None, 'result': {
            'invoiceNo': 'C26TAA%07d' % n['i'], 'transactionID': 'MOCK%s' % n['i'], 'reservationCode': 'R%s' % n['i']}}
        self.send_response(200)
        self.send_header('Content-Type', 'application/json')
        self.end_headers()
        self.wfile.write(json.dumps(body).encode())

    def log_message(self, *a):
        pass


HTTPServer(('127.0.0.1', PORT), H).serve_forever()
