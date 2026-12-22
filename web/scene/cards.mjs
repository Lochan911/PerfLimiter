// The macro pictures on the chapter plates: takes the cameras of the tour, renders them in Blender and writes site/assets/shots/plate-*.webp.
// Usage: node web/scene/cards.mjs [samples]      (after build.py; needs Blender 5.3.1 and ImageMagick)
import { execFileSync } from 'node:child_process';
import { mkdirSync, readFileSync, statSync, writeFileSync } from 'node:fs';
import * as line from '../../site/assets/js/timeline.js';
const out = 'build/cards'; mkdirSync(out, { recursive: true });
const d = JSON.parse(readFileSync('site/data/benchmarks.json')), at = (rows, l) => rows.find((r) => r.level === l), share = (rows, l, k) => at(rows, l)[k] / at(rows, 100)[k];
const view = (p, change) => { const c = line.cameraAt(p), m = line.mechanics(p); return { pos: c.pos, at: c.at, focus: c.at, fov: c.fov, stop: 0.12, set: { lid: m.lid, dial: m.dial, shutter: m.shutter, lever: m.lever, fins: m.fins }, ...change }; };
const views = {
  gpu: view(0.26, { fov: 42, stop: 0.2 }), cpu: view(0.48, { fov: 25, at: [2.85, -2.1, 2.15], stop: 0.1 }), fans: view(0.6, { fov: 35, at: [4.55, 1.2, 0.9], stop: 0.1 }),
  'local-ai': view(0.8, { fov: 17, at: [0.6, -3.7, 1.55], focus: [0.5, -3.1, 1.5], stop: 0.2 }), 'hand-back': view(0.89, { fov: 21, at: [-3.65, -3.9, 1.85], stop: 0.08 }),
};
writeFileSync(`${out}/views.json`, JSON.stringify({ views, exposure: 0.1, marks: 26, gauge: { x0: -4.1, len: 3.8, y: 3.9, power: 1.791, work: 1.351 }, share: { power: share(d.gpu, 50, 'power_w'), work: share(d.gpu, 50, 'gflops'), read: share(d.llm.results, 30, 'prefill_tok_s'), write: share(d.llm.results, 30, 'decode_tok_s') } }));
const log = execFileSync(process.env.BLENDER || 'blender', ['--background', '--python-exit-code', '1', '--python', 'web/scene/cards.py', '--', 'build/scene/instrument.blend', `${out}/views.json`, out, process.argv[2] ?? '160'], { encoding: 'utf8', maxBuffer: 1 << 27 });
console.log(log.split('\n').filter((l) => /PICTURE|processor/.test(l)).join('\n'));
for (const n of Object.keys(views)) { const f = `site/assets/shots/plate-${n}.webp`; execFileSync('magick', [`${out}/${n}.png`, '-strip', '-quality', '80', f]); console.log(f, Math.round(statSync(f).size / 1000), 'KB'); }
