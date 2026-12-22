// Small local preview server. It answers byte ranges, so the film can be seeked like on GitHub Pages.
// Usage: node web/serve.mjs [folder] [port]     (default: build/site 8942) then open /PerfLimiter/
import { createServer } from 'node:http';
import { createReadStream, statSync } from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

const TYPES = { html: 'text/html; charset=utf-8', css: 'text/css', js: 'text/javascript', json: 'application/json', svg: 'image/svg+xml', webp: 'image/webp', avif: 'image/avif', bin: 'application/octet-stream', mjs: 'text/javascript', png: 'image/png', jpg: 'image/jpeg', jpeg: 'image/jpeg', mp4: 'video/mp4', vtt: 'text/vtt', xml: 'application/xml', txt: 'text/plain' };
export function serve(folder, port = 0) {
  const base = path.resolve(folder);
  const server = createServer((req, res) => {
    let file = path.join(base, path.normalize(decodeURIComponent(new URL(req.url, 'http://x').pathname)));
    let code = 200, st;
    const look = (f) => { try { return statSync(f); } catch { return null; } };
    if (!file.startsWith(base)) { res.writeHead(403).end(); return; }
    st = look(file);
    if (st?.isDirectory()) { file = path.join(file, 'index.html'); st = look(file); }
    if (!st) { code = 404; file = path.join(base, 'PerfLimiter/404.html'); st = look(file); }
    if (!st) { res.writeHead(404).end(); return; }
    const head = { 'content-type': TYPES[path.extname(file).slice(1)] ?? 'application/octet-stream', 'accept-ranges': 'bytes', 'cache-control': 'no-cache' };
    const m = code === 200 && /^bytes=(\d*)-(\d*)$/.exec(req.headers.range ?? '');
    let start = 0, end = st.size - 1;
    if (m && (m[1] || m[2])) {
      start = m[1] ? Number(m[1]) : Math.max(0, st.size - Number(m[2]));
      end = m[1] && m[2] ? Math.min(Number(m[2]), end) : end;
      if (start > end) { res.writeHead(416, { 'content-range': `bytes */${st.size}` }).end(); return; }
      code = 206; head['content-range'] = `bytes ${start}-${end}/${st.size}`;
    }
    head['content-length'] = end - start + 1;
    res.writeHead(code, head);
    if (req.method === 'HEAD') res.end(); else createReadStream(file, { start, end }).on('error', () => res.destroy()).pipe(res);
  });
  return new Promise((ok) => server.listen(port, '127.0.0.1', () => ok(server)));
}
if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  const s = await serve(process.argv[2] ?? 'build/site', Number(process.argv[3] ?? 8942));
  console.log(`http://127.0.0.1:${s.address().port}/PerfLimiter/`);
}
