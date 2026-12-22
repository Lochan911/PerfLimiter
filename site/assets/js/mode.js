/* Runs before the first paint. Decides between the 3D tour and the simple view, so the page never jumps later.
   Simple view: chosen here, reduced motion, data saving, a small or very low window, or no hardware 3D. */
(() => {
  // A link pasted with the full stop of its sentence still finds its section.
  if (/^#[\w-]+[.,;:!?)]+$/.test(location.hash)) history.replaceState(null, '', location.hash.replace(/[.,;:!?)]+$/, ''));
  const root = document.documentElement, still = matchMedia('(prefers-reduced-motion: reduce)');
  const saved = () => { try { return localStorage.getItem('pl:view'); } catch { return null; } };
  const roomy = () => innerWidth >= 340 && innerHeight >= (innerWidth < 700 || innerWidth / innerHeight < 0.9 ? 700 : 560);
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
  const apply = () => { const live = wanted() && !root.classList.contains('no3d'); if (live !== root.classList.contains('live')) { root.classList.toggle('live', live); dispatchEvent(new Event('viewchange')); } };
  root.classList.add('js');
  root.classList.toggle('live', wanted());
  still.addEventListener('change', apply);
  addEventListener('resize', apply);
  window.perflimiterView = { saved, can3d, reduced: () => still.matches, set(v) { try { v ? localStorage.setItem('pl:view', v) : localStorage.removeItem('pl:view'); } catch { /* not remembered */ } apply(); }, fail() { root.classList.add('no3d'); apply(); } };
})();
