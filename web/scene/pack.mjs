// Turns Blender's raw.glb into the small file the page loads, and bundles the renderer.
// Usage: node web/scene/pack.mjs      (after build.py; needs the tools in web/package.json, see web/README.md)
import { createRequire } from 'node:module';
import { mkdirSync, readFileSync, statSync, writeFileSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { gzipSync } from 'node:zlib';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..'), src = path.join(root, 'build/scene'), out = path.join(root, 'site/assets/scene');
const req = createRequire(process.env.WEB_TOOLS ? path.join(process.env.WEB_TOOLS, 'x.js') : import.meta.url), need = (n) => import(pathToFileURL(req.resolve(n)));
mkdirSync(out, { recursive: true });
if (!process.argv.includes('--code')) {
  const { NodeIO } = await need('@gltf-transform/core'), { KHRMeshQuantization } = await need('@gltf-transform/extensions'), { weld, quantize, prune, dedup } = await need('@gltf-transform/functions');
  const io = new NodeIO().registerExtensions([KHRMeshQuantization]), doc = await io.read(path.join(src, 'raw.glb'));
  // Baked shade is grey: one byte is enough, and flat parts carry none.
  for (const m of doc.getRoot().listMeshes()) for (const p of m.listPrimitives()) if (!p.getMaterial()?.getName().match(/^(Path)$/)) p.setAttribute('TEXCOORD_0', null);
  for (const n of doc.getRoot().listNodes()) if (n.getName() === 'Table') n.dispose();
  // Quantising moves a mesh's own node, so each part gets an inner node and keeps its pivot outside.
  for (const n of doc.getRoot().listNodes()) if (n.getMesh()) { const inner = doc.createNode(`${n.getName()}_mesh`).setMesh(n.getMesh()); n.setMesh(null).addChild(inner); }
  await doc.transform(dedup({ keepUniqueNames: true }), weld(), prune({ keepLeaves: true }), quantize({ quantizePosition: 14, quantizeNormal: 8, quantizeColor: 8, quantizeTexcoord: 12 }));
  writeFileSync(path.join(out, 'instrument.bin'), gzipSync(await io.writeBinary(doc), { level: 9 }));
  for (const n of ['shade-plate', 'shade-table']) execFileSync('magick', [path.join(src, `${n}.png`), '-colorspace', 'Gray', ...(n === 'shade-table' ? ['-resize', '512x512'] : ['-blur', '0x1.2']), '-quality', '72', path.join(out, `${n}.webp`)]);
}
const { build } = await need('esbuild');
await build({ entryPoints: [path.join(root, 'web/scene/src/world.js')], bundle: true, minify: true, format: 'esm', target: 'es2022', outfile: path.join(root, 'site/assets/js/scene.js'), legalComments: 'none', nodePaths: [path.join(process.env.WEB_TOOLS ?? path.join(root, 'web'), 'node_modules')], banner: { js: '/* Built by web/scene/pack.mjs from web/scene/src/world.js. Includes three.js r188, (c) 2010-2026 three.js authors, MIT license: ../scene/THREE-LICENSE.txt */' } });
writeFileSync(path.join(out, 'THREE-LICENSE.txt'), readFileSync(req.resolve('three').replace(/build.*/, 'LICENSE')));
for (const f of ['scene/instrument.bin', 'scene/shade-plate.webp', 'scene/shade-table.webp', 'js/scene.js']) console.log(f, statSync(path.join(root, 'site/assets', f)).size);
