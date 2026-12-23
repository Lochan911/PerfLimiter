// Browser tests for a staged site, in Chrome and WebKit. No real payment, no real GitHub or CoinGecko traffic:
// every outside request is answered by a fixture or refused.
// Usage: web/stage.sh && node web/test.mjs [build/site]      see web/README.md for the tools
import { createRequire } from 'node:module';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { serve } from './serve.mjs';

const req = createRequire(process.env.WEB_TOOLS ? path.join(process.env.WEB_TOOLS, 'x.js') : import.meta.url);
const { chromium, webkit } = req('playwright');
const axe = readFileSync(req.resolve('axe-core/axe.min.js'), 'utf8');
const folder = process.argv[2] ?? 'build/site';
const server = await serve(folder), base = `http://127.0.0.1:${server.address().port}/PerfLimiter/`;
const wallets = JSON.parse(readFileSync(path.join(folder, 'PerfLimiter/donate/wallets.json')));
const data = JSON.parse(readFileSync(path.join(folder, 'PerfLimiter/data/benchmarks.json')));

const V = '9.8.7', dl = `https://github.com/OpenIteration/PerfLimiter/releases/download/v${V}`;
const asset = (n, size = 8774477) => ({ name: n, size, browser_download_url: `${dl}/${n}` });
const good = { tag_name: `v${V}`, draft: false, prerelease: false, published_at: '2026-12-21T10:00:00Z', body: 'Intro **bold** <img src=x onerror=alert(1)>\n\n### Added\n- First [doc](docs/a.md)\n- Second [bad](javascript:alert(1))\n\n## Install\nboilerplate',
  assets: ['.dmg', '.zip', '.dmg.sha256', '.zip.sha256'].map((e) => asset(`PerfLimiter-${V}${e}`)) };
const price = () => Object.fromEntries(['bitcoin', 'ethereum', 'solana', 'binancecoin', 'tether', 'usd-coin'].map((k) => [k, { usd: 100, last_updated_at: Math.floor(Date.now() / 1000) - 300 }]));

let failed = 0, passed = 0;
const is = (ok, name, extra = '') => { if (ok) passed++; else { failed++; console.log(`  FAIL ${name} ${extra}`); } };
const only = process.env.ONLY;
let skipped = 0;

