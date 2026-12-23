/* Runs before the first paint. Decides between the 3D tour and the simple view, so the page never jumps later.
   Simple view: chosen here, reduced motion, data saving, a small or very low window, or no hardware 3D. */
(() => {
  // A link pasted with the full stop of its sentence still finds its section.
  if (/^#[\w-]+[.,;:!?)]+$/.test(location.hash)) history.replaceState(null, '', location.hash.replace(/[.,;:!?)]+$/, ''));
  const root = document.documentElement, still = matchMedia('(prefers-reduced-motion: reduce)');
  const saved = () => { try { return localStorage.getItem('pl:view'); } catch { return null; } };
  // The words of a chapter must fit between the header and the arrows. A narrow window that is wider than it is high has no room for words and picture.
  const roomy = () => { const w = innerWidth, h = innerHeight, upright = w / h < 0.9; return w >= 360 && (upright ? h >= 616 : w >= 1000 && h >= (w < 1100 ? 760 : w < 1280 ? 720 : 640)); };   // every limit is checked in web/test.mjs
  let hardware;
  const can3d = () => {
    if (hardware === undefined) {
      hardware = false;
      try {
        const gl = 'DecompressionStream' in window && document.createElement('canvas').getContext('webgl2', { failIfMajorPerformanceCaveat: true });
        if (gl) { hardware = true; gl.getExtension('WEBGL_lose_context')?.loseContext(); }
      } catch { /* no 3D here */ }
    }
    return hardware;
  };
  const wanted = () => saved() !== 'simple' && !still.matches && !navigator.connection?.saveData && roomy() && can3d();
  const apply = () => { const live = wanted() && !root.classList.contains('no3d'); if (live !== root.classList.contains('live')) { dispatchEvent(new Event('viewleave')); root.classList.toggle('live', live); dispatchEvent(new Event('viewchange')); } };
  root.classList.add('js');
  root.classList.toggle('live', wanted());
  // The example keeps its place from the first paint. Local AI has one more pair of bars than the others.
  if (/[?&]workload=llm(&|$)/.test(location.search)) root.classList.add('three-bars');
  // The tour needs these next. Asked for now, they arrive beside the scripts and not after them; the first picture stays first in line.
  if (root.classList.contains('live') && /^(#(top|gpu|cpu|fans|local-ai|hand-back))?$/.test(location.hash)) for (const [rel, href] of [['modulepreload', './assets/js/scene.js'], ['preload', './assets/scene/instrument.bin']]) { const l = document.createElement('link'); l.rel = rel; l.href = href; l.fetchPriority = 'low'; if (rel === 'preload') { l.as = 'fetch'; l.crossOrigin = 'anonymous'; } document.head.append(l); }
  // From here on the visitor decides where the page is. A link is lined up only before that, and never over a place the browser restored.
  let touched = performance.getEntriesByType('navigation')[0]?.type === 'back_forward' || performance.getEntriesByType('navigation')[0]?.type === 'reload', hand = -1e9;
  for (const e of ['wheel', 'touchstart', 'touchmove', 'pointerdown', 'keydown']) addEventListener(e, (v) => { touched = true; if (e === 'keydown' ? /^(Arrow|Page|Home|End| )/.test(v.key) : e !== 'pointerdown') hand = performance.now(); }, { passive: true, capture: true });
  still.addEventListener('change', apply);
  // On a phone the browser's own bars slide away while scrolling. That is no new window, so it never changes the view under a visitor's finger.
  let wide = innerWidth; addEventListener('resize', () => { if (innerWidth === wide && matchMedia('(pointer: coarse)').matches) return; wide = innerWidth; apply(); });
  window.perflimiterView = { saved, can3d, reduced: () => still.matches, untouched: () => !touched, byHand: () => performance.now() - hand < 700,
    quiet: () => still.matches || saved() === 'simple', set(v) { try { v ? localStorage.setItem('pl:view', v) : localStorage.removeItem('pl:view'); } catch { /* not remembered */ } apply(); }, fail() { root.classList.add('no3d'); apply(); } };
})();
