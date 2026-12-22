// Renders scene.html to site/assets/perflimiter-demo.mp4 and demo-poster.jpg.
// Usage: node web/film/render.mjs            (needs Playwright, Chrome and FFmpeg with libx264; see web/README.md)
//        node web/film/render.mjs --stills   (a few checking frames in build/film)
//        node web/film/render.mjs --social   (site/assets/social.png, 1200x630)
import { spawn, execFileSync } from 'node:child_process';
import { mkdirSync, rmSync } from 'node:fs';
import { createRequire } from 'node:module';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { serve } from '../serve.mjs';

const here = path.dirname(fileURLToPath(import.meta.url)), root = path.resolve(here, '../..');
const { chromium } = createRequire(process.env.WEB_TOOLS ? path.join(process.env.WEB_TOOLS, 'x.js') : import.meta.url)('playwright');
const ffmpeg = process.env.FFMPEG || 'ffmpeg', FPS = 30, SECONDS = 24, WORKERS = 4;
const dir = path.join(root, 'build/film'), assets = path.join(root, 'site/assets');
rmSync(dir, { recursive: true, force: true }); mkdirSync(dir, { recursive: true });

// The film draws the website's own 3D model, so the browser needs the graphics chip and a web address.
const server = await serve(root), home = `http://127.0.0.1:${server.address().port}/web/film/`;
const browser = await chromium.launch({ channel: 'chrome', args: ['--use-angle=metal', '--enable-gpu'] });
const open = async () => {
  const page = await browser.newPage({ viewport: { width: 1920, height: 1080 } });
  page.on('pageerror', (e) => { console.error(e.message); process.exitCode = 1; });
  await page.goto(`${home}scene.html?render`); await page.waitForFunction(() => window.up);
  return page;
};
const shot = async (page, t, file, type = 'jpeg') => { await page.evaluate(async (x) => { for (let i = 0; i < 2; i++) { window.seek(x); await new Promise(requestAnimationFrame); } }, t); await page.screenshot({ path: file, type, ...(type === 'jpeg' ? { quality: 96 } : {}) }); };
const POSTER = 0.3, stills = [0.3, 0.9, 1.3, 1.6, 2.5, 3.9, 5.2, 7.4, 7.9, 8.6, 11, 13.5, 15.1, 17, 20, 23];

if (process.argv.includes('--social')) {
  const page = await browser.newPage({ viewport: { width: 1200, height: 630 } });
  await page.goto(`${home}social.html`); await page.waitForFunction(() => window.up); await page.evaluate(async () => { window.seek(); await new Promise(requestAnimationFrame); window.seek(); await new Promise(requestAnimationFrame); });
  await page.screenshot({ path: path.join(assets, 'social.png') });
} else if (process.argv.includes('--stills')) {
  const page = await open();
  for (const t of stills) await shot(page, t, path.join(dir, `still-${String(t).padStart(4, '0')}.jpg`));
} else {
  const total = FPS * SECONDS;
  await Promise.all(Array.from({ length: WORKERS }, async (_, w) => {
    const page = await open();
    for (let i = w; i < total; i += WORKERS) await shot(page, i / FPS, path.join(dir, `f${String(i).padStart(4, '0')}.jpg`));
  }));
  const page = await open();
  await shot(page, POSTER, path.join(dir, 'poster.png'), 'png');
  await new Promise((ok, fail) => spawn(ffmpeg, ['-y', '-loglevel', 'error', '-framerate', String(FPS), '-i', path.join(dir, 'f%04d.jpg'),
    '-vf', 'scale=out_color_matrix=bt709:out_range=tv,format=yuv420p', '-c:v', 'libx264', '-preset', 'veryslow', '-crf', '21', '-profile:v', 'high', '-level', '4.0', '-g', '60',
    '-colorspace', 'bt709', '-color_primaries', 'bt709', '-color_trc', 'bt709', '-movflags', '+faststart', '-an',
    path.join(assets, 'perflimiter-demo.mp4')], { stdio: 'inherit' }).on('close', (c) => (c ? fail(new Error(`ffmpeg ${c}`)) : ok())));
  execFileSync(ffmpeg, ['-y', '-loglevel', 'error', '-i', path.join(dir, 'poster.png'), '-vf', 'scale=1280:-1:flags=lanczos', '-q:v', '4', path.join(assets, 'demo-poster.jpg')]);
}
await browser.close(); server.close();
