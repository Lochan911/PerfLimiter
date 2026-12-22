/* Shared helpers. No dependencies, no cookies, no analytics. */
export const REPO = 'OpenIteration/PerfLimiter';
export const RELEASES = `https://github.com/${REPO}/releases`;
const API = `https://api.github.com/repos/${REPO}/releases`;

export const $ = (sel, root = document) => root.querySelector(sel);
export const $$ = (sel, root = document) => [...root.querySelectorAll(sel)];
export const num = (n, digits = 0) => Number(n).toLocaleString('en-US', { minimumFractionDigits: digits, maximumFractionDigits: digits });
export const megabytes = (bytes) => `${num(bytes / 1e6, 1)} MB`;

export function el(tag, attrs = {}, ...kids) {
  const node = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs)) {
    if (v == null || v === false) continue;
    if (k === 'text') node.textContent = v; else node.setAttribute(k, v === true ? '' : v);
  }
  node.append(...kids.filter((k) => k != null));
  return node;
}

/* fetch JSON with a time limit and an optional cache for this browser tab. */
export async function getJSON(url, { minutes = 0, timeout = 6000 } = {}) {
  const key = `pl:${url}`;
  if (minutes) {
    try {
      const hit = JSON.parse(sessionStorage.getItem(key));
      if (hit && Date.now() - hit.at < minutes * 60000) return hit.data;
    } catch { /* storage is blocked or the entry is damaged */ }
  }
  const stop = new AbortController();
  const timer = setTimeout(() => stop.abort(), timeout);
  try {
    const res = await fetch(url, { signal: stop.signal, credentials: url.startsWith('./') ? 'same-origin' : 'omit' });
    if (!res.ok) throw new Error(`HTTP ${res.status}`);
    const data = await res.json();
    if (minutes) try { sessionStorage.setItem(key, JSON.stringify({ at: Date.now(), data })); } catch { /* same */ }
    return data;
  } finally { clearTimeout(timer); }
}

/* Accept only a published, stable release whose files have the exact expected names and
   official addresses. Anything else returns null, and the plain GitHub links stay in place. */
export function readRelease(r) {
  if (!r || typeof r !== 'object' || r.draft !== false || r.prerelease !== false) return null;
  const m = typeof r.tag_name === 'string' && r.tag_name.match(/^v(\d{1,4}\.\d{1,4}\.\d{1,4})$/);
  if (!m) return null;
  const version = m[1];
  const file = (name) => {
    const a = Array.isArray(r.assets) && r.assets.find((x) => x && x.name === name);
    const url = `${RELEASES}/download/${r.tag_name}/${name}`;
    return a && a.browser_download_url === url ? { name, url, size: Number.isFinite(a.size) && a.size > 0 ? a.size : null } : null;
  };
  const base = `PerfLimiter-${version}`;
  return {
    version, url: `${RELEASES}/tag/${r.tag_name}`,
    date: /^\d{4}-\d\d-\d\dT/.test(r.published_at) ? r.published_at : null,
    notes: typeof r.body === 'string' ? r.body.slice(0, 40000) : '',
    dmg: file(`${base}.dmg`), zip: file(`${base}.zip`), sha: file(`${base}.dmg.sha256`),
  };
}

let latest;
export const latestRelease = () => (latest ??= getJSON(`${API}/latest`, { minutes: 10 }).then(readRelease).catch(() => null));
export const recentReleases = () => getJSON(`${API}?per_page=10`, { minutes: 10 })
  .then((list) => (Array.isArray(list) ? list.map(readRelease).filter(Boolean) : [])).catch(() => []);

export const day = (iso) => new Date(iso).toLocaleDateString('en-US', { year: 'numeric', month: 'long', day: 'numeric' });

/* Release notes are outside text: build DOM nodes only, never HTML. */
export function inline(node, text) {
  const re = /\*\*([^*]+)\*\*|`([^`]+)`|\[([^\]]+)\]\(([^)\s]+)\)/g;
  let i = 0, m;
  while ((m = re.exec(text))) {
    if (m.index > i) node.append(text.slice(i, m.index));
    if (m[1]) inline(node.appendChild(el('strong')), m[1]);
    else if (m[2]) node.append(el('code', { text: m[2] }));
    else {
      // Links inside the repository are written relative to it.
      const href = /^https:\/\//.test(m[4]) ? m[4] : /^[\w./-]+$/.test(m[4]) && !m[4].includes('..') ? `https://github.com/${REPO}/blob/main/${m[4].replace(/^\.?\//, '')}` : null;
      node.append(href ? el('a', { href, rel: 'noopener', text: m[3] }) : m[3]);
    }
    i = re.lastIndex;
  }
  node.append(text.slice(i));
  return node;
}

/* Headings, paragraphs and bullets of a release, without the repeated install text. */
export function readNotes(src) {
  const out = [];
  let last = null;
  for (const line of src.replace(/\r/g, '').split(/^##\s+Install\b/m)[0].split('\n')) {
    const h = line.match(/^#{1,6}\s+(.+)/), li = line.match(/^\s*[-*]\s+(.+)/);
    if (h) out.push(last = { type: 'h', text: h[1] });
    else if (li) out.push(last = { type: 'li', text: li[1] });
    else if (!line.trim() || /^-{3,}\s*$/.test(line)) last = null;
    else if (last && last.type !== 'h') last.text += ` ${line.trim()}`;
    else out.push(last = { type: 'p', text: line.trim() });
  }
  return out;
}

/* Copy text. Reports what really happened: 'checked', 'copied' or 'failed'. */
export async function copy(text) {
  try { await navigator.clipboard.writeText(text); } catch { return 'failed'; }
  try {
    // Read back only where that was already allowed, so no permission prompt appears.
    const p = await navigator.permissions.query({ name: 'clipboard-read' });
    if (p.state === 'granted') return (await navigator.clipboard.readText()) === text ? 'checked' : 'failed';
  } catch { /* reading back is not offered here */ }
  return 'copied';
}

/* Share sheet where the browser has one, otherwise copy. */
export async function share({ title, text, url }) {
  if (navigator.share) {
    try { await navigator.share({ title, text, url }); return 'shared'; }
    catch (e) { if (e && e.name === 'AbortError') return 'cancelled'; }
  }
  return copy(`${text} ${url}`);
}