for (const [name, type, opts] of [['chrome', chromium, { channel: 'chrome' }], ['webkit', webkit, {}]]) {
  const browser = await type.launch(opts);
  const open = async (url = '', { api = good, prices = price(), ctx = {}, routes, init, allowErrors = false } = {}) => {
    const c = await browser.newContext({ viewport: { width: 1280, height: 720 }, ...ctx });
    const seen = { errors: [], outside: [] };
    await c.route((u) => /^https?:/.test(u.protocol) && u.hostname !== '127.0.0.1', (r) => {
      const u = r.request().url(); seen.outside.push(u);
      const json = (b) => r.fulfill({ status: 200, contentType: 'application/json', headers: { 'access-control-allow-origin': '*' }, body: typeof b === 'string' ? b : JSON.stringify(b) });
      if (u.startsWith('https://api.github.com/')) return api === 'fail' ? r.abort() : api === 403 ? r.fulfill({ status: 403, body: '{}', headers: { 'access-control-allow-origin': '*' } }) : json(u.includes('per_page') ? [api] : api);
      if (u.startsWith('https://api.coingecko.com/')) return prices ? json(prices) : r.abort();
      return r.abort();
    });
    if (routes) await routes(c);
    if (init) await c.addInitScript(init);
    const p = await c.newPage();
    p.on('pageerror', (e) => seen.errors.push(e.message));
    p.on('console', (m) => { if (m.type() === 'error' && !allowErrors) seen.errors.push(m.text()); });
    p.on('response', (r) => { if (r.url().startsWith(base) && r.status() >= 400) seen.errors.push(`${r.status()} ${r.url()}`); });
    await p.goto(base + url, { waitUntil: 'load' });
    return { p, c, seen, text: (s) => p.locator(s).innerText(), done: () => c.close() };
  };
  const ready = (t) => t.p.locator('#lab').waitFor({ state: 'visible' });
  const tests = {
    async layout() {
      await Promise.all([360, 390, 768, 1280, 1440].flatMap((w) => ['dark', 'light'].flatMap((colorScheme) => ['', 'guide.html'].map(async (url) => {
        const t = await open(url, { ctx: { viewport: { width: w, height: w < 700 ? 800 : 800 }, colorScheme, reducedMotion: 'reduce' } });
        if (!url) await ready(t);
        const label = `${url || 'home'} ${w} ${colorScheme}`;
        is(await t.p.evaluate(() => document.documentElement.scrollWidth <= innerWidth), `no sideways scroll ${label}`);
        const broken = await t.p.evaluate(async () => { for (const i of document.images) i.loading = 'eager'; const r = await Promise.all([...document.images].map((i) => i.decode().then(() => 0, () => i.src))); return r.filter(Boolean); });
        is(!broken.length, `images load ${label}`, broken.join());
        if (name === 'chrome') {
          await t.p.evaluate(() => { for (const d of document.querySelectorAll('main details')) d.open = true; });
          await t.p.evaluate(axe);
          const v = await t.p.evaluate(async () => (await window.axe.run(document, { runOnly: ['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa', 'wcag22aa', 'best-practice'] })).violations.map((x) => `${x.id}: ${x.nodes.slice(0, 3).map((n) => n.target).join(' ')}`));
          is(!v.length, `accessibility ${label}`, v.join(' | '));
        }
        is(!t.seen.errors.length, `no errors ${label}`, t.seen.errors.join(' | '));
        await t.done();
      }))));
      // 200% zoom of a 1280 px window leaves 640 CSS px; 400% leaves 320.
      for (const w of [640, 320]) { const t = await open('', { ctx: { viewport: { width: w, height: 360 } } }); await ready(t); is(await t.p.evaluate(() => document.documentElement.scrollWidth <= innerWidth), `zoomed to ${w}px`); await t.done(); }
      const t = await open();
      is(await t.p.evaluate(() => ['.hero [data-download]', '.hero .facts', '.poster img'].every((s) => { const r = document.querySelector(s).getBoundingClientRect(); return r.top >= 0 && r.top < innerHeight - 100; }) && document.querySelector('.hero [data-download]').getBoundingClientRect().bottom < innerHeight), 'action, requirements and interface visible at 1280x720');
      await t.done();
    },
    async release() {
      let t = await open(); await t.p.waitForFunction(() => document.querySelector('#release-meta').textContent);
      is((await t.text('.hero .facts')).includes('Version 9.8.7, 8.8 MB'), 'version and size');
      is((await t.p.$$eval('[data-download]', (a) => a.map((x) => x.href))).every((h) => h === `${dl}/PerfLimiter-${V}.dmg`), 'download buttons point at the DMG');
      is(await t.p.getAttribute('[data-asset=zip]', 'href') === `${dl}/PerfLimiter-${V}.zip` && await t.p.getAttribute('[data-asset=sha]', 'href') === `${dl}/PerfLimiter-${V}.dmg.sha256`, 'ZIP and checksum');
      is(await t.p.locator('#release-notes img, #release-notes a[href^="javascript"]').count() === 0 && (await t.p.textContent('#release-notes')).includes('<img'), 'release notes stay text');
      is(!t.seen.outside.some((u) => u.includes('coingecko')) , 'no price request before crypto is chosen');
      await t.p.evaluate(() => document.querySelector('.hero [data-download]').addEventListener('click', (e) => e.preventDefault()));
      await t.p.click('.hero [data-download]');
      is(await t.p.isVisible('#after-download') && await t.p.evaluate(() => !document.querySelector('#after-download').contains(document.activeElement)), 'help note after a download, without taking focus');
      await t.p.click('#after-download button'); is(!(await t.p.isVisible('#after-download')), 'help note closes'); await t.done();
      const cases = { offline: 'fail', limited: 403, malformed: '{"tag_name":5', empty: {}, draft: { ...good, draft: true }, beta: { ...good, prerelease: true }, tag: { ...good, tag_name: 'v2.0.0-rc1' },
        foreign: { ...good, assets: good.assets.map((a) => ({ ...a, browser_download_url: a.browser_download_url.replace('github.com', 'github.com.evil.example') })) }, renamed: { ...good, assets: [asset('Other.dmg')] } };
      for (const [k, api] of Object.entries(cases)) {
        t = await open('', { api, allowErrors: true }); await ready(t); await t.p.waitForTimeout(80);
        is((await t.p.$$eval('[data-download]', (a) => a.map((x) => x.href))).every((h) => h === 'https://github.com/OpenIteration/PerfLimiter/releases/latest') && !t.seen.errors.length, `plain download link when the API is ${k}`); await t.done();
      }
      t = await open('guide.html'); await t.p.locator('#release-list details').waitFor(); is((await t.text('#release-list')).includes('Version 9.8.7') && !t.seen.errors.length, 'guide lists releases'); await t.done();
      t = await open('guide.html', { api: 'fail', allowErrors: true }); is(await t.p.isVisible('#release-fallback'), 'guide keeps its fallback'); await t.done();
    },
    async demo() {
      let t = await open(); await ready(t);
      is(await t.text('#level-out') === '50%' && (await t.text('#verdict')).includes('33.4 W instead of 67.1 W and kept 79%') && (await t.text('#job')).includes('76 seconds'), 'GPU starts at 50%');
      for (const [w, rows, keys] of [['gpu', data.gpu, ['power_w', 'gflops']], ['cpu', data.cpu, ['cpu_w', 'mops']], ['llm', data.llm.results, ['chip_w', 'decode_tok_s', 'prefill_tok_s']]]) {
        await t.p.check(`[name=workload][value=${w}]`, { force: true });
        const off = rows.find((r) => r.level === 100);
        for (const r of rows) {
          await t.p.click(`#presets button:text-is("${r.level === 100 ? 'Off' : `${r.level}%`}")`);
          const got = await t.p.$$eval('#bars .metric', (m) => m.map((x) => [x.querySelector('.now b').style.width, x.querySelector('.now strong').textContent, x.querySelector('.off strong').textContent]));
          is(keys.every((k, i) => Math.abs(parseFloat(got[i][0]) - (100 * r[k]) / off[k]) < 0.01 && parseFloat(got[i][1].replace(',', '')) === r[k] && parseFloat(got[i][2].replace(',', '')) === off[k]), `figures ${w} ${r.level}`, JSON.stringify(got));
          is(new URL(t.p.url()).search === `?workload=${w}&level=${r.level}`, `address ${w} ${r.level}`);
        }
      }
      is((await t.text('#lab')).match(/\bfps\b|battery hour|quieter|cooler/i) === null, 'no promises in the example');
      await t.p.check('[name=workload][value=gpu]', { force: true });
      await t.p.focus('#level'); await t.p.keyboard.press('ArrowRight'); is(await t.text('#level-out') === '80%', 'slider by keyboard');
      await t.p.keyboard.press('End'); is(await t.text('#level-out') === 'Off', 'slider to the end');
      await t.p.click('#reset'); is(await t.text('#level-out') === '50%', 'reset');
      await t.p.reload(); await ready(t); is(await t.text('#level-out') === '50%', 'state after reload');
      is(!t.seen.errors.length, 'demo has no errors', t.seen.errors.join()); await t.done();
      for (const [q, level, w] of [['?workload=llm&level=30#demo', '30%', 'llm'], ['?workload=gpu&level=55#demo', '50%', 'gpu'], ['?workload=<b>&level=-1#demo', '50%', 'gpu'], ['?workload=__proto__&level=50', '50%', 'gpu'], ['?workload=cpu&level=100#demo', 'Off', 'cpu'], ['?workload=llm&level=80', '30%', 'llm']]) {
        t = await open(q); await ready(t); is(await t.text('#level-out') === level && await t.p.isChecked(`[name=workload][value=${w}]`) && !t.seen.errors.length, `shared link ${q}`); await t.done();
      }
      t = await open('?workload=gpu&level=30#demo', { init: () => { window.shared = []; Object.defineProperty(navigator, 'share', { value: async (x) => { window.shared.push(x); }, configurable: true }); } }); await ready(t);
      await t.p.click('#share'); const s = await t.p.evaluate(() => window.shared[0]);
      is(s.url.endsWith('/PerfLimiter/?workload=gpu&level=30#demo') && s.text.includes('One M4 Max'), 'share sheet', JSON.stringify(s)); await t.done();
      t = await open('', { init: () => { Object.defineProperty(navigator, 'share', { value: undefined }); Object.defineProperty(navigator, 'clipboard', { value: { writeText: async () => { throw new Error('denied'); } } }); } }); await ready(t);
      await t.p.click('#share'); await t.p.waitForFunction(() => document.querySelector('#share-status').textContent); is((await t.text('#share-status')).includes('Couldn’t copy. Here is the link: http'), 'share when copying is denied'); await t.done();
      t = await open('', { routes: (c) => c.route('**/benchmarks.json', (r) => r.fulfill({ body: '{"measured":true,"gpu":[{"level":"x"}]}', contentType: 'application/json' })) });
      await t.p.waitForTimeout(150); is(!(await t.p.isVisible('#lab')) && await t.p.isVisible('#gpu-table') && !t.seen.errors.length, 'damaged results: the table remains'); await t.done();
    },
    async links() {
      let t = await open('', { ctx: { javaScriptEnabled: false } });
      is(await t.p.isVisible('#gpu-table') && !(await t.p.isVisible('#lab')) && (await t.p.locator('.hero [data-download]').getAttribute('href')).endsWith('/releases/latest') && await t.p.isVisible('#player'), 'works without JavaScript'); await t.done();
      for (const h of 'demo measurements controls monitoring compatibility install security faq releases support tip-start no-crypto overclock ai-memory'.split(' ')) {
        t = await open(`#${h}`, { ctx: { reducedMotion: 'reduce' } }); await ready(t); await t.p.waitForTimeout(150);
        const y = await t.p.evaluate((i) => { const r = document.getElementById(i).getBoundingClientRect(); return [r.top, r.height, innerHeight, scrollY + innerHeight >= document.documentElement.scrollHeight - 2]; }, h);
        is(y[0] > -10 && (y[0] < 260 || y[3]) && y[1] > 0, `old link #${h}`, y.join()); await t.done();
      }
      for (const h of ['fan-control', 'sleep', 'bench-table']) { t = await open(`#${h}`); await t.p.waitForURL(`**/guide.html#${h}`); is(true, `old link #${h}`); await t.done(); }
      t = await open('guide.html#donate'); await t.p.waitForURL('**/PerfLimiter/#donate'); await t.p.locator('#donate').waitFor({ state: 'visible' }); is(true, 'guide donation link'); await t.done();
      t = await open('nothing/here', { allowErrors: true }); is(await t.p.isVisible('text=This page doesn’t exist.') && (await t.p.locator('.btn-primary').getAttribute('href')) === '/PerfLimiter/', '404 page'); await t.done();
      t = await open('', { ctx: { viewport: { width: 390, height: 800 } } }); await ready(t);
      await t.p.click('.menu summary'); await t.p.click('.menu nav [href="#demo"]'); is(!(await t.p.evaluate(() => document.querySelector('.menu').open)), 'phone menu closes after a choice');
      await t.p.click('.menu summary'); await t.p.click('.menu nav [data-index]'); is(await t.p.evaluate(() => document.querySelector('#index').open && !document.querySelector('.menu').open), 'phone menu opens the chapters and closes'); await t.p.keyboard.press('Escape'); await t.p.waitForFunction(() => !document.querySelector('#index').open);
      await t.p.click('.menu summary'); await t.p.keyboard.press('Escape'); is(!(await t.p.evaluate(() => document.querySelector('.menu').open)), 'phone menu closes with Escape');
      await t.p.click('[data-zoom*=monitor]'); is(await t.p.evaluate(() => document.querySelector('#viewer').open && document.querySelector('#viewer').contains(document.activeElement)), 'enlarged picture takes focus');
      await t.p.keyboard.press('Escape'); is(await t.p.evaluate(() => !document.querySelector('#viewer').open && document.activeElement.matches('[data-zoom]')), 'and gives it back'); await t.done();
    },
    async film() {
      const t = await open(); await ready(t);
      is(await t.p.evaluate(() => { const v = document.querySelector('#player'); return v.preload === 'none' && (v.controls || !document.querySelector('#big-play').hidden) && v.playsInline && v.paused && v.readyState === 0 && v.poster.endsWith('demo-poster.jpg'); }), 'nothing loads or plays by itself');
      await t.p.click('[data-play]');
      await t.p.waitForFunction(() => document.querySelector('#player').currentTime > 0.4, null, { timeout: 15000 });
      const r = await t.p.evaluate(async () => {
        const v = document.querySelector('#player'), at = (s) => new Promise((ok) => { v.addEventListener('seeked', () => ok(v.currentTime), { once: true }); v.currentTime = s; });
        v.pause(); const out = { controls: v.controls && document.querySelector('#big-play').hidden, d: v.duration, w: v.videoWidth, h: v.videoHeight, a: await at(12), b: await at(21), c: await at(2) };
        const tr = v.textTracks[0]; tr.mode = 'showing'; await new Promise((ok) => setTimeout(ok, 500)); out.cues = tr.cues?.length;
        await at(23.8); await v.play(); await new Promise((ok) => v.addEventListener('ended', ok, { once: true })); await v.play(); out.again = v.currentTime < 5; v.pause(); return out;
      });
      is(Math.abs(r.d - 24) < 0.1 && r.w === 1920 && r.h === 1080, 'film is 24 s, 1920x1080', JSON.stringify(r));
      is(Math.abs(r.a - 12) < 0.1 && Math.abs(r.b - 21) < 0.1 && Math.abs(r.c - 2) < 0.1, 'film seeks'); is(r.cues === 11, 'captions', String(r.cues)); is(r.controls, 'the film has its controls once it plays'); is(r.again, 'film replays');
      is(!t.seen.errors.length, 'film has no errors', t.seen.errors.join()); await t.done();
      const b = await open('', { allowErrors: true, routes: (c) => c.route('**/*.mp4', (x) => x.abort()) }); await ready(b); await b.p.click('[data-play]'); await b.p.locator('#film-error').waitFor({ state: 'visible' }); is(true, 'message when the film cannot load'); await b.done();
    },
    async overclock() {
      for (const [url, view, file] of [['', [1280, 720], '16x9'], ['', [390, 800], '9x16'], ['guide.html', [1280, 720], '16x9']]) {
        const label = `Overclock film ${url || 'home'} ${file}`, t = await open(url, { ctx: { viewport: { width: view[0], height: view[1] } } }), films = []; t.p.on('request', (r) => { if (r.url().endsWith('.mp4')) films.push(r.url().split('/').pop()); });
        await t.p.locator('#oc-film').scrollIntoViewIfNeeded(); await t.p.waitForTimeout(300);
        is(!films.length && await t.p.evaluate(() => { const v = document.querySelector('#oc-player'); return v.paused && v.preload === 'none' && !v.autoplay && v.readyState === 0; }), `${label}: nothing loads or plays by itself`, films.join());
        if (url) await t.p.click('#oc-film .reel-play'); else if (view[0] > 1000) { await t.p.evaluate(() => scrollTo(0, 0)); await t.p.click('.hero [data-watch]'); } else { await t.p.click('.menu summary'); await t.p.click('.menu [data-watch]'); }
        if (!url) {   // The links lead to the film and never start it: the note about its light comes first.
          await t.p.waitForFunction(() => document.activeElement?.matches('#oc-film .reel-play'), null, { timeout: 5000 }); await t.p.waitForTimeout(900);
          const at = await t.p.evaluate(() => { const w = document.querySelector('#oc-film-warn').getBoundingClientRect(), i = document.querySelector('#oc-film .reel-play i').getBoundingClientRect(), head = document.querySelector('header').getBoundingClientRect().bottom; return [w.top >= head - 1, i.bottom <= innerHeight, document.querySelector('#oc-player').paused]; });
          is(at.every(Boolean) && !films.length, `${label}: the link shows the note and the play button and starts nothing`, at.join()); await t.p.keyboard.press('Enter');
        }
        await t.p.waitForFunction(() => document.querySelector('#oc-player').currentTime > 0.3, null, { timeout: 15000 });
        const r = await t.p.evaluate(async () => { const v = document.querySelector('#oc-player'), b = v.getBoundingClientRect(), track = v.textTracks[0]; track.mode = 'showing'; await new Promise((ok) => setTimeout(ok, 500)); const out = { w: v.videoWidth, h: v.videoHeight, controls: v.controls, sound: !v.muted, button: document.querySelector('#oc-film .reel-play').hidden, cues: track.cues?.length ?? 0, seen: b.top < innerHeight / 2 && b.bottom > innerHeight / 2, menu: document.querySelector('.menu').open }; v.pause(); return out; });
        is(new Set(films).size === 1 && films[0] === `overclock-mac-${file}.mp4` && r.w === (file === '16x9' ? 1920 : 1080), `${label}: only the fitting version loads`, films.join() + JSON.stringify(r));
        is(r.controls && r.sound && r.button && r.cues > 0 && r.seen && !r.menu, `${label}: controls, sound, captions, in view`, JSON.stringify(r)); is(!t.seen.errors.length, `${label}: no errors`, t.seen.errors.join()); await t.done();
      }
      const b = await open('', { allowErrors: true, routes: (c) => c.route('**/*.mp4', (x) => x.abort()) }); await b.p.click('.hero [data-watch]'); await b.p.click('#oc-film .reel-play'); await b.p.locator('#overclock .film-error').waitFor({ state: 'visible' }); is(true, 'Overclock film: message when it cannot load'); await b.done();
    },
    async support() {
      const usable = wallets.wallets.filter((w) => !w.disabled);
      let t = await open('', { ctx: { viewport: { width: 360, height: 800 }, reducedMotion: 'reduce' }, init: () => { window.clip = ''; Object.defineProperty(navigator, 'clipboard', { value: { writeText: async (x) => { window.clip = x; }, readText: async () => window.clip } }); } });
      await ready(t);
      is(!(await t.p.isVisible('#hosted')) && !(await t.p.isVisible('#donate')) && await t.p.isChecked('[name=amount][value="5"]'), 'hosted link hidden, $5 chosen');
      await t.p.focus('#crypto-btn'); await t.p.keyboard.press('Enter'); await t.p.locator('#donate').waitFor({ state: 'visible' });
      for (const w of usable) {
        await t.p.locator(`[name=asset][value="${w.asset}"]`).check({ force: true }); await t.p.selectOption('#network', w.id);
        await t.p.locator('#qr img').waitFor().catch(() => {});
        const got = await t.p.evaluate(() => ({ a: document.querySelector('#address').textContent, coin: document.querySelector('[data-coin]').textContent, net: document.querySelector('[data-net]').textContent, wide: document.documentElement.scrollWidth <= innerWidth, qr: !!document.querySelector('#qr img') }));
        is(got.a === w.address && got.coin === w.asset && got.net === w.network && got.wide && got.qr === (w.qr_payload_verified === true), `wallet ${w.id}`, JSON.stringify({ ...got, a: got.a === w.address }));
        await t.p.click('#copy'); await t.p.waitForFunction(() => document.querySelector('#copy-status').textContent); is(await t.p.evaluate(() => window.clip) === w.address, `copy ${w.id}`);
      }
      const shown = await t.p.evaluate(() => document.querySelector('#donate').innerText);
      is(wallets.wallets.filter((w) => w.disabled).every((w) => !shown.includes(w.address)) && await t.p.locator('#asset-chips input').count() === new Set(usable.map((w) => w.asset)).size, 'paused wallets stay hidden');
      is(/CoinGecko price, 5 min old/.test(await t.text('#estimate')) && (await t.text('#estimate')).includes('network fee'), 'price age and fees', await t.text('#estimate'));
      await t.p.locator('[name=amount][value=custom]').check({ force: true });
      for (const [v, ok] of [['0', 0], ['0.99', 0], ['1', 1], ['12.50', 1], ['10000', 1], ['10001', 0], ['-5', 0], ['1e3', 0], ['', 0]]) { await t.p.fill('#custom-amount', v); await t.p.waitForTimeout(30); is((await t.text('#crypto-btn')).includes('$') === !!ok && (await t.text('#estimate')).includes('Enter an amount') === !ok, `amount "${v}"`); }
      is(!t.seen.errors.length, 'support has no errors', t.seen.errors.join()); await t.done();

      // The slow QR of the first wallet must never appear under the second.
      const [x, y] = [usable[0], usable.find((w) => w.asset !== usable[0].asset)];
      t = await open('#donate', { routes: (c) => c.route(`**/${x.qr}`, async (r) => { await new Promise((ok) => setTimeout(ok, 700)); await r.continue().catch(() => {}); }) });
      await t.p.locator('#donate').waitFor({ state: 'visible' });
      await t.p.locator(`[name=asset][value="${x.asset}"]`).check({ force: true }); await t.p.selectOption('#network', x.id);
      await t.p.locator(`[name=asset][value="${y.asset}"]`).check({ force: true });
      const now = await t.p.evaluate(() => [document.querySelector('#address').textContent, document.querySelector('#qr img')?.alt ?? '']);
      is(now[0] === y.address && !now[1].includes(`${x.asset} address`), 'old QR is cleared at once'); await t.p.waitForTimeout(1000);
      is((await t.p.locator('#qr img').getAttribute('alt')).includes(y.asset), 'late QR is ignored'); await t.done();

      const fake = (f) => (c) => c.route('**/wallets.json', (r) => r.fulfill({ contentType: 'application/json', body: JSON.stringify(f(structuredClone(wallets))) }));
      const one = async (label, f, expect, extra = {}) => { const q = await open('#donate', { routes: f && fake(f), ...extra }); await q.p.waitForTimeout(500); is(await expect(q), label, await q.text('#support')); await q.done(); };
      await one('wrong QR fingerprint is refused', (d) => { d.wallets.forEach((w) => { w.sha256 = '0'.repeat(64); }); return d; }, async (q) => (await q.text('#qr')).includes('fingerprint') && !(await q.p.locator('#qr img').count()) && (await q.text('#address')).length > 20);
      await one('unchecked QR is refused', (d) => { d.wallets.forEach((w) => { w.qr_payload_verified = false; }); return d; }, async (q) => (await q.text('#qr')).includes('hasn’t been checked'));
      await one('all wallets paused', (d) => { d.wallets.forEach((w) => { w.disabled = true; }); return d; }, async (q) => !(await q.p.isVisible('#donate')) && (await q.text('#crypto-status')).includes('couldn’t load'));
      await one('no price', null, async (q) => (await q.text('#estimate')).includes('No price right now'), { prices: null, allowErrors: true });
      t = await open('#donate', { init: () => Object.defineProperty(navigator, 'clipboard', { value: { writeText: async () => { throw new Error('denied'); } } }) });
      await t.p.locator('#donate').waitFor({ state: 'visible' }); await t.p.click('#copy'); await t.p.waitForFunction(() => document.querySelector('#copy-status').textContent);
      is((await t.text('#copy-status')).includes('Couldn’t copy') && await t.p.evaluate(() => getSelection().toString() === document.querySelector('#address').textContent), 'denied clipboard is reported'); await t.done();
      const html = readFileSync(path.join(folder, 'PerfLimiter/index.html'), 'utf8');
      for (const [url, ok] of [['https://ko-fi.com/fixture', 1], ['https://github.com/sponsors/fixture', 1], ['https://ko-fi.com.evil.example/x', 0], ['http://ko-fi.com/x', 0], ['javascript:alert(1)', 0]]) {
        t = await open('', { routes: (c) => c.route(base, (r) => r.fulfill({ contentType: 'text/html', body: html.replace('support-url" content=""', `support-url" content="${url}"`) })) }); await ready(t);
        is(await t.p.isVisible('#hosted') === !!ok && (!ok || (await t.p.getAttribute('#hosted-link', 'href')) === url), `hosted link ${url}`); await t.done();
      }
    },
    /* The "Manage one app" example: a page-only story with fixed numbers. */
    async apps() {
      const still = { reducedMotion: 'reduce' }, t = await open('', { ctx: still }), $t = (q) => t.text(q), row = (id, k) => t.p.locator(`[data-app=${id}] [data-${k}]`).textContent();
      const pick = (id) => t.p.click(`[data-app=${id}] button`), lanes = () => t.p.evaluate(() => Object.fromEntries([...document.querySelectorAll('[data-app]')].map((r) => [r.dataset.app, r.style.getPropertyValue('--stop')])));
      await t.p.locator('#bench').waitFor({ state: 'visible' }); await t.p.locator('#apps').scrollIntoViewIfNeeded();
      is(await t.p.isVisible('#ex-empty') && !(await t.p.isVisible('#ex-pane')) && await $t('#ex-count') === 'Mac limits off · no app budgets', 'apps: starts with the list, nothing set');
      is((await $t('#apps .since')).toLowerCase().includes('new in version 2.4.0') && (await $t('#bench .ex-bar')).includes('Example data'), 'apps: says the version and example');
      const before = await lanes(); await t.p.click('#ex-try'); is(await t.p.evaluate(() => document.activeElement.id) === 'ex-name' && await t.p.getAttribute('[data-app=chrome] button', 'aria-pressed') === 'true' && await row('chrome', 'state') === 'No budget', 'apps: choosing changes nothing yet');
      // Units keep the amount; the marker of the chosen app alone follows.
      await t.p.fill('#ex-cpu', '2'); await t.p.locator('.ex-units label', { hasText: 'CPU %' }).click(); const pc = await t.p.inputValue('#ex-cpu'); await t.p.locator('.ex-units label', { hasText: '% of Mac' }).click(); const share = await t.p.inputValue('#ex-cpu'); await t.p.locator('.ex-units label', { hasText: 'Cores' }).click();
      is(pc === '200' && share === '12.5' && await t.p.inputValue('#ex-cpu') === '2' && await $t('#ex-cpu-help') === '2 cores = 200% CPU = 12.5% of this Mac', 'apps: units convert there and back', [pc, share, await $t('#ex-cpu-help')].join());
      const moved = await lanes(); is(moved.chrome === '50%' && ['video', 'music', 'finder'].every((k) => moved[k] === before[k]), 'apps: only the chosen marker moves', JSON.stringify(moved));
      let wrong = ''; for (const v of ['', '0', '-1', 'abc', '99', '1.5.5', '0.05']) { await t.p.fill('#ex-cpu', v); if (await t.p.getAttribute('#ex-cpu', 'aria-invalid') !== 'true' || !(await t.p.isDisabled('#ex-apply')) || (await $t('#ex-cpu-help')).length < 8) wrong += ` [${v}]`; } is(!wrong, 'apps: a bad budget is explained and cannot be applied', wrong);
      await t.p.fill('#ex-cpu', '1.5'); await t.p.fill('#ex-mem', '-3'); is(await t.p.getAttribute('#ex-mem', 'aria-invalid') === 'true' && await t.p.isDisabled('#ex-apply'), 'apps: a bad alert too');
      await t.p.fill('#ex-mem', '4000'); await t.p.click('#ex-apply'); is(await row('chrome', 'state') === '1.5 core budget, alert at 4,000 MB' && await $t('#ex-count') === 'Mac limits off · 1 app budget' && await row('chrome', 'cpu') !== '150%', 'apps: Chrome gets its budget, use stays approximate', await row('chrome', 'cpu'));
      // Two budgets; the first one goes, the second one stays.
      const free = await row('music', 'cpu'); await pick('video'); await t.p.click('#ex-apply'); is(await row('video', 'state') === '0.5 core budget' && (await $t('#ex-status')).includes('Chrome didn’t change') && await $t('#ex-count') === 'Mac limits off · 2 app budgets', 'apps: a second budget leaves the first alone', await $t('#ex-status'));
      const kept = [await row('video', 'cpu'), await row('video', 'state')].join(); await pick('chrome'); const mem = await row('chrome', 'mem');
      await t.p.click('#ex-alert'); const high = await row('chrome', 'mem'), n = (x) => Number(x.replace(/\D/g, '')); is(await t.p.isVisible('#ex-note') && n(high) > 4000 && n(high) >= n(mem) && await row('chrome', 'cpu') !== '0%', 'apps: the alert shows and memory does not fall', `${mem} ${high}`);
      await t.p.click('#ex-alert'); is(await row('chrome', 'mem') === high, 'apps: showing it again gives the same picture');
      await t.p.click('#ex-release'); is(await row('chrome', 'state') === 'No budget' && [await row('video', 'cpu'), await row('video', 'state')].join() === kept && await row('music', 'cpu') === free && (await $t('#ex-status')).includes('Video Export keeps its 0.5 core budget'), 'apps: releasing Chrome leaves Video Export alone', await $t('#ex-status'));
      await pick('finder'); is(!(await t.p.isVisible('#ex-form')) && await t.p.isVisible('#ex-locked') && await $t('#ex-state') === 'Protected', 'apps: Finder can be seen, not limited');
      await t.p.click('#ex-reset'); is(await t.p.isVisible('#ex-empty') && JSON.stringify(await lanes()) === JSON.stringify(before) && await $t('#ex-count') === 'Mac limits off · no app budgets', 'apps: reset');
      is(!/\/s\b.*(GPU %)|GPU (percent|%)/.test(await $t('#apps')) && !/fps|battery/i.test(await $t('#apps')), 'apps: no invented GPU percentage or promise');
      is(await t.p.evaluate(() => Object.keys(localStorage).every((k) => !/app|budget/i.test(k)) && !document.cookie) && !t.seen.outside.some((u) => !u.includes('api.github.com')), 'apps: nothing stored, nothing sent', t.seen.outside.join()); await t.done();
      // Only the keyboard: choose, set, apply, release.
      const k = await open('', { ctx: still }); await k.p.locator('#bench').waitFor({ state: 'visible' }); await k.p.focus('[data-app=chrome] button'); await k.p.keyboard.press('Enter'); await k.p.focus('#ex-slide'); await k.p.keyboard.press('ArrowLeft'); is(await k.p.inputValue('#ex-cpu') === '1.25' && await k.p.getAttribute('#ex-slide', 'aria-valuetext') === '1.25 cores', 'apps: slider by keyboard');
      await k.p.focus('#ex-cpu'); await k.p.keyboard.press('Enter'); is((await k.text('#ex-status')).startsWith('Chrome: 1.25 core budget'), 'apps: Enter applies'); is(await k.p.evaluate(() => document.activeElement !== document.body), 'apps: focus is never lost'); await k.p.focus('#ex-release'); await k.p.keyboard.press('Space'); is(await k.p.evaluate(() => document.activeElement.id) === 'ex-name', 'apps: release returns focus to the app'); await k.done();
      // Narrow, zoomed, dark and light, with a budget and an alert on screen.
      await Promise.all([[320, 640], [390, 844], [720, 450], [1280, 720], [1440, 900]].flatMap(([w, h]) => ['dark', 'light'].map(async (colorScheme) => {
        const a = await open('', { ctx: { viewport: { width: w, height: h }, colorScheme, ...still } }), label = `${w} ${colorScheme}`; await a.p.click('#ex-try'); await a.p.click('#ex-apply'); await a.p.click('#ex-alert');
        const fit = await a.p.evaluate(() => ({ page: document.documentElement.scrollWidth <= innerWidth, out: [...document.querySelectorAll('#bench *')].filter((e) => { const r = e.getBoundingClientRect(); return r.width > 1 && !e.closest('.sr') && (r.right > innerWidth + 1 || r.left < -1); }).map((e) => e.id || e.className).slice(0, 3), small: [...document.querySelectorAll('#bench button:not(.textlink), #bench .ex-units label, #bench .ex-check')].filter((e) => { const r = e.getBoundingClientRect(); return r.width && r.height < 24; }).length }));
        is(fit.page && !fit.out.length && !fit.small, `apps: fits ${label}`, JSON.stringify(fit));
        if (name === 'chrome') { await a.p.evaluate(axe); const v = await a.p.evaluate(async () => (await window.axe.run(document.querySelector('#apps'), { runOnly: ['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa', 'wcag22aa'] })).violations.map((x) => `${x.id}: ${x.nodes.slice(0, 3).map((q) => q.target).join(' ')}`)); is(!v.length, `apps: accessibility ${label}`, v.join(' | ')); }
        await a.done();
      })));
      // Ways in, and back out again.
      const l = await open('', { ctx: still }); const top = () => l.p.evaluate(() => document.querySelector('#apps').getBoundingClientRect().top);
      for (const q of ['.result-link [href="#apps"]', 'header [href="#apps"]:visible', '#cpu [href="#apps"]']) { await l.p.evaluate(() => scrollTo(0, 0)); await l.p.locator(q).first().click(); await l.p.waitForTimeout(250); is(Math.abs(await top()) < 140, `apps: ${q} leads there`, String(await top())); }
      await l.p.click('#apps .linkrow a >> nth=1'); await l.p.waitForURL('**/guide.html#apps-protected'); is(await l.p.isVisible('#apps-protected'), 'apps: guide chapter opens'); await l.p.goBack(); await l.p.waitForTimeout(400); is(await l.p.locator('#bench').isVisible() && Math.abs(await top()) < 3500, 'apps: Back returns to the page'); await l.done();
      // Without scripts, and without 3D, the words stay.
      const c = await browser.newContext({ javaScriptEnabled: false }), q = await c.newPage(); await q.goto(`${base}#apps`); is(!(await q.isVisible('#bench')) && await q.isVisible('#apps h2') && await q.isVisible('#apps dl') && (await q.locator('#apps').innerText()).includes('New in version 2.4.0'), 'apps: readable without scripts'); await c.close();
      const g = await open('', { init: () => { const f = HTMLCanvasElement.prototype.getContext; HTMLCanvasElement.prototype.getContext = function (k2, ...r) { return /webgl/.test(k2) ? null : f.call(this, k2, ...r); }; } }); await g.p.locator('#bench').waitFor({ state: 'visible' }); await g.p.click('#ex-try'); await g.p.click('#ex-apply'); is((await g.text('#ex-count')).endsWith('1 app budget'), 'apps: works without 3D'); await g.done();
    },
    async keyboard() {
      const t = await open('', { ctx: { reducedMotion: 'reduce', viewport: { width: 1280, height: 800 } } }); await ready(t);
      await t.p.evaluate(() => document.querySelectorAll('main details').forEach((d) => { d.open = true; }));
      const key = name === 'webkit' ? 'Alt+Tab' : 'Tab', seen = new Set(); let hidden = '', last = 0;
      for (let i = 0; i < 160; i++) {
        await t.p.keyboard.press(key);
        const a = await t.p.evaluate(() => { const e = document.activeElement; if (!e || e === document.body) return null; const r = e.getBoundingClientRect(), s = getComputedStyle(e); e.dataset.n ??= String(Math.random()); return { n: e.dataset.n, id: e.id || e.textContent.trim().slice(0, 24), ok: r.width > 0 && r.bottom > 0 && r.top < innerHeight, ring: s.outlineStyle !== 'none' || e.matches('input,video') }; });
        if (!a) break; if (!seen.has(a.n)) last = i; seen.add(a.n); if (!a.ok || !a.ring) hidden += ` ${a.id}`;
      }
      is(seen.size > 45, 'keyboard reaches everything', String(seen.size)); is(!hidden, 'focus is always visible', hidden); await t.done();
    },
  };
  await Promise.all(Object.entries(tests).filter(([k]) => !only || only.split(',').includes(k)).map(([k, f]) => f().catch((e) => is(false, `${k} stopped`, e.message.split('\n').slice(0, 6).join(' ')))));
  console.log(`${name} ${browser.version()}: ${passed} checks passed so far, ${failed} failed`);
  await browser.close();
}
if (!only || only.split(',').includes('tour')) await tour();
server.close();
process.exit(failed ? 1 : 0);

