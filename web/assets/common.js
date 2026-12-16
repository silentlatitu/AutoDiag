/* ============================================================
   AutoDiag 管理大屏 · 公共脚本
   轮询 /api/snapshot, 派发更新事件; 提供画图 / 格式化工具
   ============================================================ */

const DS = (function () {
  'use strict';

  const state = {
    snap: null,
    lastOk: 0,
    polling: false,
    interval: 1500,
    failCount: 0
  };

  const handlers = [];

  /* ---------- 格式化 ---------- */
  function fmtBytes(bytes) {
    if (!bytes || bytes < 0) return '0 B';
    const u = ['B', 'KB', 'MB', 'GB', 'TB'];
    let i = 0, v = bytes;
    while (v >= 1024 && i < u.length - 1) { v /= 1024; i++; }
    return v.toFixed(i >= 3 ? 2 : 1) + ' ' + u[i];
  }

  function fmtRate(kbps) {
    if (!kbps || kbps <= 0) return '0 KB/s';
    if (kbps >= 1024) return (kbps / 1024).toFixed(2) + ' MB/s';
    return kbps.toFixed(1) + ' KB/s';
  }

  function fmtNum(v, digits) {
    if (v === null || v === undefined || v === '') return '-';
    const n = Number(v);
    if (isNaN(n)) return String(v);
    return n.toFixed(digits === undefined ? 1 : digits);
  }

  function esc(s) {
    if (s === null || s === undefined) return '';
    return String(s).replace(/[&<>"']/g, c => ({
      '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;'
    }[c]));
  }

  /* ---------- 颜色 ---------- */
  function pctColor(pct, warnAt, badAt) {
    warnAt = warnAt === undefined ? 70 : warnAt;
    badAt = badAt === undefined ? 88 : badAt;
    if (pct >= badAt) return 'red';
    if (pct >= warnAt) return 'orange';
    if (pct >= warnAt * 0.6) return 'yellow';
    return 'green';
  }

  function colorVar(name) {
    return getComputedStyle(document.documentElement).getPropertyValue('--' + name).trim();
  }

  /* ---------- 环形仪表 ---------- */
  function setRing(el, pct, label, subText) {
    if (!el) return;
    pct = Math.max(0, Math.min(100, Number(pct) || 0));
    const svg = el.querySelector('svg');
    const fg = el.querySelector('.ring-fg');
    const txt = el.querySelector('.ring-txt b');
    const sub = el.querySelector('.ring-txt span');
    if (fg && svg) {
      const r = Number(fg.getAttribute('r'));
      const c = 2 * Math.PI * r;
      fg.setAttribute('stroke-dasharray', c.toFixed(2));
      fg.setAttribute('stroke-dashoffset', (c * (1 - pct / 100)).toFixed(2));
      const col = pctColor(pct);
      fg.setAttribute('stroke', colorVar(col === 'green' ? 'green' : col === 'yellow' ? 'yellow' : col === 'orange' ? 'orange' : 'red'));
    }
    if (txt) txt.innerHTML = Math.round(pct) + '<small>%</small>';
    if (sub && subText !== undefined) sub.textContent = subText;
    if (label && svg && svg.dataset.label) { /* 保留 */ }
  }

  function makeRing(size, stroke, label) {
    const r = (size - stroke) / 2;
    const c = 2 * Math.PI * r;
    const html = `
      <div class="ring" style="width:${size}px;height:${size}px">
        <svg width="${size}" height="${size}">
          <circle class="ring-bg" cx="${size/2}" cy="${size/2}" r="${r}" fill="none" stroke-width="${stroke}"/>
          <circle class="ring-fg" cx="${size/2}" cy="${size/2}" r="${r}" fill="none" stroke-width="${stroke}"
                  stroke-dasharray="${c.toFixed(2)}" stroke-dashoffset="${c.toFixed(2)}"/>
        </svg>
        <div class="ring-txt"><b>0<small>%</small></b><span>${esc(label || '')}</span></div>
      </div>`;
    return html;
  }

  /* ---------- 折线图 ---------- */
  function drawLine(canvas, series, opts) {
    if (!canvas || !canvas.getContext) return;
    opts = opts || {};
    const dpr = window.devicePixelRatio || 1;
    const w = canvas.clientWidth || 300;
    const h = canvas.clientHeight || 120;
    if (canvas.width !== Math.round(w * dpr) || canvas.height !== Math.round(h * dpr)) {
      canvas.width = Math.round(w * dpr);
      canvas.height = Math.round(h * dpr);
    }
    const ctx = canvas.getContext('2d');
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    ctx.clearRect(0, 0, w, h);

    const padL = opts.padL === undefined ? 2 : opts.padL;
    const padR = 2, padT = 6, padB = 4;
    const cw = w - padL - padR;
    const ch = h - padT - padB;

    // 网格
    ctx.strokeStyle = 'rgba(42,58,82,.5)';
    ctx.lineWidth = 1;
    for (let g = 0; g <= 4; g++) {
      const y = padT + (ch / 4) * g;
      ctx.beginPath();
      ctx.moveTo(padL, y + .5);
      ctx.lineTo(padL + cw, y + .5);
      ctx.stroke();
    }

    // 计算范围
    let maxV = opts.max || 0;
    if (!maxV) {
      series.forEach(s => (s.data || []).forEach(v => { if (v > maxV) maxV = v; }));
      maxV = maxV > 0 ? maxV * 1.15 : 10;
    }

    const minLen = series.reduce((m, s) => {
      const n = (s.data || []).length;
      return (m === null || n < m) ? n : m;
    }, null) || 0;
    if (minLen < 2) {
      ctx.fillStyle = 'rgba(111,129,153,.55)';
      ctx.font = '12px monospace';
      ctx.textAlign = 'center';
      ctx.fillText('正在采集数据…', w / 2, h / 2);
      return;
    }

    series.forEach(s => {
      const data = (s.data || []).slice(-minLen);
      const color = colorVar(s.color || 'cyan');
      const fill = s.fill !== false;
      ctx.beginPath();
      for (let i = 0; i < data.length; i++) {
        const x = padL + (cw * i) / (data.length - 1);
        const y = padT + ch - (ch * Math.min(data[i], maxV)) / maxV;
        if (i === 0) ctx.moveTo(x, y);
        else ctx.lineTo(x, y);
      }
      if (fill) {
        const grad = ctx.createLinearGradient(0, padT, 0, padT + ch);
        grad.addColorStop(0, color.replace(')', ', .28)').replace('rgb', 'rgba'));
        grad.addColorStop(1, color.replace(')', ', 0)').replace('rgb', 'rgba'));
        ctx.lineTo(padL + cw, padT + ch);
        ctx.lineTo(padL, padT + ch);
        ctx.closePath();
        // 用 hex + alpha 更稳
        ctx.fillStyle = hexA(s.color || 'cyan', .16);
        ctx.fill();
        // 重新描线
        ctx.beginPath();
        for (let i = 0; i < data.length; i++) {
          const x = padL + (cw * i) / (data.length - 1);
          const y = padT + ch - (ch * Math.min(data[i], maxV)) / maxV;
          if (i === 0) ctx.moveTo(x, y);
          else ctx.lineTo(x, y);
        }
      }
      ctx.strokeStyle = hexA(s.color || 'cyan', 1);
      ctx.lineWidth = 1.6;
      ctx.lineJoin = 'round';
      ctx.stroke();

      // 末端点
      const lastX = padL + cw;
      const lastY = padT + ch - (ch * Math.min(data[data.length - 1], maxV)) / maxV;
      ctx.beginPath();
      ctx.arc(lastX, lastY, 2.6, 0, Math.PI * 2);
      ctx.fillStyle = hexA(s.color || 'cyan', 1);
      ctx.fill();
    });

    // Y 轴最大值标注
    ctx.fillStyle = 'rgba(111,129,153,.7)';
    ctx.font = '10px monospace';
    ctx.textAlign = 'right';
    ctx.fillText(opts.unit ? Math.round(maxV) + opts.unit : Math.round(maxV), w - padR, padT + 8);
  }

  function hexA(name, alpha) {
    const map = {
      cyan: '34,211,238', blue: '59,130,246', green: '52,211,153',
      yellow: '251,191,36', orange: '251,146,60', red: '248,113,113',
      purple: '167,139,250', pink: '244,114,182'
    };
    const rgb = map[name] || map.cyan;
    return 'rgba(' + rgb + ',' + alpha + ')';
  }

  /* ---------- 柱状（CPU 核心 / 磁盘） ---------- */
  function drawBars(el, values, maxV) {
    if (!el) return;
    maxV = maxV || 100;
    el.innerHTML = '';
    values.forEach(v => {
      const s = document.createElement('span');
      const p = Math.max(2, Math.min(100, (v / maxV) * 100));
      s.style.height = p + '%';
      const col = pctColor(p);
      s.style.background = 'linear-gradient(180deg,' + hexA(col === 'green' ? 'green' : col, 1) + ',' + hexA(col === 'green' ? 'cyan' : col, .6) + ')';
      el.appendChild(s);
    });
  }

  /* ---------- 轮询 ---------- */
  function poll() {
    if (state.polling) return;
    state.polling = true;
    fetch('/api/snapshot', { cache: 'no-store' })
      .then(r => {
        if (!r.ok) throw new Error('HTTP ' + r.status);
        return r.json();
      })
      .then(data => {
        state.snap = data;
        state.lastOk = Date.now();
        state.failCount = 0;
        handlers.forEach(fn => {
          try { fn(data); } catch (e) { console.error(e); }
        });
        updateLiveTag(true);
      })
      .catch(() => {
        state.failCount++;
        updateLiveTag(false);
      })
      .finally(() => { state.polling = false; });
  }

  function updateLiveTag(ok) {
    const tag = document.getElementById('liveTag');
    if (!tag) return;
    const age = state.lastOk ? Math.round((Date.now() - state.lastOk) / 1000) : -1;
    if (ok || (age >= 0 && age < 10)) {
      tag.className = 'live-tag';
      tag.innerHTML = '<i></i>实时 · ' + (age >= 0 ? age + 's 前' : '连接中');
    } else {
      tag.className = 'live-tag stale';
      tag.innerHTML = '<i></i>已断开 · 重试中';
    }
  }

  function onUpdate(fn) {
    handlers.push(fn);
    if (state.snap) { try { fn(state.snap); } catch (e) { console.error(e); } }
  }

  function start(ms) {
    if (ms) state.interval = ms;
    poll();
    setInterval(poll, state.interval);
    setInterval(() => updateLiveTag(true), 1000);
  }

  /* ---------- 顶栏时钟 ---------- */
  function startClock() {
    const el = document.getElementById('clock');
    if (!el) return;
    const tick = () => {
      const d = new Date();
      const p = n => String(n).padStart(2, '0');
      el.textContent = d.getFullYear() + '-' + p(d.getMonth() + 1) + '-' + p(d.getDate()) +
        ' ' + p(d.getHours()) + ':' + p(d.getMinutes()) + ':' + p(d.getSeconds());
    };
    tick();
    setInterval(tick, 1000);
  }

  /* ---------- 导航高亮 ---------- */
  function markNav() {
    const here = (location.pathname.split('/').pop() || 'index.html').toLowerCase();
    document.querySelectorAll('.nav a').forEach(a => {
      const href = (a.getAttribute('href') || '').toLowerCase();
      if (href === here) a.classList.add('active');
    });
  }

  /* ---------- 动作 ---------- */
  function action(name, btn) {
    const old = btn ? btn.textContent : '';
    if (btn) { btn.disabled = true; btn.textContent = '执行中…'; }
    fetch('/api/action/' + name, { cache: 'no-store' })
      .then(r => r.json())
      .then(j => {
        toast(j.message || '完成');
        if (btn) { btn.textContent = old; btn.disabled = false; }
      })
      .catch(() => {
        toast('操作失败', true);
        if (btn) { btn.textContent = old; btn.disabled = false; }
      });
  }

  function toast(msg, isErr) {
    let box = document.getElementById('toastBox');
    if (!box) {
      box = document.createElement('div');
      box.id = 'toastBox';
      box.style.cssText = 'position:fixed;right:20px;bottom:20px;display:flex;flex-direction:column;gap:8px;z-index:200';
      document.body.appendChild(box);
    }
    const t = document.createElement('div');
    t.style.cssText = 'padding:10px 16px;border-radius:9px;font-size:12.5px;backdrop-filter:blur(8px);' +
      'border:1px solid ' + (isErr ? 'rgba(248,113,113,.45)' : 'rgba(34,211,238,.4)') + ';' +
      'background:' + (isErr ? 'rgba(60,20,24,.92)' : 'rgba(12,30,40,.92)') + ';' +
      'color:' + (isErr ? '#f87171' : '#dbe6f5') + ';box-shadow:0 6px 24px rgba(0,0,0,.5)';
    t.textContent = msg;
    box.appendChild(t);
    setTimeout(() => { t.style.opacity = '0'; t.style.transition = 'opacity .4s'; }, 2600);
    setTimeout(() => t.remove(), 3100);
  }

  return {
    state, onUpdate, start, poll,
    fmtBytes, fmtRate, fmtNum, esc, pctColor, colorVar, hexA,
    setRing, makeRing, drawLine, drawBars,
    startClock, markNav, action, toast
  };
})();

document.addEventListener('DOMContentLoaded', () => {
  DS.markNav();
  DS.startClock();
  DS.start(1500);
});
