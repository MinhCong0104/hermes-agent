# Mock License Server for Windows App Testing

## When to use
App dùng HTTPS API cho license check (Supabase Edge Function, custom backend).
Cần chạy app thật trên Windows mà không có key hợp lệ.

## Architecture
```
App → DNS → hosts file → 127.0.0.1:443 → mock_server.py → {ok: true}
```

## Steps (Windows, Administrator CMD)

### 1. Hosts redirect
```
echo 127.0.0.1  TARGET_HOSTNAME  # AUDIT-MOCK >> C:\Windows\System32\drivers\etc\hosts
ipconfig /flushdns
```

### 2. Self-signed cert
```
openssl req -x509 -newkey rsa:2048 -keyout server.key -out server.pem -days 30 -nodes \
  -subj "/CN=TARGET_HOSTNAME" \
  -addext "subjectAltName=DNS:TARGET_HOSTNAME,IP:127.0.0.1"
```
Nếu không có openssl CLI: Git for Windows có sẵn ở `C:\Program Files\Git\usr\bin\openssl.exe`.

### 3. Trust cert (để app không báo SSL error)
```
certutil -addstore Root server.pem
```
Cleanup: `certutil -delstore Root TARGET_HOSTNAME`

### 4. Mock server (Python stdlib)
```python
import http.server, json, ssl
class Handler(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        self.send_response(200)
        self.send_header('Content-Type', 'application/json')
        self.end_headers()
        self.wfile.write(json.dumps({"ok": True, "plan": "lifetime"}).encode())

server = http.server.HTTPServer(('127.0.0.1', 443), Handler)
ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
ctx.load_cert_chain('server.pem', 'server.key')
server.socket = ctx.wrap_socket(server.socket, server_side=True)
server.serve_forever()
```

### 5. Launch app
App kết nối tới mock server thay vì server thật.

## Pitfalls
- License key phải đúng format regex client-side (`_KEY_PATTERN` trong bytecode). Dùng key giả đúng format.
- Response phải đúng enum/field types mà client validate (vd `plan in ('day','week','month','lifetime')`).
- Port 443 cần Administrator. Dùng `--port 8443` nếu không có, nhưng app sẽ không kết nối được (hardcoded HTTPS = port 443).
- `REQUESTS_CA_BUNDLE=""` không ăn nếu app PyInstaller bundle riêng `certifi`. Phải cài cert vào Windows trust store.
- Cleanup hosts + cert khi xong, không để redirect permanent.

## Windows Sandbox (`WDAGUtilityAccount`)
Hosts file bị Sandbox DNS resolver bỏ qua. Dùng mitmproxy thay:

### mitmproxy setup
```powershell
pip install mitmproxy

# 1. Generate + install CA cert
mitmdump -p 8080 --set connection_strategy=lazy  # chạy 3s rồi Ctrl+C
certutil -addstore Root "%USERPROFILE%\.mitmproxy\mitmproxy-ca-cert.cer"

# 2. Chạy mitmdump với addon
mitmdump -s mitm_addon.py -p 8080 --ssl-insecure

# 3. Set system proxy (PowerShell, Admin)
Set-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings" -Name ProxyEnable -Value 1
Set-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings" -Name ProxyServer -Value "127.0.0.1:8080"
# Refresh proxy
$null = [System.Runtime.InteropServices.Marshal]::GetLastWin32Error()

# 4. Set env cho app
$env:HTTP_PROXY = "http://127.0.0.1:8080"
$env:HTTPS_PROXY = "http://127.0.0.1:8080"

# 5. Chạy app
.\Garena_Licensed.exe

# 6. Cleanup
Set-ItemProperty -Path "HKCU:\...\Internet Settings" -Name ProxyEnable -Value 0
certutil -delstore Root mitmproxy
```

### mitmproxy addon (`mitm_addon.py`)
```python
from mitmproxy import http
import json

TARGET_HOST = "wvsflrspoqyguulljasa.supabase.co"

def request(flow: http.HTTPFlow):
    if TARGET_HOST not in flow.request.pretty_host:
        return
    # Log request
    print(f"{flow.request.method} {flow.request.url}")
    if flow.request.content:
        print(f"  Body: {flow.request.content.decode()[:500]}")
    # Mock license API
    if "/functions/v1/garena-license-api" in flow.request.path:
        flow.response = http.Response.make(200,
            json.dumps({"ok": True, "plan": "lifetime", "expires_at": None}).encode(),
            {"Content-Type": "application/json"})
    # Mock update check
    elif "/rest/v1/app_versions" in flow.request.path:
        flow.response = http.Response.make(200, b"[]",
            {"Content-Type": "application/json"})
```

## PyInstaller bundled certifi workaround
App PyInstaller bundle `certifi/cacert.pem` trong `%TEMP%\_MEIxxxxx\`.
`REQUESTS_CA_BUNDLE` env var KHÔNG ăn. Windows trust store cũng không ăn.
Workaround:
1. Chạy app 1 lần (tạo `_MEI` dir, app sẽ báo SSL error)
2. Đóng app
3. Tìm: `dir /s /b %TEMP%\_MEI*\certifi\cacert.pem`
4. Append mock CA: `type server.pem >> <đường_dẫn_cacert.pem>`
5. Mở app lại — lần này cert được chấp nhận

Với mitmproxy: append `~/.mitmproxy/mitmproxy-ca-cert.pem` thay vì `server.pem`.
