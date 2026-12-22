'use strict';
const text = JSON.parse(document.getElementById('text').textContent);
const $ = (s, root = document) => root.querySelector(s);
const $$ = (s, root = document) => [...root.querySelectorAll(s)];
const calm = matchMedia('(prefers-reduced-motion: reduce)');

$('[data-lang]').addEventListener('click', (e) => {
  try { localStorage.setItem('lang', e.currentTarget.dataset.lang); } catch {}
});

/* Tabs. Without scripts every panel stays visible. */
for (const root of $$('[data-tabs]')) {
  const list = $('[role=tablist]', root), tabs = $$('[role=tab]', list);
  const pick = (tab, focus) => {
    for (const t of tabs) {
      const on = t === tab;
      t.setAttribute('aria-selected', on);
      t.tabIndex = on ? 0 : -1;
      document.getElementById(t.getAttribute('aria-controls')).hidden = !on;
    }
    if (focus) tab.focus();
  };
  list.hidden = false;
  pick(tabs[0]);
  list.addEventListener('click', (e) => { const t = e.target.closest('[role=tab]'); if (t) pick(t); });
  list.addEventListener('keydown', (e) => {
    const i = tabs.indexOf(document.activeElement);
    const to = { ArrowRight: i + 1, ArrowDown: i + 1, ArrowLeft: i - 1, ArrowUp: i - 1, Home: 0, End: tabs.length - 1 }[e.key];
    if (to === undefined || i < 0) return;
    e.preventDefault();
    pick(tabs[(to + tabs.length) % tabs.length], true);
  });
}

for (const button of $$('[data-copy]')) {
  const label = button.textContent, code = button.previousElementSibling;
  let timer;
  button.addEventListener('click', async () => {
    try { await navigator.clipboard.writeText(code.textContent); button.textContent = text.copied; }
    catch { getSelection().selectAllChildren(code); button.textContent = text.failed; }
    clearTimeout(timer);
    timer = setTimeout(() => { button.textContent = label; }, 2000);
  });
}

/* Pile names get room when they reach the middle of the screen. */
const seen = new IntersectionObserver((items) => {
  for (const i of items) if (i.isIntersecting) { i.target.classList.add('open'); seen.unobserve(i.target); }
}, { rootMargin: '-22% 0px' });
$$('.band').forEach((b) => seen.observe(b));

/* What AI sees. Follows sanitizePath and isBlocked in PrivacySanitizer.swift. */
const blocked = ['Documents', 'Desktop', 'Downloads', 'Pictures', 'Movies', 'Music', '.ssh', '.gnupg', '.aws', '.kube', '.docker/config.json',
  'Library/Keychains', 'Library/Mail', 'Library/Messages', 'Library/Cookies', 'Library/Safari', 'Library/Passwords', 'Library/Application Support/MobileSync'];
const verbatim = ['~/Library/Caches/', '~/Library/Application Support/', '~/Library/Developer/', '~/Library/Arduino15/', '~/Library/Containers/',
  '~/Library/Group Containers/', '~/.cache/', '/opt/', '/usr/local/'];
const known = new Set(['Library', 'Caches', 'Application Support', 'Developer', 'Containers', 'Group Containers', 'Arduino15', 'opt', 'usr', 'local', '.cache',
  'Cache', 'cache', 'Code Cache', 'GPUCache', 'DerivedData', 'Xcode', 'Logs', 'logs', 'tmp', 'Temp', 'build', '.build', 'target', 'node_modules', '.git', '.venv',
  'Pods', '.gradle', '.npm', '.cargo', 'pip', 'dist', 'vendor', '.next', 'src', 'data', 'Database', 'Backups', 'Backup', 'MobileSync', 'Docker', '.docker',
  'vm_bundles', 'VMs', 'models', 'blobs', 'snapshots', 'Ollama', '.ollama', 'huggingface', 'Claude', 'Chrome', 'Firefox', 'Safari', 'Profiles', 'Local Storage', 'IndexedDB']);
