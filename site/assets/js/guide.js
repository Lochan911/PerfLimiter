import { $, $$, el, day, inline, latestRelease, megabytes, readNotes, recentReleases } from './lib.js';
import { reel } from './reel.js';

// The tip box lives on the home page. Old links to it are sent there.
if (['#donate', '#tip-start', '#no-crypto'].includes(location.hash)) location.replace(`./${location.hash}`);

reel($('#oc-film'));

const menu = $('.menu');
menu.addEventListener('click', (e) => { if (e.target.closest('a')) menu.open = false; });
menu.addEventListener('keydown', (e) => { if (e.key === 'Escape') { menu.open = false; $('summary', menu).focus(); } });
document.addEventListener('click', (e) => { if (!menu.contains(e.target)) menu.open = false; });

latestRelease().then((r) => {
  if (!r) return;
  if (r.dmg) {
    $$('[data-download]').forEach((a) => { a.href = r.dmg.url; });
    $('#release-meta').textContent = ` Latest version: ${r.version}${r.dmg.size ? `, ${megabytes(r.dmg.size)}` : ''}.`;
  }
  if (r.sha) $('#sum-cmd').textContent = `shasum -a 256 -c ${r.sha.name}`;
});

function article(r, open) {
  const body = el('div', { class: 'notes' });
  let list = null;
  for (const n of readNotes(r.notes)) {
    if (n.type === 'li') { if (!list) body.append(list = el('ul')); list.append(inline(el('li'), n.text)); continue; }
    list = null;
    body.append(inline(el(n.type === 'h' ? 'h3' : 'p'), n.text));
  }
  body.append(el('p', {}, el('a', { href: r.url, text: `Version ${r.version} on GitHub` })));
  return el('details', { open }, el('summary', {}, el('span', {}, el('strong', { text: `Version ${r.version}` }), r.date ? ` · ${day(r.date)}` : '')), body);
}
recentReleases().then((list) => { if (list.length) $('#release-list').replaceChildren(...list.map((r, i) => article(r, i === 0))); });
