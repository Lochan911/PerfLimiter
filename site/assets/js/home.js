import { $, $$, el, day, inline, latestRelease, megabytes, readNotes, share } from './lib.js';
import { initDemo } from './demo.js';
import { initApps } from './apps.js';
import { initSupport } from './support.js';

/* Old links: the first version of this site was one long page. Its extra sections live in the guide. */
const IN_GUIDE = ['gpu-control', 'cpu-control', 'fan-control', 'restore', 'sleep', 'bench-table', 'llm-table', 'core-20', 'ai-h'];
function follow() {
  let id = '';
  try { id = decodeURIComponent(location.hash.slice(1)); } catch { return; }
  if (IN_GUIDE.includes(id)) { location.replace(`./guide.html#${id}`); return; }
  const target = id && document.getElementById(id);
  if (target instanceof HTMLDetailsElement) { target.open = true; target.scrollIntoView(); }
}
addEventListener('hashchange', follow);

/* ---- downloads ---- */
async function initRelease() {
  const r = await latestRelease();
  if (!r) return;                           // the plain "latest release" links keep working
  if (r.dmg) {
    $$('[data-download]').forEach((a) => { a.href = r.dmg.url; });
    $('#release-meta').textContent = ` · Version ${r.version}${r.dmg.size ? `, ${megabytes(r.dmg.size)}` : ''}`;
    $$('[data-download]').forEach((a) => a.addEventListener('click', () => { $('#after-download').hidden = false; }));
  }
  for (const kind of ['zip', 'sha']) if (r[kind]) $(`[data-asset="${kind}"]`).href = r[kind].url;
  if (r.sha) $('#sum-cmd').textContent = `shasum -a 256 -c ${r.sha.name}`;

  // A short update: the introduction and the first headlines, as plain text nodes.
  const notes = readNotes(r.notes), items = notes.filter((n) => n.type === 'li').slice(0, 3);
  const intro = notes[0]?.type === 'p' ? notes[0] : null;
  if (!intro && !items.length) return;
  $('#release-notes').replaceChildren(
    el('h3', {}, el('a', { href: r.url, text: `Version ${r.version}` }), r.date ? el('time', { datetime: r.date, text: day(r.date) }) : null),
    ...(intro ? [inline(el('p'), intro.text)] : []),
    ...(items.length ? [el('ul', {}, ...items.map((n) => inline(el('li'), n.text)))] : []));
}
$('#after-download button').addEventListener('click', () => { $('#after-download').hidden = true; });
$$('#after-download a').forEach((a) => a.addEventListener('click', () => { $('#after-download').hidden = true; }));

/* ---- film ---- */
const player = $('#player');
$('[data-play]').addEventListener('click', (e) => {
  e.preventDefault();
  $('#film').scrollIntoView();
  player.controls = true; player.focus({ preventScroll: true });
  player.play().catch(() => { /* the visible controls remain */ });
});
const big = $('#big-play');
/* One play button at a time: the film's own controls appear once it starts. */
big.hidden = false; player.controls = false;
big.addEventListener('click', () => { player.controls = true; player.focus({ preventScroll: true }); player.play().catch(() => { /* the visible controls remain */ }); });
player.addEventListener('play', () => { big.hidden = true; player.controls = true; });
const broken = () => { player.controls = true; big.hidden = true; $('#film-error').hidden = false; };
player.addEventListener('error', broken);
$('source', player).addEventListener('error', broken);
const films = [player, $('#oc-player')];
const away = new IntersectionObserver((list) => { for (const { target: v, isIntersecting } of list) if (!isIntersecting && !v.paused && document.pictureInPictureElement !== v) v.pause(); });
for (const v of films) {
  away.observe(v);
  v.addEventListener('play', () => films.forEach((o) => { if (o !== v) o.pause(); }));
}

/* ---- menu, enlarged screenshots, sharing ---- */
const menu = $('.menu');
menu.addEventListener('click', (e) => { if (e.target.closest('a')) menu.open = false; });
menu.addEventListener('keydown', (e) => { if (e.key === 'Escape') { menu.open = false; $('summary', menu).focus(); } });
document.addEventListener('click', (e) => { if (!menu.contains(e.target)) menu.open = false; });

const viewer = $('#viewer');
$$('[data-zoom]').forEach((b) => b.addEventListener('click', () => {
  const img = $('img', viewer), d = b.dataset;
  img.src = d.zoom; img.width = d.w; img.height = d.h; img.alt = d.alt;
  viewer.classList.toggle('tall', Number(d.h) > Number(d.w));
  b.focus({ preventScroll: true });        // Safari does not focus a clicked button; closing returns here
  viewer.showModal();
}));
$('.close', viewer).addEventListener('click', () => viewer.close());
viewer.addEventListener('click', (e) => { if (e.target === viewer || e.target.classList.contains('scroller')) viewer.close(); });

$('#share-app').addEventListener('click', async () => {
  const url = 'https://openiteration.github.io/PerfLimiter/';
  const res = await share({ title: 'PerfLimiter', text: 'A free, open-source app that sets a GPU power target on Apple Silicon Macs.', url });
  $('#share-app-status').textContent = { shared: 'Thank you.', cancelled: 'Send it to someone with a Mac.', copied: 'Link copied. Thank you.', checked: 'Link copied. Thank you.' }[res] ?? `Couldn’t copy. The address is ${url}`;
});

initApps();
initSupport();
initRelease();
await initDemo();
follow();
// The example appears after the page has laid out, so a link to a later section is lined up again.
if (location.hash && !['#donate', '#top'].includes(location.hash)) document.getElementById(location.hash.slice(1))?.scrollIntoView({ behavior: 'instant' });
