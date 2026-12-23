// Pictures for every stop, from the same renderer and cameras as the tour. Used for the first paint, the simple view and fallbacks.
// Usage: web/stage.sh && node web/scene/shots.mjs [top gpu-50 …]      (needs ImageMagick with AVIF; writes site/assets/shots)
import { createRequire } from 'node:module';
import { copyFileSync, mkdirSync, statSync } from 'node:fs';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { serve } from '../serve.mjs';
import * as line from '../../site/assets/js/timeline.js';
const run = promisify(execFile);
const { chromium } = createRequire(process.env.WEB_TOOLS ? `${process.env.WEB_TOOLS}/x.js` : import.meta.url)('playwright');
const out = 'site/assets/shots', tmp = 'build/shots'; mkdirSync(out, { recursive: true }); mkdirSync(tmp, { recursive: true });
copyFileSync('web/scene/look.html', 'build/site/look.html');
const SHOTS = [['top', 0], ['gpu-100', 0.148], ['gpu-80', 0.19], ['gpu-50', 0.26], ['gpu-30', 0.335], ['cpu-100', 0.434], ['cpu-50', 0.48], ['fans', 0.6], ['local-ai', 0.8], ['local-ai-100', 0.8, { read: 1, write: 1, aiOwn: 0 }], ['hand-back', 0.905]].filter(([n]) => process.argv.length < 3 || process.argv.includes(n));
// A picture may only be taken where the tour really has the setting its name promises, and where every part has come to rest.
for (const [name, at] of SHOTS) {
  const [, kind, level] = name.match(/^(gpu|cpu)-(\d+)$/) ?? (name === 'local-ai' ? [0, 'llm', 30] : []);
  if (kind && line.stepAt(kind, at) !== Number(level)) throw new Error(`${name} is taken at ${at}, where ${kind} is ${line.stepAt(kind, at)}`);
  const a = line.cameraAt(at), b = line.cameraAt(at + 0.004); if (name !== 'top' && Math.hypot(...a.pos.map((x, i) => x - b.pos[i])) > 0.1) throw new Error(`the camera is still travelling at ${name}`);
}
const server = await serve('build/site'), b = await chromium.launch({ channel: 'chrome', args: ['--use-angle=metal', '--enable-gpu'] });
for (const [w, h, scale, tag] of [[1800, 900, 2, ''], [390, 844, 2.4, '-tall'], [768, 1024, 2, '-tab']]) {
  const p = await b.newPage({ viewport: { width: w, height: h }, deviceScaleFactor: scale });
  await p.goto(`http://127.0.0.1:${server.address().port}/look.html`); await p.waitForFunction(() => window.ok);
  for (const [name, at, over] of tag === '-tab' ? SHOTS.filter(([n]) => n === 'top') : SHOTS) { await p.evaluate(async ([q, W, H, over]) => { for (let i = 0; i < 3; i++) { window.frame(q, W, H, over); await new Promise(requestAnimationFrame); } }, [at, w, h, over ?? {}]); await p.screenshot({ path: `${tmp}/${name}${tag}.png` }); }
}
await b.close(); server.close();
let total = 0;
await Promise.all((SHOTS.some(([n]) => n === 'top') ? [['top-tab', '', '1200x1600', 1]] : []).concat(SHOTS.flatMap(([n]) => [[`${n}`, '', '2400x1200', 1], [`${n}`, '-1400', '1400x700', 0], [`${n}-tall`, '', '780x1688', 1]])).flatMap(([src, tag, size, webp]) => {
  const jobs = [['avif', '-quality', src === 'top-tall' ? '46' : '66']]; /* a phone waits for this one first */ if (webp) jobs.push(['webp', '-quality', '80']);
  return jobs.map(async ([ext, ...q]) => { const f = `${out}/${src}${tag}.${ext}`; await run('magick', [`${tmp}/${src}.png`, '-colorspace', 'sRGB', '-resize', `${size}!`, '-strip', ...q, f]); total += statSync(f).size; console.log(f.slice(18), Math.round(statSync(f).size / 1000), 'KB'); });
}));
console.log('all pictures', (total / 1e6).toFixed(2), 'MB');