function fansAt(t) { return t.p.evaluate(() => window.perflimiterTour.fan()); }
/* The 3D tour with normal motion, in Chrome on real graphics hardware. Without hardware these checks are reported as skipped, never as passed. */
async function tour() {
  const browser = await chromium.launch({ channel: 'chrome', args: ['--use-angle=metal', '--enable-gpu'] }), was = [passed, failed];
  const open = async (url = '', { view = [1440, 900], ctx = {}, routes, wait = true, errors = [] } = {}) => {
    const c = await browser.newContext({ viewport: { width: view[0], height: view[1] }, ...ctx }), seen = [];
    await c.route((u) => /^https?:/.test(u.protocol) && u.hostname !== '127.0.0.1', (r) => r.fulfill({ status: 200, contentType: 'application/json', headers: { 'access-control-allow-origin': '*' }, body: JSON.stringify(good) }));
    if (routes) await routes(c);
    const p = await c.newPage(); p.on('pageerror', (e) => seen.push(e.message)); p.on('console', (m) => { if (m.type() === 'error' && !errors.some((x) => m.text().includes(x))) seen.push(m.text()); });
    await p.goto(base + url, { waitUntil: 'load' }); if (wait) await p.waitForFunction(() => document.documentElement.dataset.scene === 'ready', null, { timeout: 15000 });
    const go = async (at, ms = 160) => { await p.evaluate((a) => scrollTo({ top: window.perflimiterTour.depth(a), behavior: 'instant' }), at); await p.waitForTimeout(ms); };
    const chosen = async (k) => (await p.waitForTimeout(80), p.evaluate((x) => { const n = document.querySelector(`[data-try=${x}] [aria-pressed=true]`); return n?.dataset.set; }, k));
    const place = () => p.evaluate(() => window.perflimiterTour.place());
    // A plain mouse click. Playwright's own click first scrolls the page for elements in the sticky header, which a visitor's mouse never does.
    const press = async (q) => { const r = await p.locator(q).boundingBox(); await p.mouse.click(r.x + r.width / 2, r.y + r.height / 2); };
    const still = async () => { let a = -1; for (let i = 0; i < 40; i++) { const b = await p.evaluate(() => scrollY); if (a === b) return; a = b; await p.waitForTimeout(80); } };
    const shut = () => p.waitForFunction(() => !window.perflimiterTour.book().on, null, { timeout: 5000 });
    return { p, c, seen, go, chosen, place, still, press, shut, done: async (label) => { is(!seen.length, `tour: no errors ${label}`, seen.join(' | ')); await c.close(); } };
  };
  { const c = await browser.newPage(); const hard = await c.evaluate(() => !!document.createElement('canvas').getContext('webgl2', { failIfMajorPerformanceCaveat: true })); await c.close(); if (!hard) { console.log('tour: SKIPPED, this computer offers no hardware 3D'); skipped++; await browser.close(); return; } }
  const parts = {
    async thresholds() {
      const t = await open(); const n = await t.p.evaluate(() => history.length);
      const edges = [['gpu', 0.15, '100', '80'], ['gpu', 0.21, '80', '50'], ['gpu', 0.32, '50', '30'], ['cpu', 0.45, '100', '50'], ['fans', 0.56, 'auto', '2400'], ['fans', 0.59, '2400', '3200'], ['fans', 0.62, '3200', '4200'], ['fans', 0.66, '4200', 'auto'], ['llm', 0.785, '100', '30']];
      for (const [k, at, a, b] of edges) { await t.go(at - 0.002); const x = await t.chosen(k); await t.go(at + 0.002); const y = await t.chosen(k); await t.go(at - 0.002); const z = await t.chosen(k); is(x === a && y === b && z === a, `tour: ${k} changes at ${at} and back`, [x, y, z].join()); }
      // Printed figures are always one measured row, never something in between.
      const rows = data.gpu.map((r) => `${r.power_w.toFixed(1)}|${r.gflops.toLocaleString('en-US')}`); let odd = '';
      for (let at = 0.12; at < 0.35; at += 0.006) { await t.go(at, 30); const v = await t.p.evaluate(() => ['power_w', 'gflops'].map((k) => document.querySelector(`#gpu [data-v=${k}]`).textContent).join('|')); if (!rows.includes(v)) odd += ` ${v}`; }
      is(!odd, 'tour: only measured figures while scrolling', odd);
      is(await t.p.evaluate(() => history.length) === n, 'tour: scrolling adds no history'); await t.done('thresholds');
    },
    async moving() {
      const t = await open(); await t.go(0.26, 300);
      await t.p.click('[data-step="1"]'); await t.still(); is(await t.p.evaluate(() => location.hash) === '#cpu' && Math.abs(await t.place() - 0.428) < 0.01 && await t.p.evaluate(() => document.activeElement.closest('#cpu') !== null), 'tour: next goes to CPU and moves focus', String(await t.place()));
      await t.press('.links [data-index]'); await t.p.click('#index li [href="#hand-back"]'); await t.shut(); await t.still(); await t.p.waitForTimeout(200);
      is(Math.abs(await t.place() - 0.876) < 0.01 && !(await t.p.evaluate(() => document.querySelector('#index').open)), 'tour: chapter list jumps far', String(await t.place()));
      await t.p.goBack(); await t.still(); await t.p.waitForTimeout(500); is(await t.p.evaluate(() => location.hash) === '#cpu' && Math.abs(await t.place() - 0.428) < 0.03, 'tour: Back returns to CPU', String(await t.place()));
      await t.p.goForward(); await t.still(); await t.p.waitForTimeout(500); is(Math.abs(await t.place() - 0.876) < 0.03, 'tour: Forward works', String(await t.place()));
      await t.press('.links [data-index]'); is(await t.p.evaluate(() => document.querySelector('#index').contains(document.activeElement) && document.activeElement.getAttribute('aria-current') === 'location'), 'tour: list opens at the current chapter');
      await t.p.keyboard.press('Escape'); await t.shut(); is(await t.p.evaluate(() => !document.querySelector('#index').open && document.activeElement.matches('[data-index]')), 'tour: Escape closes the list and gives focus back');
      await t.go(0, 400); await t.p.click('[data-spot=fans]'); await t.still(); await t.p.waitForTimeout(450); is(Math.abs(await t.place() - 0.553) < 0.01, 'tour: the fan itself opens Fans', String(await t.place()));
      await t.done('moving');
      const d = await open('#local-ai'); await d.p.waitForTimeout(400); is(Math.abs(await d.place() - 0.757) < 0.02, 'tour: address opens Local AI', String(await d.place())); await d.done('address');
      const s = await open('?workload=llm&level=30#demo'); await s.p.locator('#lab').waitFor({ state: 'visible' }); await s.p.waitForTimeout(400); is(await s.p.isChecked('[name=workload][value=llm]') && await s.p.evaluate(() => { const r = document.querySelector('#demo').getBoundingClientRect(); return r.top > -10 && r.top < 260; }), 'tour: shared local AI result lands on the example'); await s.done('shared link');
    },
    async collection() {
      await Promise.all([[1440, 900], [390, 844]].map(async (view) => {
        const t = await open('', { view, ctx: view[0] < 700 ? { hasTouch: true } : {} }), label = view.join('x'), book = () => t.p.evaluate(() => window.perflimiterTour.book()), ready5 = () => t.p.waitForFunction(() => { const b = window.perflimiterTour.book(); return b.on && b.open === 1 && !b.go && b.at === b.sel; }, null, { timeout: 5000 });
        const launch = async () => { const o = t.p.locator('[data-index]:visible'); await (view[0] < 700 ? o.last().tap() : t.press('.links [data-index]')); };
        await t.go(0.26, 700); const y = await t.p.evaluate(() => scrollY), n = await t.p.evaluate(() => document.querySelectorAll('canvas').length); await launch(); await t.p.waitForTimeout(60);
        is((await book()).id === 0 && (await book()).go > 0.5, `chapters: opens out of the chapter in view ${label}`); await ready5();
        is(await t.p.evaluate(() => document.querySelector('#index #scene') !== null) && await t.p.evaluate(() => document.querySelectorAll('canvas').length) === n, `chapters: one canvas, moved ${label}`);
        // At rest the front plate is on screen and clear of the words.
        const near = await t.p.evaluate(() => { const q = window.perflimiterTour.book().plate, b = document.querySelector('#plate-front').getBoundingClientRect(), xs = q.map((v) => v[0]), ys = q.map((v) => v[1]); return { on: Math.min(...xs) > 0 && Math.max(...xs) < innerWidth && Math.min(...ys) > 0, clear: Math.min(...xs) > document.querySelector('.front-go').getBoundingClientRect().right || Math.max(...ys) < b.top }; }); is(near.on && near.clear, `chapters: the front plate is clear ${label}`, JSON.stringify(near));
        for (const want of [1, 2]) { await t.p.keyboard.press('ArrowRight'); is(await t.p.evaluate((i) => document.activeElement === document.querySelectorAll('#index [data-plate]')[i], want), `chapters: arrows browse ${label}`); }
        is((await t.p.textContent('#plate-front .front-h')) === 'Choose a fixed speed.' && await t.p.getAttribute('.front-go', 'href') === '#fans', `chapters: words follow the plate ${label}`); await ready5();
        await t.p.waitForTimeout(150); const still = await t.p.evaluate(() => window.perflimiterTour.drawn()); await t.p.waitForTimeout(400); is(still === await t.p.evaluate(() => window.perflimiterTour.drawn()), `chapters: drawing stops at rest ${label}`);
        await t.p.evaluate(axe); const v = await t.p.evaluate(async () => (await window.axe.run(document.querySelector('#index'), { runOnly: ['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa', 'wcag22aa'] })).violations.map((x) => `${x.id}: ${x.nodes.slice(0, 3).map((q) => q.target).join(' ')}`)); is(!v.length, `chapters: accessibility ${label}`, v.join(' '));
        // Turned round half way: Escape during the entry goes back to the collection, a second one back to the page.
        await t.p.keyboard.press('Enter'); await t.p.waitForTimeout(220); const half = (await book()).go; await t.p.keyboard.press('Escape'); await ready5(); is(half > 0.1 && half < 1 && (await book()).on, `chapters: an entry can be turned round ${label}`, String(half));
        await t.p.keyboard.press('Escape'); await t.shut(); await t.p.waitForTimeout(200); is(Math.abs(await t.p.evaluate(() => scrollY) - y) < 2 && await t.p.evaluate(() => document.activeElement.matches('[data-index]') && document.querySelector('.stage #scene') !== null), `chapters: Escape restores place and focus ${label}`, `${y} ${await t.p.evaluate(() => scrollY)}`);
        await launch(); await ready5(); await t.p.goBack(); await t.shut(); await t.p.waitForTimeout(200); is(Math.abs(await t.p.evaluate(() => scrollY) - y) < 2, `chapters: Back restores the place ${label}`);
        await launch(); await ready5(); await t.p.click('.close-index'); await t.shut(); await t.p.waitForTimeout(200); is(Math.abs(await t.p.evaluate(() => scrollY) - y) < 2, `chapters: Close restores the place ${label}`);
        // The plate itself opens its chapter.
        await launch(); await ready5(); await t.p.click('[data-turn="1"]'); await ready5(); const mid = await t.p.evaluate(() => { const q = window.perflimiterTour.book().plate; return [q.reduce((s, a) => s + a[0], 0) / 4, q.reduce((s, a) => s + a[1], 0) / 4]; });
        await (view[0] < 700 ? t.p.touchscreen.tap(...mid) : t.p.mouse.click(...mid)); await t.shut(); await t.p.waitForTimeout(200); is(await t.p.evaluate(() => location.hash === '#cpu' && document.activeElement.id === 'cpu-h') && Math.abs(await t.place() - 0.428) < 0.01, `chapters: a plate opens its chapter ${label}`, `${await t.place()}`);
        await t.p.goBack(); await t.still(); await t.p.waitForTimeout(700); is(Math.abs(await t.p.evaluate(() => scrollY) - y) < 2, `chapters: Back from the chapter returns to the start ${label}`);
        await t.go(0.5, 300); await launch(); await ready5(); await t.p.click('.index-more [href="#install"]'); await t.shut(); is(await t.p.evaluate(() => Math.abs(document.querySelector('#install').getBoundingClientRect().top) < 140), `chapters: other links work ${label}`); await t.done(`collection ${label}`);
      }));
      // The last frame of the plate and the first frame of the chapter show the same picture.
      const t = await open(); let worst = 0, where = '';
      for (const id of ['gpu', 'cpu', 'fans', 'local-ai', 'hand-back']) {
        const off = await t.p.evaluate(async (id) => { const T = window.perflimiterTour, c = document.querySelector('#scene'), grab = () => { const o = document.createElement('canvas'); o.width = 360; o.height = 225; const x = o.getContext('2d', { willReadFrequently: true }); x.drawImage(c, 0, 0, 360, 225); return x.getImageData(0, 0, 360, 225).data; };
          const [a, b] = T.handoff(id, grab); let sum = 0; for (let i = 0; i < a.length; i += 4) sum += Math.abs(a[i] - b[i]) + Math.abs(a[i + 1] - b[i + 1]) + Math.abs(a[i + 2] - b[i + 2]); return sum / (a.length * 0.75); }, id);
        if (off > worst) { worst = off; where = id; }
      }
      is(worst < 0.1, 'chapters: plate and chapter meet in the same picture', `${worst.toFixed(2)} of 255 at ${where}`); await t.done('handoff');
    },
    async comparison() {
      await Promise.all([[1440, 900], [390, 844]].map(async (view) => {
        const t = await open('', { view }), label = view.join('x'), v = () => t.p.evaluate(() => window.perflimiterTour.versus()); await t.go(0.26, 700);
        await t.p.click('[data-compare]'); await t.p.waitForTimeout(900); is((await v()).on && (await v()).k > 0.99 && await t.p.isVisible('#divider') && await t.p.getAttribute('[data-compare]', 'aria-expanded') === 'true', `compare: a click pins it ${label}`);
        const before = await t.p.evaluate(() => [...document.querySelectorAll('#gpu [data-v]')].map((n) => n.textContent).join()); await t.p.focus('#divider'); for (let i = 0; i < 5; i++) await t.p.keyboard.press('ArrowLeft'); is(await t.p.inputValue('#divider') === '57' && Math.abs((await v()).at - 0.57) < 1e-6, `compare: keys move the line ${label}`);
        const r = await t.p.locator('#divider').boundingBox(); await t.p.mouse.move(r.x + 22 + (r.width - 44) * 0.57, r.y + r.height / 2); await t.p.mouse.down(); await t.p.mouse.move(r.x + 22 + (r.width - 44) * 0.8, r.y + r.height / 2, { steps: 6 }); await t.p.mouse.up(); is(Math.abs((await v()).at - 0.8) < 0.03, `compare: so does dragging ${label}`, String((await v()).at));
        is(before === await t.p.evaluate(() => [...document.querySelectorAll('#gpu [data-v]')].map((n) => n.textContent).join()), `compare: moving the line invents no figures ${label}`);
        const hidden = await t.p.evaluate(() => { const box = (q) => document.querySelector(q).getBoundingClientRect(), a = box('[data-compare]'), b = box('#gpu .copy .kicker'), h = box('.site-head'), s = box('.side'); return innerWidth > 900 ? a.left > box('#gpu .copy').right - 1 : a.bottom <= b.top + 1 && s.top >= h.bottom - 1; }); is(hidden, `compare: covers no text ${label}`);
        await t.p.click('[data-try=gpu] [data-set="30"]'); is((await v()).on && (await t.p.textContent('#versus .side')) === 'GPU 30%', `compare: follows a new setting ${label}`);
        await t.p.keyboard.press('Escape'); await t.p.waitForTimeout(1100); is(!(await v()).on && (await v()).k === 0 && !(await t.p.isVisible('#divider')), `compare: Escape closes it ${label}`);
        await t.p.click('[data-compare]'); await t.p.waitForTimeout(900); await t.p.evaluate(() => document.querySelector('.rail .all').click()); await t.p.waitForTimeout(1200); await t.p.evaluate(() => { const T = window.perflimiterTour; window.first = null; const f = () => { if (T.book().on) requestAnimationFrame(f); else window.first = T.versus().k; }; f(); document.querySelector('#index li [href="#fans"]').click(); }); await t.p.waitForFunction(() => window.first !== null); is(await t.p.evaluate(() => window.first) === 0, `compare: is gone in the first frame of the next chapter ${label}`); await t.go(0.26, 500);
        await t.p.click('[data-compare]'); await t.go(0.48, 700); is(!(await v()).on, `compare: leaving the chapter closes it ${label}`); await t.go(0.26); await t.p.click('[data-try=gpu] [data-reset]'); await t.p.waitForTimeout(200); is(!(await t.p.isVisible('[data-compare]')), `compare: nothing to compare with limits off ${label}`); await t.done(`comparison ${label}`);
      }));
      const s = await open('', { ctx: { reducedMotion: 'reduce' }, wait: false }); await s.p.locator('[data-compare]').scrollIntoViewIfNeeded(); await s.p.click('[data-compare]'); is(await s.p.isVisible('#versus table') && (await s.text?.('#versus table') ?? await s.p.innerText('#versus table')).includes('2,382'), 'compare: two columns in the simple view');
      await s.p.click('[data-try=gpu] [data-set="80"]'); const c = await s.p.innerText('#versus table'); is(c.includes('GPU 80%') && c.includes('53.2') && c.includes('2,240'), 'compare: and they follow the setting', c);
      await s.p.evaluate(() => scrollTo(0, 0)); await s.press('.links [data-index]'); await s.p.keyboard.press('ArrowRight'); is(await s.p.evaluate(() => document.querySelector('#peek').src.includes('plate-cpu')) && await s.p.isVisible('#peek'), 'chapters: pictures in the simple view'); await s.p.goBack(); await s.p.waitForTimeout(200); is(await s.p.evaluate(() => !document.querySelector('#index').open && document.activeElement.matches('[data-index]')), 'chapters: Back closes the simple list'); await s.done('simple comparison');
    },
    /* A change of window, view or mind must never cost the visitor their chapter or their keyboard position. */
    async staying() {
      const at = (t, p) => t.place().then((x) => Math.abs(x - p) < 0.03), on = (p) => p.evaluate(() => { const e = document.activeElement; return e !== document.body && !!e.offsetParent; }), list = (t) => t.p.waitForFunction(() => { const b = window.perflimiterTour.book(); return b.on && b.open === 1 && !b.reach && b.go <= 0; });
      const chapterInView = (p, id) => p.evaluate((i) => { const r = document.getElementById(i).getBoundingClientRect(); return !document.documentElement.classList.contains('live') && r.top < innerHeight * 0.6 && r.bottom > innerHeight * 0.3; }, id);
      await Promise.all([async () => {
        const t = await open('', { view: [820, 1180] }); await t.go(0.757, 400); await t.p.evaluate(() => document.querySelector('.rail .all').click()); await list(t); await t.p.setViewportSize({ width: 1180, height: 820 }); await t.p.waitForTimeout(500);
        await t.p.keyboard.press('Escape'); await t.shut(); await t.p.waitForTimeout(400); is(await at(t, 0.757) && await on(t.p), 'stay: turning a tablet with the list open keeps the chapter', String(await t.place()));
        await t.done('turned');
      }, async () => {
        const t = await open('#fans'); await t.p.waitForTimeout(500); await t.p.setViewportSize({ width: 1000, height: 500 }); await t.p.waitForTimeout(500); is(await chapterInView(t.p, 'fans'), 'stay: a low window shows the same chapter in the simple view');
        await t.p.setViewportSize({ width: 1440, height: 900 }); await t.p.waitForTimeout(700); is(await t.p.evaluate(() => document.documentElement.classList.contains('live')) && Math.abs(await t.place() - 0.553) < 0.12, 'stay: and the tour takes it back', String(await t.place()));
        await t.p.emulateMedia({ reducedMotion: 'reduce' }); await t.p.waitForTimeout(500); is(await chapterInView(t.p, 'fans'), 'stay: asking for reduced motion keeps the chapter'); await t.done('view changes');
      }, async () => {
        const t = await open(); await t.go(0.26, 400); await t.press('.links [data-index]'); await list(t); await t.p.setViewportSize({ width: 1000, height: 500 }); await t.p.waitForTimeout(600);
        is(await chapterInView(t.p, 'gpu') && await on(t.p) && !(await t.p.evaluate(() => document.querySelector('#index').open || document.documentElement.classList.contains('reading') || history.state?.chapters)), 'stay: a view change closes the list and leaves nothing behind'); await t.done('list and view');
      }, async () => {
        const t = await open(); await t.go(0.26, 400); const y = await t.p.evaluate(() => scrollY); await t.press('.links [data-index]'); await list(t); await t.p.keyboard.press('Escape'); await t.p.waitForTimeout(100); await t.p.keyboard.press('Escape'); await t.p.waitForTimeout(60);
        is(await t.p.evaluate(() => { const b = window.perflimiterTour.book(); return b.on ? document.querySelector('#index').open : !!document.querySelector('.stage #scene') && !document.documentElement.classList.contains('reading'); }), 'stay: a second Escape finishes at once'); await t.p.waitForTimeout(300); is(Math.abs(await t.p.evaluate(() => scrollY) - y) < 2 && await on(t.p), 'stay: at the same place, with the keyboard');
        await t.press('.links [data-index]'); await list(t); await t.p.evaluate(() => history.back()); await t.p.waitForTimeout(120); await t.p.evaluate(() => history.forward()); await t.p.waitForTimeout(1300); is(await t.p.evaluate(() => window.perflimiterTour.book().on === !!history.state?.chapters && window.perflimiterTour.book().on === document.querySelector('#index').open), 'stay: Back then Forward leaves list and history in step');
        if ((await t.p.evaluate(() => window.perflimiterTour.book().on))) { await t.p.keyboard.press('Escape'); await t.shut(); }
        await t.press('.links [data-index]'); await list(t); await t.p.focus('.index-more [href="#film"]'); await t.p.keyboard.press('Enter'); await t.shut(); await t.p.waitForTimeout(200); is(await t.p.evaluate(() => document.querySelector('#film').contains(document.activeElement)), 'stay: a link in the list takes the keyboard along');
        await t.p.keyboard.press('Tab'); await t.p.waitForTimeout(400); is(await t.p.evaluate(() => scrollY > document.querySelector('#film').getBoundingClientRect().top + scrollY - innerHeight), 'stay: and Tab goes on from there'); await t.done('escape');
      }, async () => {
        const t = await open('', { view: [390, 844] }); await t.go(0.26, 300); await t.p.click('.menu summary'); await t.p.click('.menu [data-index]'); await list(t); await t.p.keyboard.press('Escape'); await t.shut(); await t.p.waitForTimeout(200); is(await on(t.p) && await t.p.evaluate(() => document.activeElement.matches('.menu summary')), 'stay: the menu button gets the keyboard back'); await t.done('menu');
      }, async () => {
        const t = await open('', { view: [1024, 768] }); await t.go(0.26, 400); await t.p.click('[data-compare]'); await t.p.waitForTimeout(1000); const [a, b] = await t.p.evaluate(() => [document.querySelector('#divider').getBoundingClientRect().right, Math.max(...[...document.querySelectorAll('#gpu .copy dd')].map((n) => { const r = document.createRange(); r.selectNodeContents(n); return r.getBoundingClientRect().right; })) - document.querySelector('#divider').getBoundingClientRect().left]);
        is(a - 22 <= 1014 && b < 0, 'stay: the comparison fits a tablet window', `${a} ${b}`); await t.done('narrow');
      }, async () => {
        const t = await open('', { ctx: { reducedMotion: 'reduce' }, wait: false }); await t.p.waitForTimeout(400); const seen = (q) => t.p.evaluate((x) => { const i = document.querySelector(`#${x} .still img`); return `${i.getAttribute('src')} ${i.alt}`; }, q);
        await t.p.click('[data-compare]'); await t.p.click('[data-try=gpu] [data-set="100"]'); is((await seen('gpu')).match(/gpu-100.*silver/) && !(await t.p.isVisible('#versus table')) && await t.p.getAttribute('[data-compare]', 'aria-expanded') === 'false', 'simple: limits off changes picture and description, and closes the comparison', await seen('gpu'));
        await t.p.click('[data-try=gpu] [data-set="30"]'); is((await seen('gpu')).includes('gpu-30') && (await seen('gpu')).includes('30% of its outline, throughput 62%'), 'simple: descriptions carry the measured shares', await seen('gpu'));
        await t.p.click('[data-try=llm] [data-set="100"]'); is((await seen('local-ai')).match(/local-ai-100.*complete/), 'simple: Local AI has its own picture with limits off', await seen('local-ai')); await t.done('simple');
      }].map((f) => f()));
      const c = await browser.newContext({ javaScriptEnabled: false, viewport: { width: 390, height: 844 } }), p = await c.newPage(); await p.goto(base); is(await p.locator('.site-head').evaluate((n) => getComputedStyle(n, '::before').opacity).catch(() => '1') === '1', 'without JavaScript the header has its background'); await c.close();
    },
    async ending() {
      await Promise.all([[1440, 900], [390, 844]].map(async (view) => {
        const t = await open('?workload=llm&level=30#demo.', { view }); await t.p.locator('#lab').waitFor({ state: 'visible' }); await t.p.waitForTimeout(500);
        const over = () => t.p.evaluate(() => { const end = document.querySelector('#demo').getBoundingClientRect().top; return Math.max(...['#rail', '#hud', '#stage'].map((q) => Math.min(document.querySelector(q).getBoundingClientRect().bottom, document.querySelector('.tour').getBoundingClientRect().bottom + (q === '#rail' ? 1e4 : 0)))) - end; });
        is(await t.p.evaluate(() => location.hash === '#demo' && Math.abs(document.querySelector('#demo').getBoundingClientRect().top) < 120), `tour: a link with a stray full stop finds its section ${view[0]}`, String(await t.p.evaluate(() => scrollY)));
        is(await over() < 2, `tour: nothing covers the results ${view[0]}`, String(await over())); await t.p.mouse.wheel(0, 300); await t.p.waitForTimeout(500); is(await over() < 2, `tour: nor after scrolling on ${view[0]}`, String(await over()));
        await t.go(1, 500); is(await t.p.isVisible('#rail'), `tour: the bar is there at the end ${view[0]}`); await t.done('ending');
      }));
    },
    async holding() {
      const t = await open(); await t.go(0.26, 300);
      const top = () => t.p.evaluate(() => document.querySelector('#gpu-title, #gpu h2').getBoundingClientRect().top), h = await top(); await t.p.click('[data-try=gpu] [data-set="30"]'); await t.p.waitForTimeout(150); is(Math.abs(await top() - h) < 1.5, 'tour: choosing a setting moves no text', `${h} ${await top()}`); is(await t.chosen('gpu') === '30' && await t.p.isVisible('[data-try=gpu] [data-resume]'), 'tour: a chosen setting holds');
      await t.p.mouse.wheel(0, 60); await t.p.waitForTimeout(250); await t.go(0.17); is(await t.chosen('gpu') === '30' && (await t.p.textContent('#gpu [data-v=power_w]')) === '20.1', 'tour: and survives scrolling');
      await t.p.click('[data-try=gpu] [data-resume]'); is(await t.chosen('gpu') === '80' && !(await t.p.isVisible('[data-try=gpu] [data-resume]')), 'tour: Resume tour follows the page again');
      await t.p.click('[data-try=gpu] [data-set="50"]'); await t.p.click('[data-try=gpu] [data-reset]'); is(await t.chosen('gpu') === '100', 'tour: Reset example turns limits off');
      await t.go(0.44); await t.go(0.26); is(await t.chosen('gpu') === '50', 'tour: leaving the chapter ends the hold');
      await t.go(0.553, 300); await t.p.focus('[data-try=fans] [data-set="4200"]'); await t.p.keyboard.press('Enter'); is(await t.chosen('fans') === '4200', 'tour: fan target by keyboard'); await t.p.waitForTimeout(500);
      const a = await t.p.evaluate(() => window.perflimiterTour.fan()); await t.p.waitForTimeout(300); is(await t.p.evaluate(() => window.perflimiterTour.fan()) > a, 'tour: the fans turn at a chosen target'); await t.done('holding');
    },
    async resting() {
      const t = await open();
      // Where no blade can be seen, an idle page draws nothing. At the top, in CPU and in Fans the blades keep turning; "turning" below checks those.
      for (const at of [0.26, 0.8, 0.9, 1]) { await t.go(at, at === 0.8 ? 5200 : 1900); const a = await t.p.evaluate(() => window.perflimiterTour.drawn()); await t.p.waitForTimeout(500); const b = await t.p.evaluate(() => window.perflimiterTour.drawn()); is(a === b, `tour: drawing stops when nothing moves at ${at}`, `${b - a} frames`); }
      await t.p.locator('#faq').scrollIntoViewIfNeeded(); await t.p.waitForTimeout(400); const a = await t.p.evaluate(() => window.perflimiterTour.drawn()); await t.p.mouse.wheel(0, 200); await t.p.waitForTimeout(500); is(a === await t.p.evaluate(() => window.perflimiterTour.drawn()), 'tour: nothing is drawn further down the page');
      await t.go(0.6, 500); const p1 = await t.place(); await t.p.setViewportSize({ width: 1180, height: 760 }); await t.p.waitForTimeout(500); is(Math.abs(await t.place() - p1) < 0.02 && await t.p.evaluate(() => document.documentElement.scrollWidth <= innerWidth), 'tour: resizing keeps the place', `${p1} ${await t.place()}`); await t.done('resting');
    },
    /* The fans turn by themselves from the first picture on, follow the page's speed, never turn back and rest where nobody sees them. */
    async turning() {
      const fans = (t) => t.p.evaluate(() => ({ a: window.perflimiterTour.fan(), ...window.perflimiterTour.turning(), n: window.perflimiterTour.drawn() }));
      const share = (p, A, B, box) => p.evaluate(async ([a, b, x]) => { const px = async (s) => { const i = new Image(); i.src = `data:image/png;base64,${s}`; await i.decode(); const c = new OffscreenCanvas(i.width, i.height), g = c.getContext('2d'); g.drawImage(i, 0, 0); return g.getImageData(...x).data; }; const m = await px(a), n = await px(b); let c = 0; for (let i = 0; i < m.length; i += 4) if (Math.abs(m[i] - n[i]) + Math.abs(m[i + 1] - n[i + 1]) + Math.abs(m[i + 2] - n[i + 2]) > 24) c++; return c; }, [A.toString('base64'), B.toString('base64'), box]);
      await Promise.all([['', [1440, 900], [1180, 620, 200, 100], [700, 560, 60, 200]], ['#fans', [1440, 900], [980, 330, 400, 400], [700, 700, 60, 100]], ['', [390, 844], [270, 550, 90, 60], [20, 520, 180, 120]], ['#fans', [390, 844], [40, 80, 160, 130], [270, 135, 60, 25]]].map(async ([url, view, blades, calm]) => {
        // A first visit without any input. Real pixels: the blades change, a part that stands still doesn't.
        const c = await browser.newContext({ viewport: { width: view[0], height: view[1] } }), p = await c.newPage(), t = { p }, label = `${url || 'top'} ${view.join('x')}`; await c.route((u) => /^https?:/.test(u.protocol) && u.hostname !== '127.0.0.1', (r) => r.abort());
        const s = await c.newCDPSession(p); await s.send('Network.setCacheDisabled', { cacheDisabled: true }); const start = Date.now(); await p.goto(base + url, { waitUntil: 'commit' });
        for (const sec of [1, 5, 10]) {
          await p.waitForTimeout(Math.max(0, sec * 1000 - (Date.now() - start))); if (sec === 1) await p.waitForFunction(() => document.documentElement.dataset.scene === 'ready', null, { timeout: 8000 }).then(() => p.waitForTimeout(550));
          const x = await fans(t), A = await p.screenshot(); await p.waitForTimeout(300); const B = await p.screenshot(), y = await fans(t), moved = await share(p, A, B, blades), rest = await share(p, A, B, calm);
          is(y.a > x.a && moved > 60, `turning: untouched after ${sec} s ${label}`, `${moved} pixels, ${(y.a - x.a).toFixed(2)} rad`); is(rest === 0, `turning: other parts stand still ${label}`, `${rest} pixels`);
        }
        await c.close();
      }));
      await Promise.all([async () => {
        // Speed: rest, a fast scroll, and the way back to rest.
        const t = await open('#fans'); await t.p.waitForTimeout(900); await t.p.click('[data-try=fans] [data-set="2400"]'); await t.p.waitForTimeout(2600); const rest = await fans(t);
        is(rest.on && Math.abs(rest.v - 2.4) < 0.05, 'turning: rests at the speed of the setting', JSON.stringify(rest)); await t.p.mouse.move(1000, 500); let top = 0, back = false, a = rest.a;
        for (let i = 0; i < 14; i++) { await t.p.mouse.wheel(0, i < 8 ? 90 : -90); await t.p.waitForTimeout(35); const f = await fans(t); top = Math.max(top, f.v); if (f.a < a) back = true; a = f.a; }
        is(top > 2.4 * 1.25 && top <= 7.2, 'turning: faster while the page moves', String(top)); is(!back, 'turning: forwards in both directions of the page');
        await t.p.waitForTimeout(350); const mid = (await fans(t)).v; is(mid > 2.45 && mid < top, 'turning: runs down, not off', String(mid)); await t.p.waitForTimeout(5200); is(Math.abs((await fans(t)).v - 2.4) < 0.06, 'turning: back to the resting speed', String((await fans(t)).v));
        // Every setting has its own speed, also after ten seconds.
        const speeds = []; for (const v of ['auto', '2400', '3200', '4200']) { await t.p.click(`[data-try=fans] [data-set="${v}"]`); await t.p.waitForTimeout(2300); const x = await fans(t); await t.p.waitForTimeout(400); const y = await fans(t); speeds.push(y.v); is(y.a > x.a, `turning: ${v} turns`); }
        is([0.7, 2.4, 3.5, 4.8].every((v, i) => Math.abs(speeds[i] - v) < 0.06), 'turning: four settings, four speeds', speeds.join()); await t.p.waitForTimeout(6000); is(Math.abs((await fans(t)).v - 4.8) < 0.03, 'turning: a chosen speed stays');
        // Reset, Resume, then a link and Back: no burst from a jump.
        await t.p.click('[data-try=fans] [data-reset]'); await t.p.waitForTimeout(2300); is(Math.abs((await fans(t)).v - 0.7) < 0.03, 'turning: Reset example goes back to Auto');
        await t.p.evaluate(() => { window.top_ = 0; const f = () => { window.top_ = Math.max(window.top_, window.perflimiterTour.turning().v); requestAnimationFrame(f); }; f(); scrollTo({ top: 0, behavior: 'instant' }); }); await t.p.waitForTimeout(500); is(await t.p.evaluate(() => window.top_) < 0.9, 'turning: a jump is not a movement', String(await t.p.evaluate(() => window.top_))); await t.done('speeds');
      }, async () => {
        // The pause button: found by its name, works with the keyboard, is remembered, and starts again.
        const t = await open(''); const b = t.p.getByRole('button', { name: 'Pause motion' }); is(await b.isVisible(), 'pause: the button is on the first screen'); await b.focus(); await t.p.keyboard.press('Enter'); await t.p.waitForTimeout(700);
        const x = await fans(t); await t.p.waitForTimeout(500); let y = await fans(t); is(x.a === y.a && x.n === y.n, 'pause: fans and drawing stop'); await t.p.mouse.move(900, 500); await t.p.mouse.wheel(0, 300); await t.p.waitForTimeout(400); y = await fans(t); is(y.a === x.a && y.n > x.n, 'pause: the page still moves the camera');
        await t.p.reload(); await t.p.waitForFunction(() => document.documentElement.dataset.scene === 'ready'); await t.p.waitForTimeout(700); is((await fans(t)).a === 0.3 && await t.p.getByRole('button', { name: 'Play motion' }).isVisible(), 'pause: remembered'); await t.p.getByRole('button', { name: 'Play motion' }).click(); await t.p.evaluate(() => scrollTo(0, 0)); await t.p.waitForTimeout(500); is((await fans(t)).a > 0.31, 'pause: and off again'); await t.done('pause');
      }, async () => {
        // No drawing for fans nobody sees: results, support, footer, behind the enlarged picture, in a hidden tab. No leap of the angle afterwards.
        const t = await open(''); for (const q of ['#demo', '#donate', 'footer']) { await t.p.evaluate((x) => document.querySelector(x).scrollIntoView({ behavior: 'instant' }), q); await t.p.waitForTimeout(700); const x = await fans(t); await t.p.waitForTimeout(500); const y = await fans(t); is(x.n === y.n && x.a === y.a, `turning: nothing is drawn at ${q}`, `${y.n - x.n}`); }
        await t.p.evaluate(() => scrollTo({ top: 0, behavior: 'instant' })); await t.p.waitForTimeout(500); const s = await fans(t); await t.p.waitForTimeout(300); is((await fans(t)).a > s.a, 'turning: and goes on back at the top');
        await t.p.evaluate(() => document.querySelector('#viewer').showModal()); await t.p.waitForTimeout(300); const x = await fans(t); await t.p.waitForTimeout(500); is((await fans(t)).n === x.n, 'turning: rests behind a window'); await t.p.evaluate(() => document.querySelector('#viewer').close()); await t.p.waitForTimeout(300); is((await fans(t)).a > x.a, 'turning: goes on when it closes');
        await t.p.evaluate(() => { Object.defineProperty(document, 'hidden', { configurable: true, get: () => true }); document.dispatchEvent(new Event('visibilitychange')); }); await t.p.waitForTimeout(200); const h = await fans(t); await t.p.waitForTimeout(1500); is((await fans(t)).n === h.n, 'turning: rests in a hidden tab');
        const leap = await t.p.evaluate(() => { delete document.hidden; const a = window.perflimiterTour.fan(); document.dispatchEvent(new Event('visibilitychange')); return new Promise((ok) => requestAnimationFrame(() => requestAnimationFrame(() => ok(window.perflimiterTour.fan() - a)))); }); is(leap >= 0 && leap < 0.1, 'turning: no leap after the pause', String(leap));
        await t.p.evaluate(() => document.querySelector('#player').dispatchEvent(new Event('play'))); await t.p.waitForTimeout(200); const f = await fans(t); await t.p.waitForTimeout(400); is((await fans(t)).a === f.a, 'turning: rests while a film plays'); await t.p.mouse.move(900, 500); await t.p.mouse.wheel(0, 200); await t.p.waitForTimeout(300); is((await fans(t)).n > f.n, 'turning: the page still answers then'); await t.done('unseen');
      }].map((f) => f()));
    },
    /* First visits: nothing jumps, nothing waits for the model or the figures, and the first pass through the tour is a full one. */
    async first() {
      const D = '?workload=llm&level=30#demo', slow = (what, ms) => (c) => c.route(what, async (r) => { await new Promise((ok) => setTimeout(ok, ms)); await r.continue().catch(() => { /* page closed */ }); });
      const log = () => { window.shifts = 0; new PerformanceObserver((l) => { for (const e of l.getEntries()) window.shifts += e.value; }).observe({ type: 'layout-shift', buffered: true }); };
      await Promise.all([[1440, 900], [1280, 720], [980, 740], [390, 844], [844, 390]].map(async (view) => {
        // The shared comparison: heading under the header at once, no shift, exact figures, also with late figures.
        for (const late of [0, 900]) {
          const c = await browser.newContext({ viewport: { width: view[0], height: view[1] } }), p = await c.newPage(); await c.route((u) => /^https?:/.test(u.protocol) && u.hostname !== '127.0.0.1', (r) => r.abort()); if (late) await slow('**/benchmarks.json', late)(c); await p.addInitScript(log); await p.goto(base + D, { waitUntil: 'load' }); await p.waitForTimeout(120);
          const top = () => p.evaluate(() => Math.round(document.querySelector('#demo').getBoundingClientRect().top - document.querySelector('.site-head').getBoundingClientRect().bottom)), a = await top(); await p.locator('#lab').waitFor({ state: 'visible' }); await p.waitForFunction(() => !document.querySelector('#lab').hidden); await p.waitForTimeout(700);
          const r = await p.evaluate(() => ({ shift: window.shifts, w: document.querySelector('[name=workload]:checked').value, l: document.querySelector('#level-out').textContent, bars: [...document.querySelectorAll('#bars strong')].map((n) => n.textContent).join(' '), full: [...document.querySelectorAll('#bars .now b')].map((n) => Math.round(n.getBoundingClientRect().width / n.parentNode.clientWidth * 100)).join() }));
          is(Math.abs(a) < 4 && a === await top(), `first: the heading stands under the header ${view} ${late}`, `${a} ${await top()}`); is(r.shift < 0.02, `first: nothing shifts ${view} ${late}`, String(r.shift)); is(r.w === 'llm' && r.l === '30%' && r.bars === '86.0 W 66.2 W 138.7 tokens/s 132.9 tokens/s 1,576 tokens/s 1,132 tokens/s' && r.full === '77,96,72', `first: the linked comparison ${view} ${late}`, JSON.stringify(r)); await c.close();
        }
      }));
      await Promise.all([async () => {
        // The bars grow once and end at once on use. The figures are final from the start.
        const c = await browser.newContext({ viewport: { width: 1440, height: 900 } }), p = await c.newPage(); await c.route((u) => /^https?:/.test(u.protocol) && u.hostname !== '127.0.0.1', (r) => r.abort());
        await p.addInitScript(() => { window.grown = []; addEventListener('animationstart', (e) => { if (e.animationName === 'grow') { window.grown.push(Math.round(e.target.getBoundingClientRect().width)); if (window.grown.length === 1) window.now0 = document.querySelector('#bars .now strong').textContent; } }, true); }); await p.goto(base + D); await p.waitForTimeout(900);
        const once = await p.evaluate(() => [window.grown.length, window.now0]); is(once[0] === 6 && once[1] === '66.2 W', 'bars: one entrance with the exact figure', once.join()); await p.mouse.wheel(0, -1500); await p.waitForTimeout(300); await p.mouse.wheel(0, 1500); await p.waitForTimeout(600); is(await p.evaluate(() => window.grown.length) === 6, 'bars: only once');
        await p.goto(`${base}?workload=gpu&level=50`); await p.reload(); await p.locator('#bars').waitFor({ state: 'attached' }); await p.waitForTimeout(500); await p.evaluate(() => { document.querySelector('#bars').scrollIntoView({ behavior: 'instant', block: 'center' }); }); await p.waitForFunction(() => document.querySelector('#bars.enter')); await p.focus('#level'); await p.keyboard.press('ArrowLeft'); is(await p.evaluate(() => !document.querySelector('#bars.enter') && document.querySelector('#level-out').textContent === '30%'), 'bars: use ends the entrance at once'); await c.close();
      }, async () => {
        // Scrolling while the model is on its way: every chapter has its own picture and words, and the scene then starts at the right place.
        const t = await open('', { wait: false, routes: slow('**/instrument.bin', 3500) }), seen = []; for (const at of [0.2, 0.48, 0.6, 0.8, 0.9]) { await t.go(at, 200); seen.push(await t.p.evaluate(() => [document.documentElement.dataset.scene ?? '', window.perflimiterTour.picture(), document.querySelector('.poster img').currentSrc.match(/shots\/([a-z0-9-]+)\./)[1].replace(/-1400$/, ''), document.querySelector('#here-t').textContent, document.querySelector('#rail').classList.contains('on')].join())); }
        is(seen.join(' ') === ',gpu-80,gpu-80,GPU,true ,cpu-50,cpu-50,CPU,true ,fans,fans,Fans,true ,local-ai,local-ai,Local AI,true ,hand-back,hand-back,Restore,true', 'first: chapters follow before the model is here', seen.join(' '));
        await t.go(0.6, 0); await t.p.waitForFunction(() => document.documentElement.dataset.scene === 'ready', null, { timeout: 8000 }); is(Math.abs(await t.place() - 0.6) < 0.003, 'first: the scene arrives where the visitor is', String(await t.place())); await t.p.waitForTimeout(700); const px = await t.p.screenshot({ clip: { x: 980, y: 330, width: 400, height: 400 } }); is(px.length > 30000, 'first: with a real picture', String(px.length)); await t.done('slow model');
      }, async () => {
        // One pass down and one up, with the wheel, straight after loading. No empty picture anywhere, one loop, one canvas.
        const t = await open(''); await t.p.mouse.move(900, 450); const bad = [], ids = new Set(); const H = await t.p.evaluate(() => window.perflimiterTour.depth(1));
        for (const sign of [1, -1]) for (let i = 0; i < 40; i++) { await t.p.mouse.wheel(0, sign * Math.ceil(H / 38)); await t.p.waitForTimeout(40); if (i % 4 === 0) { const s = await t.p.evaluate(() => ({ p: window.perflimiterTour.place(), id: document.querySelector('#here-t').textContent, off: getComputedStyle(document.querySelector('#scene')).visibility })); ids.add(s.id); if (s.p < 0.97) { const n = (await t.p.screenshot({ clip: { x: 720, y: 120, width: 600, height: 600 } })).length; if (n < 9000 || s.off !== 'visible') bad.push(`${s.p.toFixed(2)}:${n}`); } } }
        is(!bad.length && ids.size === 6, 'first: a full first pass, down and up', `${bad.join(' ')} ${[...ids]}`);
        await t.p.waitForTimeout(5500); const rate = await t.p.evaluate(async () => { const a = window.perflimiterTour.drawn(), s = performance.now(); await new Promise((ok) => setTimeout(ok, 1000)); return ((window.perflimiterTour.drawn() - a) * 1000) / (performance.now() - s); }); is(rate > 15 && rate < 40, 'first: a single slow loop at rest', `${rate.toFixed(0)} a second`); await t.done('first pass');
      }, async () => {
        // From the shared link upwards: the scene must be there on the very first way up. Input before the figures arrive is never undone.
        const t = await open(D); await t.p.mouse.move(900, 450); await t.p.waitForTimeout(500); await t.p.evaluate(() => scrollBy({ top: document.querySelector('.tour').getBoundingClientRect().bottom - innerHeight * 1.7, behavior: 'instant' })); await t.p.waitForTimeout(500); is(await t.p.evaluate(() => getComputedStyle(document.querySelector('#scene')).visibility === 'visible' && window.perflimiterTour.place() < 0.99) && (await t.p.screenshot({ clip: { x: 720, y: 120, width: 600, height: 600 } })).length > 9000, 'first: the first way up from the results'); await t.done('upwards');
        const e = await open(D, { wait: false, routes: slow('**/benchmarks.json', 1500) }); await e.p.mouse.move(700, 450); await e.p.mouse.wheel(0, 700); await e.p.waitForTimeout(300); const y = await e.p.evaluate(() => scrollY); await e.p.waitForTimeout(1900); is(await e.p.evaluate(() => !document.querySelector('#lab').hidden) && Math.abs(await e.p.evaluate(() => scrollY) - y) < 2, 'first: an early scroll is kept', `${y} ${await e.p.evaluate(() => scrollY)}`); await e.done('early scroll');
        const r = await open('#demo'); await r.p.mouse.move(700, 450); await r.p.mouse.wheel(0, 900); await r.p.waitForTimeout(400); const z = await r.p.evaluate(() => scrollY); await r.p.reload(); await r.p.waitForTimeout(900); is(Math.abs(await r.p.evaluate(() => scrollY) - z) < 3, 'first: a reload keeps the restored place', `${z} ${await r.p.evaluate(() => scrollY)}`); await r.done('restored');
      }, async () => {
        // A phone's own bars slide away while scrolling: the view stays the one it was. Turning the phone still changes it.
        for (const [h, taller, was] of [[664, 745, true], [600, 700, false]]) { const c = await browser.newContext({ viewport: { width: 390, height: h }, hasTouch: true, isMobile: true, deviceScaleFactor: 2 }), p = await c.newPage(); await c.route((u) => /^https?:/.test(u.protocol) && u.hostname !== '127.0.0.1', (r) => r.abort()); await p.goto(base); await p.waitForTimeout(900); const live = () => p.evaluate(() => document.documentElement.classList.contains('live')); const a = await live(); await p.setViewportSize({ width: 390, height: taller }); await p.waitForTimeout(300); is(a === was && await live() === was, `phone: sliding bars change nothing ${h}`, `${a} ${await live()}`); if (was) { await p.setViewportSize({ width: 745, height: 390 }); await p.waitForTimeout(300); is(!(await live()), 'phone: turned sideways, the page is the simple one'); } await c.close(); }
      }, async () => {
        // Failures: no figures, no model, a lost and returned graphics context.
        let t = await open(D, { errors: ['ERR_FAILED', 'Failed to load'], routes: (c) => c.route('**/benchmarks.json', (r) => r.abort()) }); is(await t.p.evaluate(() => document.querySelector('#lab').offsetHeight === 0 && document.querySelector('#gpu-table').offsetHeight > 0) && (await t.p.evaluate(() => document.documentElement.dataset.scene)) === 'ready', 'first: without figures the tables and the scene stay'); await t.done('no figures');
        t = await open(''); await t.go(0.6, 500); await t.p.evaluate(() => { window.gl_ = document.querySelector('#scene').getContext('webgl2').getExtension('WEBGL_lose_context'); window.gl_.loseContext(); }); await t.p.waitForTimeout(250); const lost = await t.p.evaluate(() => [window.perflimiterTour.picture(), getComputedStyle(document.querySelector('#scene')).opacity, document.documentElement.classList.contains('live')].join());
        is(lost === 'fans,0,true', 'recovery: the matching picture stands in', lost); await t.p.evaluate(() => window.gl_.restoreContext()); await t.p.waitForFunction(() => document.documentElement.dataset.scene === 'ready', null, { timeout: 8000 }); const a = await fansAt(t); await t.p.waitForTimeout(2800); is(await fansAt(t) > a && Math.abs(await t.place() - 0.6) < 0.01 && await t.p.evaluate(() => document.documentElement.classList.contains('live')), 'recovery: the scene comes back and the fans turn'); await t.done('recovery');
      }].map((f) => f()));
    },
    async fallback() {
      let t = await open('', { wait: false, errors: ['ERR_FAILED', 'Failed to load'], routes: (c) => c.route('**/instrument.bin', (r) => r.abort()) }); await t.p.waitForFunction(() => document.documentElement.classList.contains('no3d'), null, { timeout: 8000 });
      is(await t.p.evaluate(() => { const i = document.querySelector('.poster img'); return i.complete && i.naturalWidth > 0 && getComputedStyle(i).visibility === 'visible' && !document.documentElement.classList.contains('live'); }) && await t.p.isVisible('.still img >> nth=0'), 'tour: a failed model leaves the pictures'); await t.done('failed model');
      t = await open(); await t.go(0.6, 400); await t.p.evaluate(() => document.querySelector('#scene').getContext('webgl2').getExtension('WEBGL_lose_context').loseContext()); await t.p.waitForFunction(() => document.documentElement.classList.contains('no3d'), null, { timeout: 5000 }); await t.p.waitForTimeout(300);
      is(await t.p.evaluate(() => { const r = document.querySelector('#fans').getBoundingClientRect(); return !document.documentElement.classList.contains('live') && r.top < innerHeight * 0.6 && r.bottom > innerHeight * 0.3; }), 'tour: a lost graphics context keeps the reader at Fans', await t.p.evaluate(() => JSON.stringify(document.querySelector('#fans').getBoundingClientRect()))); await t.done('lost context');
      t = await open(); await t.p.locator('#motion').scrollIntoViewIfNeeded(); await t.p.click('#motion'); is(await t.p.evaluate(() => !document.documentElement.classList.contains('live')) && (await t.p.textContent('#motion')).includes('3D'), 'tour: simple view on request');
      await t.p.reload(); await t.p.waitForTimeout(300); is(await t.p.evaluate(() => !document.documentElement.classList.contains('live') && !performance.getEntriesByType('resource').some((r) => r.name.includes('scene.js'))), 'tour: simple view is remembered and loads no 3D');
      await t.p.locator('#motion').scrollIntoViewIfNeeded(); await t.p.click('#motion'); await t.p.waitForFunction(() => document.documentElement.dataset.scene === 'ready', null, { timeout: 15000 }); is(true, 'tour: and can be turned back on'); await t.done('simple view');
      t = await open('', { ctx: { reducedMotion: 'reduce' }, wait: false }); await t.p.waitForTimeout(300); is(await t.p.evaluate(() => !document.documentElement.classList.contains('live') && !performance.getEntriesByType('resource').some((r) => r.name.includes('scene.js'))), 'tour: reduced motion loads no 3D'); await t.done('reduced motion');
    },
    async reading() {
      await Promise.all([[1440, 900], [1280, 720], [768, 1024], [390, 844], [360, 800], [1280, 640], [1100, 720], [1000, 768], [390, 664], [360, 616]].map(async (view) => {   // the last five are the smallest windows mode.js lets in
        const t = await open('', { view, ctx: view[0] < 700 ? { hasTouch: true } : {} }), label = view.join('x'); let out = '';
        if (view[0] === 1440 || view[0] === 390) { await t.p.evaluate(axe); for (const at of [0, 0.26, 0.6, 0.905, 1]) { await t.go(at, 500); const v = await t.p.evaluate(async () => (await window.axe.run(document, { runOnly: ['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa', 'wcag22aa', 'best-practice'] })).violations.map((x) => `${x.id}: ${x.nodes.slice(0, 3).map((n) => n.target).join(' ')}`)); if (v.length) out += ` ${at} ${v.join(' ')}`; } is(!out, `tour: accessibility ${label}`, out); }
        // Every chapter's words and buttons fit between the header and the chapter arrows.
        let tight = ''; for (const [id, at] of [['gpu', 0.26], ['cpu', 0.48], ['fans', 0.6], ['local-ai', 0.8], ['hand-back', 0.905]]) { await t.go(at, 120); const r = await t.p.evaluate((i) => { const c = [...document.querySelector(`#${i} .copy`).children].filter((n) => n.offsetHeight), a = c[0].getBoundingClientRect(), z = c.at(-1).getBoundingClientRect(), rail = document.querySelector('#rail').getBoundingClientRect(); return [Math.round(a.top), Math.round(z.bottom), Math.round(rail.top)]; }, id); if (r[0] < 62 || r[1] > r[2] + 2) tight += ` ${id}:${r.join('/')}`; }
        is(!tight, `tour: words fit ${label}`, tight); is(await t.p.evaluate(() => document.documentElement.scrollWidth <= innerWidth), `tour: no sideways scroll ${label}`); await t.done(label);
      }));
    },
  };
  const part = process.env.PART, run = (list) => Promise.all(list.filter((k) => !part || part.split(',').includes(k)).map((k) => parts[k]().catch((e) => is(false, `tour ${k} stopped`, e.message.split('\n').slice(0, 4).join(' ')))));
  // First visits and turning fans are timed, and one browser can only draw so many 3D pages at once. They run after the others.
  const timed = ['turning', 'first']; await run(Object.keys(parts).filter((k) => !timed.includes(k))); for (const k of timed) await run([k]);
  console.log(`tour in chrome ${browser.version()}: ${passed - was[0]} passed, ${failed - was[1]} failed`); await browser.close();
}
