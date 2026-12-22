// Turns the app's own snapshots (see web/README.md, "New app pictures") into the film stills and page images.
// Usage: WEB_TOOLS=<folder with @napi-rs/canvas> node web/film/crop.mjs <snapshot folder>
import { writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const { createCanvas, loadImage } = createRequire(process.env.WEB_TOOLS ? path.join(process.env.WEB_TOOLS, 'x.js') : import.meta.url)('@napi-rs/canvas');
const from = process.argv[2];

// Snapshots draw the switch without its tint, so the "on" picture gets the app's own amber (1, .62, .1).
function amberSwitch(g) {
  g.beginPath(); g.roundRect(924, 289, 152, 86, 43); g.fillStyle = '#ff9e1a'; g.fill();
  g.beginPath(); g.arc(1033, 332, 39, 0, 7); g.fillStyle = '#fff'; g.fill();
}
async function crop(src, dst, [x, y, w, h], width, quality) {
  const img = await loadImage(path.join(from, `${src}.png`)), k = width / w;
  const c = createCanvas(width, Math.round(h * k)), g = c.getContext('2d');
  g.imageSmoothingQuality = 'high';
  g.drawImage(img, x, y, w, h, 0, 0, c.width, c.height);
  if (src === 'p-on') { g.scale(k, k); g.translate(-x, -y); amberSwitch(g); }
  writeFileSync(path.join(root, dst), await c.encode('webp', quality));
}
const menu = [0, 12, 1440, 1544];
for (const n of ['p-linked', 'p-gpu100', 'p-gpu90', 'p-gpu80', 'p-gpu70', 'p-gpu60', 'p-gpu50', 'p-on']) await crop(n, `web/film/stills/${n}.webp`, menu, 1080, 86);
await crop('settings-check', 'web/film/stills/check.webp', [200, 170, 2880, 500], 1920, 88);
await crop('p-on', 'site/assets/img/menu.webp', menu, 720, 84);
await crop('settings-ai', 'site/assets/img/ai.webp', [200, 1340, 2880, 816], 1440, 82);
await crop('settings-check', 'site/assets/img/check.webp', [200, 170, 2880, 500], 1200, 84);
