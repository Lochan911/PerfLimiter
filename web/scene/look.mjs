// Contact sheet of the live renderer, for checking shots. Usage: node web/scene/look.mjs build/look 1440x900 0 .1 .2 …
import { createRequire } from 'node:module';
import { copyFileSync, mkdirSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import path from 'node:path';
import { serve } from '../serve.mjs';
const { chromium } = createRequire(process.env.WEB_TOOLS ? path.join(process.env.WEB_TOOLS, 'x.js') : import.meta.url)('playwright');
const [out, size, ...ps] = process.argv.slice(2), [W, H] = size.split('x').map(Number); mkdirSync(out, { recursive: true });
copyFileSync('web/scene/look.html', 'build/site/look.html');
const server = await serve('build/site'), b = await chromium.launch({ channel: 'chrome', args: ['--use-angle=metal', '--enable-gpu'] }), p = await b.newPage({ viewport: { width: W, height: H } });
p.on('console', (m) => console.log(m.text())); p.on('pageerror', (e) => console.log(e.stack));
await p.goto(`http://127.0.0.1:${server.address().port}/look.html`); await p.waitForFunction(() => window.ok, null, { timeout: 20000 });
const files = [];
for (const q of ps) { const i = await p.evaluate(([q, W, H]) => { const r = window.frame(Number(q), W, H); return [r.calls, r.triangles]; }, [q, W, H]); const f = `${out}/${size}-${q}.png`; await p.screenshot({ path: f }); files.push(f); if (q === ps[0]) console.log('draws, triangles', i.join()); }
execFileSync('magick', ['montage', ...files, '-tile', W > H ? '3x' : '6x', '-geometry', W > H ? '640x+4+4' : '300x+4+4', '-background', '#333', '-depth', '8', '-define', 'png:color-type=2', `${out}/sheet-${size}.png`]);
await b.close(); server.close();
