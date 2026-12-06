# Desktop tutorial video for an Odoo screen: captions + step badge + fake cursor + highlight.
# Usage: uv run --with playwright==<ver with cached chromium> python record_tutorial_desktop.py out.webm
# Proven on mrpig invoice-batch dashboard (1440x900, ~2 min). Adapt the SCRIPT section only.
import shutil, sys
from playwright.sync_api import sync_playwright

BASE, DB, LOGIN, PW = 'http://127.0.0.1:8094', 'demo_db', 'admin', 'admin'
OUT, W, H = sys.argv[1], 1440, 900

OVERLAY = r"""
(() => { if (window.__ov) return; window.__ov = 1;
  const css = document.createElement('style');
  css.textContent = `
   #__cap{position:fixed;left:50%;bottom:28px;transform:translateX(-50%);max-width:1100px;z-index:2147483647;
     background:rgba(20,20,35,.88);color:#fff;font:600 22px/1.45 "Segoe UI",Roboto,"Noto Sans",sans-serif;
     padding:14px 26px;border-radius:12px;pointer-events:none;transition:opacity .3s;text-align:center}
   #__cap b{color:#ffd166}
   #__step{position:fixed;top:56px;right:18px;z-index:2147483647;background:#7c7bad;color:#fff;
     font:700 15px sans-serif;padding:6px 14px;border-radius:20px;pointer-events:none}
   #__tag{position:fixed;top:56px;left:18px;z-index:2147483647;background:#fff3cd;color:#856404;
     font:600 13px sans-serif;padding:5px 12px;border-radius:6px;pointer-events:none}
   #__cur{position:fixed;width:26px;height:26px;margin:-13px 0 0 -13px;border-radius:50%;z-index:2147483647;
     background:rgba(255,80,80,.35);border:3px solid #ff5050;pointer-events:none;left:-50px;top:-50px;
     transition:left .7s ease,top .7s ease}
   #__cur.ping{animation:__p .45s}
   @keyframes __p{50%{transform:scale(1.9);background:rgba(255,80,80,.6)}}
   .__hl{outline:3px solid #ff5050 !important;outline-offset:3px}`;
  const add = () => { document.head.appendChild(css);
    for (const id of ['__cap','__step','__tag','__cur']) { const d=document.createElement('div'); d.id=id; document.body.appendChild(d); }
    document.getElementById('__cap').style.opacity = 0; document.getElementById('__step').style.display = 'none';
    document.getElementById('__tag').textContent = 'DỮ LIỆU DEMO — không phải dữ liệu thật'; };
  document.readyState === 'loading' ? document.addEventListener('DOMContentLoaded', add) : add();
  window.__capSet = (html, step) => { const c=document.getElementById('__cap'), s=document.getElementById('__step');
    c.innerHTML = html; c.style.opacity = html ? 1 : 0; if (step) { s.textContent = step; s.style.display = ''; } };
  window.__curTo = (x, y, ping) => { const c=document.getElementById('__cur'); c.style.left=x+'px'; c.style.top=y+'px';
    if (ping) { c.classList.remove('ping'); void c.offsetWidth; c.classList.add('ping'); } };
})();
"""

with sync_playwright() as p:
    b = p.chromium.launch()
    # log in OUTSIDE the recording, reuse cookies -> video starts on the app, not the login form
    lc = b.new_context(viewport={'width': W, 'height': H}); lp = lc.new_page()
    lp.goto(f'{BASE}/web/login?db={DB}'); lp.fill('input[name=login]', LOGIN); lp.fill('input[name=password]', PW)
    lp.click('button[type=submit]'); lp.wait_for_selector('.o_main_navbar'); state = lc.storage_state(); lc.close()

    ctx = b.new_context(viewport={'width': W, 'height': H}, locale='vi-VN', storage_state=state,
                        record_video_dir='/tmp/tutvid', record_video_size={'width': W, 'height': H})
    ctx.add_init_script(OVERLAY)          # survives every navigation
    pg = ctx.new_page(); pause = pg.wait_for_timeout

    def cap(html, step=None, wait=0):
        pg.evaluate('([h, s]) => window.__capSet(h, s)', [html, step]); wait and pause(wait)

    def point(loc, ping=False):
        loc.scroll_into_view_if_needed(); bb = loc.bounding_box()
        pg.evaluate('([x, y, p]) => window.__curTo(x, y, p)', [bb['x'] + bb['width'] / 2, bb['y'] + bb['height'] / 2, ping])
        pause(800)                          # let the cursor glide before the click

    def click(target, after=900):
        loc = (pg.locator(target) if isinstance(target, str) else target).first
        point(loc, True); loc.click(); pause(after)

    def hl(sel, on=True):
        pg.evaluate('([s, on]) => document.querySelectorAll(s).forEach(e => e.classList.toggle("__hl", on))', [sel, on])

    def close_toasts():  # Odoo notifications sit over bottom-bar buttons and swallow clicks
        pg.evaluate("document.querySelectorAll('.o_notification .o_close').forEach(e => e.click())"); pause(500)

    # ---------------- SCRIPT (edit here) ----------------
    pg.goto(BASE + '/web'); pg.wait_for_selector('.o_main_navbar')
    if not pg.locator('a.o_app').first.is_visible():
        pg.click('.o_menu_toggle, .full'); pause(800)      # open the app switcher (Odoo 12 enterprise-like themes)
    cap('Hướng dẫn: <b>Tên chức năng</b>', 'Giới thiệu', 3500)
    app = pg.locator('a.o_app', has_text='Tên app')
    cap('Bước 1: bấm app <b>Tên app</b>', 'Bước 1'); click(app, 300)
    # ... one cap() per action; ~3.5–4.5 s per caption line so viewers can read it
    cap('Hết.', 'Kết thúc', 3500)
    # ----------------------------------------------------

    path = pg.video.path(); ctx.close(); b.close(); shutil.move(path, OUT); print('VIDEO', OUT)
