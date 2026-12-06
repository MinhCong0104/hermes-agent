# Record a mobile-viewport demo of an Odoo backend screen with Playwright.
# Run: cd /tmp && uv run --with playwright==<ver matching ~/.cache/ms-playwright> python record_demo.py out.webm
# Then: ffmpeg -i out.webm -c:v libx264|libopenh264 -pix_fmt yuv420p -vf scale=540:-2,fps=25 -movflags +faststart demo.mp4
import shutil, sys
from playwright.sync_api import sync_playwright

BASE, DB, ACTION = 'http://127.0.0.1:8094', 'demo_db', 'module.action_xmlid'
OUT = sys.argv[1]

with sync_playwright() as p:
    b = p.chromium.launch()
    ctx = b.new_context(viewport={'width': 390, 'height': 844}, device_scale_factor=2, is_mobile=True,
                        has_touch=True, record_video_dir='/tmp/demo_vid',
                        record_video_size={'width': 780, 'height': 1688})
    pg = ctx.new_page()
    pause = pg.wait_for_timeout

    def close_toasts():  # Odoo notifications intercept taps on bottom bars
        pg.evaluate("document.querySelectorAll('.o_notification .o_close').forEach(e => e.click())")
        pause(600)

    pg.goto(BASE + '/web/login?db=' + DB)
    pg.fill('input[name=login]', 'admin')
    pg.fill('input[name=password]', 'admin')
    pg.click('button[type=submit]')
    pg.wait_for_selector('.o_main_navbar')
    pg.goto(BASE + '/web#action=' + ACTION)
    pause(2000)
    # scripted flow: pg.tap(sel); pg.wait_for_selector(<done marker>, timeout=60000); close_toasts()
    # Odoo 12 confirm dialog: pg.tap('.modal-footer .btn-primary')

    path = pg.video.path()
    ctx.close()
    b.close()
    shutil.move(path, OUT)
    print('VIDEO', OUT)
