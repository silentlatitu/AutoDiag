/* ============================================================
   AutoDiag 指挥中心 · 公共脚本
   轮询 / 格式化 / Canvas 绘图 / 自动滚动 / 跑马灯
   ============================================================ */

const CC = (function () {
  'use strict';

  const state = { snap: null, lastOk: 0, polling: false, fail: 0 };
  const handlers = [];

  /* ---------------- 格式化 ---------------- */
  function n(v, d) {
    if (v === null || v === undefined || v === '') return '—';
    const x = Number(v);
    if (isNaN(x)) return String(v);
    return x.toFixed(d === undefined ? 1 : d);
  }
  function n0(v) { return n(v, 0); }
  function gb(v, d) {
    if (v === null || v === undefined) return '—';
    return n(v, d === undefined ? 1 : d);
  }
  function bytes(b) {
    if (!b || b < 0) return '0 B';
    const u = ['B', 'KB', 'MB', 'GB', 'TB'];
    let i = 0, v = Number(b);
    while (v >= 1024 && i < u.length - 1) { v /= 1024; i++; }
    return (i >= 3 ? v.toFixed(2) : v.toFixed(1)) + ' ' + u[i];
  }
  function rate(kbps) {
    if (kbps === null || kbps === undefined) return '0 B/s';
    const v = Number(kbps);
    if (v >= 1024) return (v / 1024).toFixed(2) + ' MB/s';
    if (v >= 1) return v.toFixed(0) + ' KB/s';
    return (v * 1024).toFixed(0) + ' B/s';
  }
  function esc(s) {
    if (s === null || s === undefined) return '';
    return String(s).replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  }
  function pad(x) { return String(x).padStart(2, '0'); }
  function timeStr(d) {
    d = d || new Date();
    return pad(d.getHours()) + ':' + pad(d.getMinutes()) + ':' + pad(d.getSeconds());
  }
  function dateStr(d) {
    d = d || new Date();
    return d.getFullYear() + '-' + pad(d.getMonth() + 1) + '-' + pad(d.getDate());
  }

  /* ---------------- 颜色 ---------------- */
  function levelColor(pct, w1, w2) {
    w1 = w1 === undefined ? 70 : w1;
    w2 = w2 === undefined ? 88 : w2;
    if (pct >= w2) return 'r';
    if (pct >= w1) return 'o';
    if (pct >= w1 * 0.55) return 'y';
    return 'g';
  }
  function clr(k) {
    const m = { g: '#00ff9d', y: '#ffd93d', o: '#ff9f43', r: '#ff4757', c: '#00e5ff', b: '#3b82f6', p: '#b388ff', d: '#5d7b96' };
    return m[k] || m.c;
  }
  function rgba(k, a) {
    const m = {
      g: '0,255,157', y: '255,217,61', o: '255,159,67', r: '255,71,87',
      c: '0,229,255', b: '59,130,246', p: '179,136,255', d: '93,123,150', k: '255,107,157'
    };
    return 'rgba(' + (m[k] || m.c) + ',' + a + ')';
  }

  /* ---------------- 环形仪表 ---------------- */
  function makeRing(size, stroke, label) {
    const r = (size - stroke) / 2;
    const c = 2 * Math.PI * r;
    return '<div class="ring-wrap" style="width:' + size + 'px;height:' + size + 'px">' +
      '<svg width="' + size + '" height="' + size + '" style="transform:rotate(-90deg)">' +
        '<circle cx="' + size / 2 + '" cy="' + size / 2 + '" r="' + r + '" fill="none" stroke="#16304a" stroke-width="' + stroke + '"/>' +
        '<circle class="rf" cx="' + size / 2 + '" cy="' + size / 2 + '" r="' + r + '" fill="none" stroke="#00e5ff" stroke-width="' + stroke + '"' +
          ' stroke-linecap="round" stroke-dasharray="' + c.toFixed(2) + '" stroke-dashoffset="' + c.toFixed(2) + '"' +
          ' style="transition:stroke-dashoffset .55s cubic-bezier(.4,0,.2,1),stroke .3s;filter:drop-shadow(0 0 6px rgba(0,229,255,.6))"/>' +
      '</svg>' +
      '<div class="ring-txt"><b>0<small>%</small></b><span>' + esc(label) + '</span></div>' +
      '</div>';
  }

  function setRing(el, pct, color) {
    if (!el) return;
    pct = Math.max(0, Math.min(100, Number(pct) || 0));
    const fg = el.querySelector('.rf');
    const b = el.querySelector('.ring-txt b');
    if (fg) {
      const r = Number(fg.getAttribute('r'));
      const c = 2 * Math.PI * r;
      fg.setAttribute('stroke-dashoffset', (c * (1 - pct / 100)).toFixed(2));
      fg.setAttribute('stroke', clr(color || 'c'));
      fg.style.filter = 'drop-shadow(0 0 6px ' + rgba(color || 'c', .65) + ')';
    }
    if (b) {
      b.innerHTML = Math.round(pct) + '<small>%</small>';
      b.style.color = pct > 70 ? clr(color || 'c') : '#fff';
    }
  }

  /* ---------------- 折线图 ---------------- */
  function drawLine(canvas, series, opts) {
    if (!canvas || !canvas.getContext) return;
    opts = opts || {};
    const dpr = window.devicePixelRatio || 1;
    const w = canvas.clientWidth || 300;
    const h = canvas.clientHeight || 100;
    if (canvas.width !== Math.round(w * dpr) || canvas.height !== Math.round(h * dpr)) {
      canvas.width = Math.round(w * dpr);
      canvas.height = Math.round(h * dpr);
    }
    const ctx = canvas.getContext('2d');
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    ctx.clearRect(0, 0, w, h);

    const padT = 4, padB = 2, padL = 0, padR = 0;
    const cw = w - padL - padR, ch = h - padT - padB;

    // 网格
    ctx.strokeStyle = 'rgba(22,48,74,.7)';
    ctx.lineWidth = 1;
    for (let i = 0; i <= 3; i++) {
      const y = padT + (ch / 3) * i;
      ctx.beginPath(); ctx.moveTo(padL, y + .5); ctx.lineTo(padL + cw, y + .5); ctx.stroke();
    }

    let minLen = null;
    series.forEach(s => {
      const L = (s.data || []).length;
      if (minLen === null || L < minLen) minLen = L;
    });
    minLen = minLen || 0;

    if (minLen < 2) {
      ctx.fillStyle = 'rgba(93,123,150,.5)';
      ctx.font = '12px monospace';
      ctx.textAlign = 'center';
      ctx.fillText('COLLECTING…', w / 2, h / 2);
      return;
    }

    let maxV = opts.max || 0;
    if (!maxV) {
      series.forEach(s => (s.data || []).forEach(v => { const x = Number(v); if (x > maxV) maxV = x; }));
      maxV = maxV > 0 ? maxV * 1.2 : 10;
    }

    series.forEach(s => {
      const data = (s.data || []).slice(-minLen).map(Number);
      const col = s.color || 'c';

      // 填充
      if (opts.fill !== false) {
        ctx.beginPath();
        for (let i = 0; i < data.length; i++) {
          const x = padL + (cw * i) / (data.length - 1);
          const y = padT + ch - (ch * Math.min(data[i], maxV)) / maxV;
          i === 0 ? ctx.moveTo(x, y) : ctx.lineTo(x, y);
        }
        ctx.lineTo(padL + cw, padT + ch);
        ctx.lineTo(padL, padT + ch);
        ctx.closePath();
        const g = ctx.createLinearGradient(0, padT, 0, padT + ch);
        g.addColorStop(0, rgba(col, .38));
        g.addColorStop(1, rgba(col, 0));
        ctx.fillStyle = g;
        ctx.fill();
      }

      // 线
      ctx.beginPath();
      for (let i = 0; i < data.length; i++) {
        const x = padL + (cw * i) / (data.length - 1);
        const y = padT + ch - (ch * Math.min(data[i], maxV)) / maxV;
        i === 0 ? ctx.moveTo(x, y) : ctx.lineTo(x, y);
      }
      ctx.strokeStyle = clr(col);
      ctx.lineWidth = 1.8;
      ctx.lineJoin = 'round';
      ctx.shadowColor = rgba(col, .8);
      ctx.shadowBlur = 6;
      ctx.stroke();
      ctx.shadowBlur = 0;

      // 末端点
      const lx = padL + cw;
      const ly = padT + ch - (ch * Math.min(data[data.length - 1], maxV)) / maxV;
      ctx.beginPath();
      ctx.arc(lx - 1, ly, 3, 0, Math.PI * 2);
      ctx.fillStyle = clr(col);
      ctx.shadowColor = rgba(col, 1);
      ctx.shadowBlur = 8;
      ctx.fill();
      ctx.shadowBlur = 0;
    });
  }

  /* ---------------- 柱状 ---------------- */
  function drawStrip(el, values, maxV) {
    if (!el) return;
    maxV = maxV || 100;
    el.innerHTML = '';
    values.forEach(v => {
      const s = document.createElement('span');
      const p = Math.max(3, Math.min(100, (v / maxV) * 100));
      s.style.height = p + '%';
      const lv = levelColor(p, 70, 88);
      s.style.background = 'linear-gradient(180deg,' + clr(lv === 'g' ? 'g' : lv === 'y' ? 'y' : lv === 'o' ? 'o' : 'r') + ',' + rgba(lv, .25) + ')';
      s.style.boxShadow = '0 0 5px ' + rgba(lv, .5);
      el.appendChild(s);
    });
  }

  /* ---------------- 自动滚动列表 ---------------- */
  function autoScroll(container, speed) {
    if (!container) return null;
    speed = speed || 0.35;
    let y = 0, paused = false, raf = null;
    const inner = container.querySelector('.autoscroll-inner') || container.firstElementChild;
    if (!inner) return null;

    container.parentElement.addEventListener('mouseenter', () => { paused = true; });
    container.parentElement.addEventListener('mouseleave', () => { paused = false; });

    function step() {
      const maxY = inner.scrollHeight - container.clientHeight;
      if (maxY > 4 && !paused) {
        y += speed;
        if (y >= maxY) { y = 0; }
        inner.style.transform = 'translateY(' + (-y) + 'px)';
      }
      raf = requestAnimationFrame(step);
    }
    if (raf) cancelAnimationFrame(raf);
    raf = requestAnimationFrame(step);
    return { reset() { y = 0; } };
  }

  /* ---------------- 跑马灯 ---------------- */
  function ticker(el, items, speed) {
    if (!el) return;
    speed = speed || 90;
    if (!items || !items.length) {
      el.innerHTML = '<span class="c-dim">NO ALERTS · 系统运行正常</span>';
      el.classList.remove('run');
      return;
    }
    const frag = items.map(t => '<span><span style="color:var(--red)">◆</span> ' + esc(t) + '</span>').join('<span class="sep">|</span>');
    el.innerHTML = frag + '<span class="sep">|</span>' + frag;
    const totalChars = el.textContent.length;
    const dur = Math.max(18, Math.min(90, totalChars * 0.22));
    el.style.animation = 'none';
    void el.offsetWidth;
    el.style.animation = 'ticker-run ' + dur + 's linear infinite';
    el.classList.add('run');
  }

  /* ---------------- 轮询 ---------------- */
  function poll() {
    if (state.polling) return;
    state.polling = true;
    fetch('/api/snapshot', { cache: 'no-store' })
      .then(r => { if (!r.ok) throw new Error(r.status); return r.json(); })
      .then(d => {
        state.snap = d;
        state.lastOk = Date.now();
        state.fail = 0;
        handlers.forEach(fn => { try { fn(d); } catch (e) { console.error(e); } });
        setLive(true);
      })
      .catch(() => { state.fail++; setLive(false); })
      .finally(() => { state.polling = false; });
  }

  function setLive(ok) {
    const el = document.getElementById('live');
    if (!el) return;
    const age = state.lastOk ? ((Date.now() - state.lastOk) / 1000) : 99;
    if (ok || age < 12) {
      el.className = 'live';
      el.innerHTML = '<i></i>LIVE · ' + (state.snap ? (state.snap.collectMs || 0) + 'ms' : '—');
    } else {
      el.className = 'live bad';
      el.innerHTML = '<i></i>LINK LOST';
    }
  }

  function onUpdate(fn) {
    handlers.push(fn);
    if (state.snap) { try { fn(state.snap); } catch (e) { console.error(e); } }
  }

  function start(ms) {
    poll();
    setInterval(poll, ms || 1500);
    setInterval(() => setLive(true), 1000);
  }

  /* ---------------- 时钟 ---------------- */
  function clock() {
    const c = document.getElementById('clk');
    const d = document.getElementById('dt');
    if (!c) return;
    const tick = () => {
      const now = new Date();
      c.textContent = timeStr(now);
      if (d) d.textContent = dateStr(now);
    };
    tick();
    setInterval(tick, 1000);
  }

  /* ---------------- 导航 ---------------- */
  function markNav() {
    const here = (location.pathname.split('/').pop() || 'index.html').toLowerCase();
    document.querySelectorAll('.nav a').forEach(a => {
      if ((a.getAttribute('href') || '').toLowerCase() === here) a.classList.add('active');
    });
  }

  /* ---------------- 动作 ---------------- */
  function action(name, btn) {
    const old = btn ? btn.innerHTML : '';
    if (btn) { btn.disabled = true; btn.innerHTML = '…'; }
    fetch('/api/action/' + name, { cache: 'no-store' })
      .then(r => r.json())
      .then(j => {
        toast(j.message || 'DONE');
        if (btn) { btn.innerHTML = old; btn.disabled = false; }
      })
      .catch(() => {
        toast('FAILED', true);
        if (btn) { btn.innerHTML = old; btn.disabled = false; }
      });
  }

  function toast(msg, err) {
    let box = document.getElementById('toastBox');
    if (!box) {
      box = document.createElement('div');
      box.id = 'toastBox';
      box.style.cssText = 'position:fixed;right:24px;bottom:24px;display:flex;flex-direction:column;gap:8px;z-index:999;font-family:inherit';
      document.body.appendChild(box);
    }
    const t = document.createElement('div');
    t.style.cssText = 'padding:11px 18px;font-size:13.5px;letter-spacing:.5px;backdrop-filter:blur(10px);border-left:3px solid ' +
      (err ? '#ff4757' : '#00e5ff') + ';background:' + (err ? 'rgba(40,10,14,.95)' : 'rgba(6,20,28,.95)') +
      ';color:' + (err ? '#ff4757' : '#d8ecff') + ';box-shadow:0 8px 30px rgba(0,0,0,.7)';
    t.textContent = msg;
    box.appendChild(t);
    setTimeout(() => { t.style.opacity = '0'; t.style.transition = 'opacity .4s'; }, 2400);
    setTimeout(() => t.remove(), 2900);
  }

  return {
    state, onUpdate, start, poll,
    n, n0, gb, bytes, rate, esc, timeStr, dateStr,
    levelColor, clr, rgba,
    makeRing, setRing, drawLine, drawStrip,
    autoScroll, ticker, clock, markNav, action, toast
  };
})();

document.addEventListener('DOMContentLoaded', () => {
  CC.markNav();
  CC.clock();
  CC.start(1500);
  // 让所有 canvas 在窗口尺寸变化后重绘
  let rt = null;
  window.addEventListener('resize', () => {
    clearTimeout(rt);
    rt = setTimeout(() => {
      if (CC.state.snap) {
        CC.state.snap.__redraw = true;
        document.querySelectorAll('canvas.mc').forEach(c => {
          c.dispatchEvent(new Event('cc-redraw'));
        });
      }
    }, 220);
  });
});