const hide = (s) => {
  if (!s || s === '~' || known.has(s)) return s;
  if (s.includes('@') && s.includes('.') && !s.startsWith('@')) return '<EMAIL>';
  if (/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(s)) return '<UUID>';
  if (/^[0-9a-f_-]{32,}$/i.test(s)) return '<TOKEN>';
  return '<REDACTED>';
};
function sanitize(raw) {
  const path = raw.replace(/^\/Users\/[^/]+/, '~');
  if (path.split('/').includes('..')) return null;
  const low = path.replace(/\/+/g, '/').toLowerCase();
  if (blocked.some((b) => low === `~/${b}`.toLowerCase() || low.startsWith(`~/${b}/`.toLowerCase()))) return null;
  if (verbatim.some((v) => path.startsWith(v))) return path.split('/').map(hide).join('/');
  const parts = path.split('/').filter(Boolean);
  if (parts.length < 2) return '<USER_DIR>';
  const leaf = parts.at(-1);
  if (parts.length === 2 && parts[0] === '~') return leaf.startsWith('.') ? `~/${hide(leaf)}` : `~/<USER_DIR>/${hide(leaf)}`;
  return `<PROJECT_DIR>/${hide(leaf)}`;
}
const field = $('#path'), out = $('[data-out]');
function inspect() {
  const raw = field.value.trim(), result = raw && sanitize(raw);
  out.className = raw ? (result === null ? 'blocked' : '') : 'empty';
  const line = document.createElement('span');
  if (!raw || result === null) line.textContent = raw ? text.blocked : text.empty;
  else for (const part of result.split(/(<[A-Z_]+>)/)) {
    if (!part) continue;
    if (/^<[A-Z_]+>$/.test(part)) { const m = document.createElement('mark'); m.textContent = part; line.append(m); }
    // A long path may wrap after a slash.
    else for (const bit of part.split(/(?<=\/)/)) line.append(bit, document.createElement('wbr'));
  }
  out.replaceChildren(line);
}
field.addEventListener('input', inspect);
$('.samples').addEventListener('click', (e) => { const b = e.target.closest('[data-sample]'); if (b) { field.value = b.dataset.sample; inspect(); } });
inspect();

