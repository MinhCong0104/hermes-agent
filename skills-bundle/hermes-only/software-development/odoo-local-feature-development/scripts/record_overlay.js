// Lớp phủ cho video hướng dẫn (Playwright ctx.add_init_script): phụ đề, nhãn bước, nhãn DEMO, con trỏ giả,
// và mã số câu 6-bit ở mép dưới-trái để mux_audio.py đặt giọng đọc đúng khung hình.
// API: window.__capSet(html, step?), window.__curTo(x, y, ping?), window.__ping(); class .__hl = viền đỏ.
(() => {
  if (window.__ov) return; window.__ov = 1;
  const css = document.createElement('style');
  css.textContent = `
   #__cap{position:fixed;left:50%;bottom:28px;transform:translateX(-50%);max-width:1150px;z-index:2147483647;
     background:rgba(20,20,35,.9);color:#fff;font:600 22px/1.45 "Segoe UI",Roboto,"Noto Sans",sans-serif;
     padding:14px 26px;border-radius:12px;box-shadow:0 6px 24px rgba(0,0,0,.35);pointer-events:none;
     transition:opacity .3s;text-align:center}
   #__cap b{color:#ffd166}
   #__step{position:fixed;top:60px;right:18px;z-index:2147483647;background:#7c7bad;color:#fff;
     font:700 15px "Segoe UI",Roboto,sans-serif;padding:6px 14px;border-radius:20px;pointer-events:none}
   #__tag{position:fixed;bottom:6px;right:10px;z-index:2147483647;background:#fff3cd;color:#856404;
     font:600 12px "Segoe UI",Roboto,sans-serif;padding:3px 10px;border-radius:6px;border:1px solid #ffe08a;pointer-events:none}
   #__cur{position:fixed;width:26px;height:26px;margin:-13px 0 0 -13px;border-radius:50%;z-index:2147483647;
     background:rgba(255,80,80,.35);border:3px solid #ff5050;pointer-events:none;left:-50px;top:-50px;
     transition:left .7s ease,top .7s ease}
   #__cur.ping{animation:__p .45s}
   @keyframes __p{0%{transform:scale(1)}50%{transform:scale(1.9);background:rgba(255,80,80,.6)}100%{transform:scale(1)}}
   .__hl{outline:3px solid #ff5050 !important;outline-offset:3px;transition:outline .2s}`;
  const add = () => {
    document.head.appendChild(css);
    for (const id of ['__cap', '__step', '__tag', '__cur']) {
      const d = document.createElement('div'); d.id = id; document.body.appendChild(d);
    }
    document.getElementById('__cap').style.opacity = 0;
    document.getElementById('__step').style.display = 'none';
    document.getElementById('__tag').textContent = 'DỮ LIỆU DEMO';
  };
  document.readyState === 'loading' ? document.addEventListener('DOMContentLoaded', add) : add();
  window.__capN = 0;
  window.__capSet = (html, step) => {
    const c = document.getElementById('__cap'), s = document.getElementById('__step');
    c.innerHTML = html; c.style.opacity = html ? 1 : 0;
    if (step) { s.textContent = step; s.style.display = ''; }
    window.__capN += 1;
    let m = document.getElementById('__mark');
    if (!m) {
      m = document.createElement('div'); m.id = '__mark';
      m.style.cssText = 'position:fixed;left:0;bottom:0;height:4px;width:60px;z-index:2147483647;display:flex;pointer-events:none';
      for (let i = 0; i < 6; i++) { const b = document.createElement('i'); b.style.cssText = 'width:10px;height:4px;display:block'; m.appendChild(b); }
      document.body.appendChild(m);
    }
    [...m.children].forEach((b, i) => { b.style.background = (window.__capN >> i) & 1 ? '#fff' : '#000'; });
  };
  window.__curTo = (x, y, ping) => {
    const c = document.getElementById('__cur'); c.style.left = x + 'px'; c.style.top = y + 'px';
    if (ping) window.__ping();
  };
  window.__ping = () => {
    const c = document.getElementById('__cur'); c.classList.remove('ping'); void c.offsetWidth; c.classList.add('ping');
  };
})();
