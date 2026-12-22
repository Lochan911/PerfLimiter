// Makes the website's 24-second film and its social image.
// Usage: node web/film/render.mjs            (perflimiter-demo.mp4 and demo-poster.jpg; same as the-35w-test/make.mjs, takes its options)
//        node web/film/render.mjs --stills   (checking frames in build/film35/stills)
//        node web/film/render.mjs --social   (site/assets/social.png, 1200x630; needs a Mac's graphics chip)
import { spawnSync } from 'node:child_process';
import { createRequire } from 'node:module';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url)), root = path.resolve(here, '../..');
if (!process.argv.includes('--social')) process.exit(spawnSync(process.execPath, [path.join(here, 'the-35w-test/make.mjs'), ...process.argv.slice(2)], { stdio: 'inherit' }).status ?? 1);

// The social image draws the website's own 3D model, so the browser needs the graphics chip and a web address.
const { serve } = await import('../serve.mjs');
const { chromium } = createRequire(process.env.WEB_TOOLS ? path.join(process.env.WEB_TOOLS, 'x.js') : import.meta.url)('playwright');
const server = await serve(root), browser = await chromium.launch({ channel: 'chrome', args: ['--use-angle=metal', '--enable-gpu'] });
const page = await browser.newPage({ viewport: { width: 1200, height: 630 } });
await page.goto(`http://127.0.0.1:${server.address().port}/web/film/social.html`); await page.waitForFunction(() => window.up);
await page.evaluate(async () => { window.seek(); await new Promise(requestAnimationFrame); window.seek(); await new Promise(requestAnimationFrame); });
await page.screenshot({ path: path.join(root, 'site/assets/social.png') });
await browser.close(); server.close();