/* Hero: a disk full of files. Block area matches file size. */
(function hero() {
  const t = text.demo, root = $('.hero'), pile = $('.pile'), title = $('h1'), words = $$('span', title);
  const button = $('[data-demo]'), say = $('[data-say]'), free = $('[data-free]'), bar = $('.gauge-bar');
  const M = window.Matter;
  const START = 8, sum = (list) => list.reduce((n, f) => n + f.gb, 0);
  const files = t.files.map(([name, gb, group]) => ({ name, gb, group }));
  const total = sum(files) + START;
  const safe = files.filter((f) => f.group === 'safe');
  let engine, walls = [], frame = 0, last = 0, grip = null, onScreen = true, timers = [], shownFree = START, state = 'full', size = '', guide = 0;

  const later = (fn, ms) => { timers.push(setTimeout(fn, calm.matches ? 0 : ms)); };
  const tell = (s) => { say.textContent = s; };
  const setWords = (pair) => words.forEach((w, i) => { w.textContent = pair[i]; });

  for (const group of ['safe', 'review', 'personal']) {
    const i = document.createElement('i');
    i.dataset.group = group;
    i.style.width = `${sum(files.filter((f) => f.group === group)) / total * 100}%`;
    bar.append(i);
  }
  for (const f of files) {
    const el = f.el = document.createElement('div');
    el.className = 'block';
    const b = document.createElement('b'), s = document.createElement('span');
    b.textContent = f.name;
    s.textContent = `${f.gb} ${t.unit}`;
    el.append(b, s);
  }

  function countFree(to) {
    const from = shownFree, begun = performance.now();
    shownFree = to;
    if (calm.matches) { free.textContent = to; return; }
    (function tick(now) {
      if (shownFree !== to) return;
      const p = Math.min(1, Math.max(0, now - begun) / 900);
      free.textContent = Math.round(from + (to - from) * (1 - (1 - p) ** 3));
      if (p < 1) requestAnimationFrame(tick);
    })(begun);
  }

  function place(f) {
    f.el.style.transform = `translate(${f.body.position.x - f.w / 2}px, ${f.body.position.y - f.h / 2}px) rotate(${f.body.angle}rad)`;
  }
  function advance() {
    for (const f of files) {
      if (!f.body || f.body.isSleeping) continue;
      // Keep the labels readable: blocks lean but do not roll over.
      M.Body.setAngularVelocity(f.body, f.body.angularVelocity * 0.94 - f.body.angle * 0.012);
    }
    // After a cleanup small files roll into the gap between the two big ones, clear of the headline.
    if (guide > 0) {
      guide--;
      const [a, b, ...small] = files.filter((f) => f.body && f.group !== 'safe').sort((x, y) => y.gb - x.gb);
      const goal = (Math.min(a.body.position.x + a.w / 2, b.body.position.x + b.w / 2) + Math.max(a.body.position.x - a.w / 2, b.body.position.x - b.w / 2)) / 2;
      for (const f of small) if (f !== grip?.file) M.Body.setVelocity(f.body, { x: Math.max(-7, Math.min(7, (goal - f.body.position.x) * 0.08)), y: f.body.velocity.y });
    }
    M.Engine.update(engine, 1000 / 60);
  }
  function loop(now) {
    frame = 0;
    const steps = Math.min(3, Math.floor((now - last) / (1000 / 60) + 0.1));
    if (steps > 0) { for (let i = 0; i < steps; i++) advance(); last = now; }
    let awake = Boolean(grip);
    for (const f of files) if (f.body) { place(f); awake ||= !f.body.isSleeping; }
    if (awake && onScreen) run();
  }
  function run() {
    if (frame) return;
    if (performance.now() - last > 200) last = performance.now();
    frame = requestAnimationFrame(loop);
  }
  const wake = () => { for (const f of files) if (f.body) M.Sleeping.set(f.body, false); run(); };

  function fill(list) {
    const W = pile.clientWidth, H = pile.clientHeight;
    size = `${W}x${H}`;
    cancelAnimationFrame(frame); frame = 0; grip = null; guide = 0;
    engine = M.Engine.create({ enableSleeping: true, positionIterations: 10, velocityIterations: 8 });
    const solid = { isStatic: true, friction: 0.6 };
    walls = [M.Bodies.rectangle(W / 2, H + 100, W + 800, 200, solid), M.Bodies.rectangle(-100, H / 2 - 2000, 200, H + 5000, solid), M.Bodies.rectangle(W + 100, H / 2 - 2000, 200, H + 5000, solid)];
    M.Composite.add(engine.world, walls);
    const scale = W * H * 0.58 / sum(files);
    // Aim every block at the lowest spot, so the heap lands dense.
    const skyline = new Float64Array(Math.ceil(W / 8));
    const top = (x, w) => { let m = 0; for (let c = Math.floor(x / 8); c < Math.min(skyline.length, Math.ceil((x + w) / 8)); c++) m = Math.max(m, skyline[c]); return m; };
    files.forEach((f, i) => {
      f.el.remove(); f.body = null;
      f.el.getAnimations().forEach((a) => a.cancel());
      f.el.className = 'block';
      if (!list.includes(f)) return;
      const area = f.gb * scale, ratio = [1.45, 1.7, 1.3, 1.6, 1.5, 1.5, 1.6, 2, 1.6, 2, 1.5, 1.7][i];
      f.w = Math.min(W * 0.62, Math.max(Math.sqrt(area * ratio), 84));
      f.h = Math.max(area / f.w, 42);
      f.el.style.width = `${f.w}px`; f.el.style.height = `${f.h}px`;
      f.el.style.setProperty('--name', `${Math.min((f.w - 28) / (f.name.length * 0.5), f.h / 2.6)}px`);
      f.el.classList.toggle('tight', f.h < 62);
      let x = 0, y = Infinity;
      for (let c = 0; c <= W - f.w; c += 8) if (top(c, f.w) < y - 6) { x = c; y = top(c, f.w); }
      skyline.fill(y + f.h, Math.floor(x / 8), Math.ceil((x + f.w) / 8));
      f.body = M.Bodies.rectangle(x + f.w / 2, H - y - f.h / 2 - H - 60 * i - 40, f.w, f.h, { friction: 0.45, frictionStatic: 0.8, restitution: 0.12, density: 0.001, slop: 0.02, angle: ((i * 7) % 5 - 2) * 0.012 });
      M.Composite.add(engine.world, f.body);
      pile.append(f.el);
    });
  }
  function settle() {
    for (let i = 0; i < 600; i++) advance();
    for (const f of files) if (f.body) place(f);
  }
  const paint = (on) => {
    for (const f of files) f.el.classList.toggle(f.group, on);
    for (const i of bar.children) i.classList.toggle(i.dataset.group, on);
  };
  const barWidth = (group, w) => { $(`[data-group=${group}]`, bar).style.width = `${w}%`; };
  const enter = (next) => { state = next; root.dataset.state = next; };

  function full(animate) {
    timers.forEach(clearTimeout); timers = [];
    enter('full');
    setWords(text.hero.full);
    title.classList.remove('squeezed');
    fill(files);
    paint(false);
    barWidth('safe', sum(safe) / total * 100);
    countFree(START);
    button.textContent = t.scan;
    button.className = 'button violet';
    button.removeAttribute('aria-disabled');
    tell(t.idle);
    if (animate && !calm.matches) { later(() => title.classList.add('squeezed'), 420); last = performance.now(); run(); }
    else { settle(); title.classList.add('squeezed'); }
  }
  function scan() {
    enter('scanning');
    title.classList.add('squeezed');
    root.dataset.state = 'sorted';
    button.textContent = t.scanning;
    button.setAttribute('aria-disabled', 'true');
    const order = files.filter((f) => f.body).sort((a, b) => a.body.position.y - b.body.position.y);
    order.forEach((f, i) => later(() => {
      f.el.classList.add(f.group);
      if (calm.matches) return;
      M.Sleeping.set(f.body, false);
      M.Body.setVelocity(f.body, { x: 0, y: -1.6 });
      run();
    }, 90 * i));
    later(() => {
      paint(true);
      enter('sorted');
      button.textContent = `${t.clean} · ${sum(safe)} ${t.unit}`;
      button.className = 'button mint';
      button.removeAttribute('aria-disabled');
      tell(t.sorted);
    }, 90 * order.length + 250);
  }
  function clean() {
    enter('cleaning');
    root.dataset.state = 'sorted';
    button.setAttribute('aria-disabled', 'true');
    const order = safe.filter((f) => f.body).sort((a, b) => a.body.position.y - b.body.position.y);
    order.forEach((f, i) => later(() => {
      if (grip?.file === f) letGo();
      M.Composite.remove(engine.world, f.body);
      f.body = null;
      if (calm.matches) f.el.remove();
      else {
        const at = f.el.style.transform;
        f.el.animate([{ transform: at }, { transform: `${at} scale(1.08)`, offset: 0.3 }, { transform: `${at} scale(0)` }], { duration: 260, easing: 'ease-in', fill: 'forwards' }).onfinish = () => f.el.remove();
      }
      wake();
    }, 70 * i));
    later(() => {
      guide = 150;
      wake();
      setWords(text.hero.free);
      enter('free');
      barWidth('safe', 0);
      countFree(START + sum(safe));
      button.textContent = t.reset;
      button.className = 'button';
      button.removeAttribute('aria-disabled');
      tell(t.done.replace('{n}', sum(safe)));
      if (calm.matches) settle();
    }, 70 * order.length + 160);
  }
  button.addEventListener('click', () => {
    if (state === 'full') scan(); else if (state === 'sorted') clean(); else if (state === 'free') full(true);
  });

  /* A mouse can throw blocks around. Touch keeps scrolling the page. */
  function letGo() { if (grip) { M.Composite.remove(engine.world, grip.hook); grip = null; } }
  pile.addEventListener('pointerdown', (e) => {
    const f = files.find((x) => x.el === e.target.closest('.block'));
    if (!f?.body) return;
    if (e.pointerType === 'mouse' && e.button === 0 && !calm.matches) {
      const box = pile.getBoundingClientRect();
      const p = { x: e.clientX - box.left, y: e.clientY - box.top };
      const hook = M.Constraint.create({ pointA: p, bodyB: f.body, pointB: { x: p.x - f.body.position.x, y: p.y - f.body.position.y }, length: 0, stiffness: 0.18, damping: 0.12 });
      M.Composite.add(engine.world, hook);
      grip = { hook, file: f };
      try { pile.setPointerCapture(e.pointerId); } catch {}
      wake();
    }
  });
  pile.addEventListener('pointermove', (e) => {
    if (!grip) return;
    const box = pile.getBoundingClientRect();
    // Stay inside the disk, so a fast pull cannot push a block through its wall.
    grip.hook.pointA = { x: Math.min(box.width - 10, Math.max(10, e.clientX - box.left)), y: Math.min(box.height - 10, Math.max(10, e.clientY - box.top)) };
    run();
  });
  for (const type of ['pointerup', 'pointercancel', 'lostpointercapture']) pile.addEventListener(type, letGo);
  pile.addEventListener('click', (e) => {
    // Capture retargets the click to the pile, so look the block up by position.
    const el = document.elementsFromPoint(e.clientX, e.clientY).find((x) => x.classList.contains('block'));
    const f = files.find((x) => x.el === el);
    if (!f?.body || !['sorted', 'free'].includes(state) || f.group === 'safe') return;
    tell(t.refuse[f.group].replace('{name}', f.name));
    if (!calm.matches) f.el.animate([{ translate: '0' }, { translate: '-7px' }, { translate: '6px' }, { translate: '-3px' }, { translate: '0' }], { duration: 280 });
  });

  new IntersectionObserver(([i]) => { onScreen = i.isIntersecting; if (onScreen) run(); }).observe(pile);
  new ResizeObserver(() => {
    if (!size || size === `${pile.clientWidth}x${pile.clientHeight}`) return;
    // Phones resize the page when the address bar hides. Ignore small height changes.
    const [w, h] = size.split('x').map(Number);
    if (w === pile.clientWidth && Math.abs(h - pile.clientHeight) < 90) {
      return;
    }
    if (state === 'free') { fill(files.filter((f) => f.group !== 'safe')); paint(true); settle(); }
    else full(false);
  }).observe(pile);

  // Fonts first: the squeeze is the point, and a fallback face cannot do it.
  Promise.race([document.fonts.load('1000 100px "CliCla Display"'), new Promise((r) => setTimeout(r, 1200))]).finally(() => full(true));
})();
