// Makes the 24-second film "The 35 W test". It uses nothing from the website's tour: own Blender scene, own edit, own sound.
//   node web/film/the-35w-test/make.mjs                everything: Blender frames, edit, sound, MP4 and poster
//     --reuse        keep the Blender frames that exist and render only missing ones
//     --animatic     quick half-size version for judging timing: build/film35/animatic.mp4
//     --stills       checking frames in build/film35/stills
//     --poster       only the poster
//     --from 8 --to 12   only this part, into build/film35/part.mp4
// Needs Blender 5.3.1 (BLENDER), FFmpeg with libx264 (FFMPEG), python3, and Playwright with Chrome. No graphics chip is required; Blender uses one when it finds it.
import { spawn } from 'node:child_process';
import { existsSync, mkdirSync, rmSync, statSync } from 'node:fs';
import { createRequire } from 'node:module';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { serve } from '../../serve.mjs';

const here = path.dirname(fileURLToPath(import.meta.url)), root = path.resolve(here, '../../..'), args = process.argv.slice(2), has = (k) => args.includes(k), opt = (k, d) => (has(k) ? Number(args[args.indexOf(k) + 1]) : d);
const { chromium } = createRequire(process.env.WEB_TOOLS ? path.join(process.env.WEB_TOOLS, 'x.js') : import.meta.url)('playwright');
const FPS = 30, TOTAL = 720, WORKERS = Number(process.env.WORKERS) || 4, STILLS = [1.5, 2.9, 3.4, 4.8, 6.4, 7.6, 8.4, 10.5, 12.3, 15, 16.5, 18.5, 21, 22, 23.9], POSTER_FRAME = 330;
const SHOTS = [[0, 89], [240, 359], [360, 479], [648, 719]];                         // the parts of the film shot on the measuring table
const animatic = has('--animatic'), build = path.join(root, 'build/film35'), frames = path.join(build, animatic ? 'draft' : 'frames'), work = path.join(build, animatic ? 'draft-edit' : 'edit'), assets = path.join(root, 'site/assets');
const run = (cmd, list) => new Promise((ok, no) => spawn(cmd, list, { stdio: ['ignore', 'inherit', 'inherit'] }).on('error', no).on('close', (c) => (c ? no(new Error(`${path.basename(cmd)} ended with ${c}`)) : ok())));
const ffmpeg = process.env.FFMPEG || 'ffmpeg', from = Math.round(opt('--from', 0) * FPS), to = Math.round(opt('--to', TOTAL / FPS) * FPS), part = has('--from') || has('--to');
const wanted = has('--stills') ? STILLS.map((t) => Math.round(t * FPS)) : has('--poster') ? [POSTER_FRAME] : [...Array.from({ length: to - from }, (_, i) => from + i), ...(part || animatic ? [] : [POSTER_FRAME])];

/* 1. The measuring table. */
const table = [...new Set(wanted)].filter((f) => SHOTS.some(([a, b]) => f >= a && f <= b)), file = (f) => path.join(frames, `b${String(f).padStart(4, '0')}.jpg`);
const fresh = !has('--reuse') && !has('--stills') && !has('--poster'), todo = table.filter((f) => fresh || !existsSync(file(f)));
if (todo.length) {
  const list = todo.reduce((l, f) => { const e = l.at(-1); if (e && e[1] === f - 1) e[1] = f; else l.push([f, f]); return l; }, []).map((x) => x.join('-')).join();
  await run(process.env.BLENDER || 'blender', ['--background', '--factory-startup', '--python-exit-code', '1', '--python', path.join(here, 'scene.py'), '--', '--out', frames, '--frames', list, ...(animatic ? ['--samples', '12', '--scale', '50'] : [])]);
}
/* 2. The edit, one picture for each frame. The default browser backend is enough. */
const server = await serve(root), page0 = `http://127.0.0.1:${server.address().port}/web/film/the-35w-test/edit.html?frames=/${path.relative(root, frames)}`, browser = await chromium.launch({ channel: 'chrome' });
const open = async (extra = '') => { const p = await browser.newPage({ viewport: { width: 1920, height: 1080 }, deviceScaleFactor: animatic ? 0.5 : 1 }); p.on('pageerror', (e) => { console.error(e.message); process.exitCode = 1; }); await p.goto(page0 + extra); await p.waitForFunction(() => window.up, null, { timeout: 20000 }); return p; };
const shot = async (p, t, f, type = 'jpeg') => { await p.evaluate(async (x) => { await window.seek(x); await new Promise((ok) => requestAnimationFrame(() => requestAnimationFrame(ok))); }, t); await p.screenshot({ path: f, type, ...(type === 'jpeg' ? { quality: 97 } : {}) }); };
const poster = async () => { const png = path.join(build, 'poster.png'); await shot(await open('&poster'), 0, png, 'png'); await run(ffmpeg, ['-y', '-loglevel', 'error', '-i', png, '-vf', 'scale=1280:-1:flags=lanczos', '-q:v', '4', path.join(assets, 'demo-poster.jpg')]); };
try {
  if (has('--stills')) {
    const dir = path.join(build, 'stills'); mkdirSync(dir, { recursive: true }); const p = await open(); for (const t of STILLS) await shot(p, t, path.join(dir, `still-${t.toFixed(1).padStart(4, '0')}.jpg`));
  } else if (has('--poster')) await poster();
  else {
    rmSync(work, { recursive: true, force: true }); mkdirSync(work, { recursive: true });
    await Promise.all(Array.from({ length: WORKERS }, async (_, w) => { const p = await open(); for (let f = from + w; f < to; f += WORKERS) await shot(p, f / FPS, path.join(work, `f${String(f - from).padStart(4, '0')}.jpg`)); }));
    /* 3. Sound and film. */
    const wav = path.join(build, 'sound.wav'), out = animatic ? path.join(build, 'animatic.mp4') : part ? path.join(build, 'part.mp4') : path.join(assets, 'perflimiter-demo.mp4');
    await run('python3', [path.join(here, 'sound.py'), wav]);
    await run(ffmpeg, ['-y', '-loglevel', 'error', '-framerate', String(FPS), '-i', path.join(work, 'f%04d.jpg'), '-ss', String(from / FPS), '-t', String((to - from) / FPS), '-i', wav, '-frames:v', String(to - from),
      '-vf', 'scale=out_color_matrix=bt709:out_range=tv,format=yuv420p,setparams=range=tv:colorspace=bt709:color_primaries=bt709:color_trc=bt709', '-c:v', 'libx264', '-preset', 'veryslow', '-tune', 'film', '-crf', '22', '-profile:v', 'high', '-level', '4.0', '-g', '60', '-color_range', 'tv', '-colorspace', 'bt709', '-color_primaries', 'bt709', '-color_trc', 'bt709',
      '-c:a', 'aac', '-b:a', '128k', '-metadata', 'title=PerfLimiter: The 35 W test', '-movflags', '+faststart', out]);
    if (!animatic && !part) await poster();
    console.log(path.relative(root, out), (statSync(out).size / 1e6).toFixed(2), 'MB');
  }
} finally { await browser.close(); server.close(); }
