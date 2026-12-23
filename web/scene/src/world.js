/* Draws the instrument. It knows nothing about scrolling or measurements: the page hands it one complete view and it draws one frame. */
import {
  AmbientLight, BoxGeometry, BufferAttribute, BufferGeometry, CanvasTexture, Color, DirectionalLight, DoubleSide, FogExp2, Group, InstancedMesh, LineSegments, Matrix4, Mesh, MeshBasicMaterial,
  MeshStandardMaterial, NeutralToneMapping, NoColorSpace, PCFShadowMap, PerspectiveCamera, PlaneGeometry, PMREMGenerator, PointLight, Points, Quaternion, Raycaster, RepeatWrapping, Scene, ShaderMaterial, SRGBColorSpace, TextureLoader, Vector2, Vector3, WebGLRenderer, WebGLRenderTarget,
} from 'three';
import { GLTFLoader } from 'three/examples/jsm/loaders/GLTFLoader.js';

const GPU = [-2.2, 1.4], WARM = '#e4af65', SILVER = '#c9c7bf', INK = '#0d0e0e', PALE = '#d9d5cb';
const clamp = (x, a = 0, b = 1) => Math.min(b, Math.max(a, x)), smooth = (a, b, x) => { const t = clamp((x - a) / (b - a)); return t * t * (3 - 2 * t); }, lerp = (a, b, t) => a + (b - a) * t;
/* The measuring wall: both strips start at X0 and share one length. Heights are the middle of each channel. */
export const GAUGE = { x0: GPU[0] - 1.9, len: 3.8, y: GPU[1] + 2.5, power: 1.791, work: 1.351 };
/* How far the three layers of the dial lift, and how the chapter plates stand round the rim. */
const LAYERS = { Optic: 1.5, Dial: 2.5, Bezel: 3.35 }, CARD = { r: 7.64, w: 2.2, h: 2.46, step: (28 * Math.PI) / 180, home: 1.582, up: 3.35 };

/* A dark studio: one long softbox above, a thin rear strip, a low side card. Rendered once into reflections. */
function studio(renderer) {
  const s = new Scene(), card = (x, y, z, w, h, power, tint = '#ffffff') => {
    const m = new Mesh(new PlaneGeometry(w, h), new MeshBasicMaterial({ color: new Color(tint).multiplyScalar(power), side: DoubleSide }));
    m.position.set(x, y, z); m.lookAt(0, 0, 0); s.add(m);
  };
  s.background = new Color('#121211');
  card(-6, 7, 16, 20, 5, 7.5, '#fdfbf6');          // long strip overhead: the main reflection
  card(4, 20, 6, 32, 1.8, 20, '#fbfaf6');          // thin strip behind: the outline
  card(18, -4, 5, 4, 12, 3.2, '#fbf7ee');
  card(-16, -8, 4, 9, 12, 0.03);                   // a black panel, so that dark metal keeps its shape
  card(-19, -4, 9, 1.4, 16, 9, '#fbfaf6');         // narrow edge beside it
  card(3, -18, 7, 14, 1, 1.1, '#ffe2b8');          // the small warm reflection
  const g = new PMREMGenerator(renderer), t = g.fromScene(s, 0.025).texture; g.dispose(); return t;
}

/* Fine machining lines, made here so that no picture has to be downloaded. */
function brushed(size, rings) {
  const c = document.createElement('canvas'); c.width = c.height = size; const x = c.getContext('2d'); x.fillStyle = '#808080'; x.fillRect(0, 0, size, size);
  let seed = 7; const rnd = () => (seed = (seed * 16807) % 2147483647) / 2147483647;
  for (let i = 0; i < (rings ? size * 0.75 : size); i++) {
    const v = 128 + (rnd() - 0.5) * 78; x.strokeStyle = `rgba(${v | 0},${v | 0},${v | 0},.75)`; x.lineWidth = 1; x.beginPath();
    if (rings) x.arc(size / 2, size / 2, i, 0, 7); else { x.moveTo(0, i); x.lineTo(size, i); }
    x.stroke();
  }
  const t = new CanvasTexture(c); t.wrapS = t.wrapT = RepeatWrapping; t.colorSpace = NoColorSpace; t.anisotropy = 8; return t;
}

/* The line of light on the floor. */
const strip = (color, opts = {}) => new ShaderMaterial({
  uniforms: { color: { value: new Color(color) }, base: { value: opts.base ?? 1 }, spot: { value: -1 }, glow: { value: 1 } },
  vertexShader: 'varying vec2 v; void main(){ v = uv; gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0); }',
  fragmentShader: `varying vec2 v; uniform vec3 color; uniform float base, spot, glow;
    void main(){ float edge = smoothstep(0.0, .22, v.y) * smoothstep(0.0, .22, 1.0 - v.y), near = spot < 0.0 ? 0.0 : exp(-pow((v.x - spot) / .045, 2.0));
      gl_FragColor = vec4(color * (base + near * 1.4) * glow * mix(.55, 1.0, edge), 1.0);
      #include <tonemapping_fragment>
      #include <colorspace_fragment>
    }`, side: DoubleSide,
});
/* One recorded result as a solid bar. Only the part between "from" and "to" exists; both are shares of the limits-off length. */
const bar = (color, words, right) => new ShaderMaterial({ transparent: true,
  uniforms: { words: { value: words }, at: { value: right ? 0.985 - 0.21 : 0.012 }, color: { value: new Color(color) }, from: { value: 0 }, to: { value: 1 }, glow: { value: 1 }, show: { value: 1 } },
  vertexShader: 'varying vec3 q; varying vec3 n; void main(){ q = position; n = normal; gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0); }',
  fragmentShader: `varying vec3 q; varying vec3 n; uniform vec3 color; uniform float from, to, glow, show, at; uniform sampler2D words;
    void main(){ if (q.x < from || q.x > to || show < .004) discard; float face = n.z > .5 ? 1.18 : n.z < -.5 ? .5 : abs(n.x) > .5 ? .8 : .82 + .3 * smoothstep(-.05, .05, q.z);
      vec2 w = vec2((q.x - at) / .21, q.z / .1 + .5); if (n.y < -.5 && w.x > 0. && w.x < 1.) face *= 1. - .86 * texture2D(words, w).r;
      gl_FragColor = vec4(color * face * glow, show);
      #include <tonemapping_fragment>
      #include <colorspace_fragment>
    }` });
/* Words cut into a bar: white on black, read as depth. */
function etched(text, right) {
  const c = Object.assign(document.createElement('canvas'), { width: 640, height: 80 }), x = c.getContext('2d'); x.fillStyle = '#000'; x.fillRect(0, 0, 640, 80); x.fillStyle = '#fff'; x.font = '600 58px ui-monospace, "SF Mono", Menlo, monospace'; x.textBaseline = 'middle'; x.textAlign = right ? 'right' : 'left'; x.fillText(text, right ? 636 : 4, 43);
  const t = new CanvasTexture(c); t.anisotropy = 8; t.colorSpace = NoColorSpace; return t;
}
/* Hairlines that draw themselves: every point knows its place along its own line. */
function drawing(paths) {
  const p = [], t = [], o = []; paths.forEach((pts, k) => { for (let i = 1; i < pts.length; i++) for (const j of [i - 1, i]) { p.push(...pts[j]); t.push(j / (pts.length - 1)); o.push((k * 0.13) % 0.35); } });
  const g = new BufferGeometry(); g.setAttribute('position', new BufferAttribute(new Float32Array(p), 3)); g.setAttribute('t', new BufferAttribute(new Float32Array(t), 1)); g.setAttribute('o', new BufferAttribute(new Float32Array(o), 1));
  const m = new LineSegments(g, new ShaderMaterial({ transparent: true, depthWrite: false, uniforms: { k: { value: 0 } },
    vertexShader: 'attribute float t, o; varying float f; uniform float k; void main(){ f = (k * 1.36 - o) - t; gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0); }',
    fragmentShader: 'varying float f; uniform float k; void main(){ if (f < 0.) discard; gl_FragColor = vec4(vec3(.96, .94, .89) * (1. + 1.2 * exp(-f * 26.)), .74 * smoothstep(0., .12, k)); }' }));
  m.frustumCulled = false; m.renderOrder = 7; return m;
}
const circle = (x, y, z, r, n = 96, a = 0, b = 2 * Math.PI) => Array.from({ length: n + 1 }, (_, i) => [x + r * Math.cos(a + ((b - a) * i) / n), y + r * Math.sin(a + ((b - a) * i) / n), z]);
const loadTexture = (url, colour) => new Promise((ok, no) => new TextureLoader().load(url, (t) => { t.colorSpace = colour ? SRGBColorSpace : NoColorSpace; t.anisotropy = 8; ok(t); }, undefined, no));

/* The model is stored gzipped; browsers unpack that themselves. */
async function loadModel(url) {
  const res = await fetch(url); if (!res.ok) throw new Error(`model ${res.status}`);
  const buffer = await new Response(res.body.pipeThrough(new DecompressionStream('gzip'))).arrayBuffer();
  return new GLTFLoader().parseAsync(buffer, '');
}

export async function createWorld(canvas, { base, menu, lost, words = (level) => (level === 100 ? 'LIMITS OFF' : `GPU ${level}%`) }) {
  const renderer = new WebGLRenderer({ canvas, antialias: true, alpha: false, powerPreference: 'default', stencil: false });
  canvas.addEventListener('webglcontextlost', (e) => { e.preventDefault(); lost?.(); });
  renderer.toneMapping = NeutralToneMapping; renderer.toneMappingExposure = 1; renderer.shadowMap.enabled = true; renderer.shadowMap.type = PCFShadowMap; renderer.shadowMap.autoUpdate = false;
  const [gltf, plateShade, tableShade, menuMap] = await Promise.all([
    loadModel(`${base}instrument.bin`), loadTexture(`${base}shade-plate.webp`), loadTexture(`${base}shade-table.webp`), loadTexture(menu.src, true)]);
  const scene = new Scene(); scene.background = new Color(INK); scene.environment = studio(renderer); scene.environmentIntensity = 0.86; scene.fog = new FogExp2(PALE, 0);
  const ink = new Color(INK), pale = new Color(PALE);
  const lines = brushed(512, false), rings = brushed(1024, true); lines.repeat.set(1, 1);
  const metal = (color, roughness, metalness = 1, extra = {}) => new MeshStandardMaterial({ color, roughness, metalness, vertexColors: true, ...extra });
  const M = {
    Aluminium: metal('#a8a7a1', 0.36), Steel: metal('#8d8c88', 0.24), Graphite: metal('#4a4b48', 0.4), Black: metal('#141514', 0.3, 0.15), Warm: metal(WARM, 0.28),
    Ceramic: metal('#e9e5da', 0.2, 0), Halo: new MeshBasicMaterial({ color: '#fff6e6' }),
    Dark: new MeshStandardMaterial({ color: '#060606', roughness: 0.6 }), Engrave: new MeshStandardMaterial({ color: '#0b0b0b', roughness: 0.55, polygonOffset: true, polygonOffsetFactor: -1 }),
    Plate: new MeshStandardMaterial({ color: '#5b5b57', roughness: 0.46, metalness: 1 }),
    Glass: new MeshStandardMaterial({ color: '#0c0d0d', roughness: 0.06, metalness: 0, transparent: true, opacity: 0.26, envMapIntensity: 2.2, side: DoubleSide, depthWrite: false }),
    Lamp: new MeshBasicMaterial({ color: new Color('#fff3de').multiplyScalar(1.5) }), Light: new MeshBasicMaterial({ color: new Color('#fff9f0').multiplyScalar(1.35) }),
    Path: strip('#fff4e2', { dim: 0.6, base: 1.25 }),
  };
  // Flat plate: planar coordinates for its baked shade and turning lines.
  const planar = (span, bump, amount) => (sh) => {
    sh.uniforms.shade = { value: bump.shade }; sh.uniforms.lines = { value: bump.lines };
    sh.vertexShader = sh.vertexShader.replace('#include <common>', '#include <common>\nvarying vec2 vFlat;').replace('#include <begin_vertex>', `#include <begin_vertex>\nvFlat = (modelMatrix * vec4(position, 1.0)).xy;`);
    sh.fragmentShader = sh.fragmentShader.replace('#include <common>', '#include <common>\nvarying vec2 vFlat; uniform sampler2D shade, lines;')
      .replace('#include <roughnessmap_fragment>', `#include <roughnessmap_fragment>\nroughnessFactor += (texture2D(lines, vFlat * ${bump.scale.toFixed(3)} + .5).r - .5) * ${amount.toFixed(3)};`)
      .replace('#include <color_fragment>', `#include <color_fragment>\nfloat sh = texture2D(shade, vFlat / ${span.toFixed(1)} + .5).r; diffuseColor.rgb *= pow(sh, 1.35);`);
  };
  M.Plate.onBeforeCompile = planar(13.6, { shade: plateShade, lines: rings, scale: 0.074 }, 0.22);
  const root = gltf.scene, part = {}; scene.add(root);
  root.traverse((o) => { part[o.name] = o; if (!o.isMesh) return; const n = o.material.name; o.material = M[n] ?? M.Dark; o.castShadow = !['Engrave', 'Light', 'Path', 'Lamp', 'Glass', 'Dark', 'Halo'].includes(n); o.receiveShadow = !['Path', 'Light', 'Lamp', 'Glass', 'Halo'].includes(n); });
  // The blades have their own steel, so that the studio strip can pick them out while they are far away and in the shade of the wheel.
  M.Blade = M.Steel.clone(); M.Blade.envMap = scene.environment; for (const n of ['RotorA', 'RotorB']) part[n].traverse((o) => { if (o.material === M.Steel) o.material = M.Blade; });
  part.Panes.children[0].renderOrder = 5; part.OpticGlass.children[0].renderOrder = 4;

  const table = new Mesh(new PlaneGeometry(64, 64), new MeshStandardMaterial({ color: '#191a19', roughness: 0.62, metalness: 0.1, envMapIntensity: 0.55 }));
  table.material.onBeforeCompile = (sh) => {
    planar(64, { shade: tableShade, lines, scale: 0.09 }, 0.3)(sh);
    sh.uniforms.ink = { value: new Color(INK) }; sh.fragmentShader = sh.fragmentShader.replace('uniform sampler2D shade', 'uniform vec3 ink; uniform sampler2D shade')
      .replace('#include <colorspace_fragment>', '#include <colorspace_fragment>\ngl_FragColor.rgb = mix(gl_FragColor.rgb, vec3(.051, .055, .055), smoothstep(13.0, 27.0, length(vFlat)));');
  };
  table.receiveShadow = true; scene.add(table);

  // The lid turns as one piece and carries the app's own picture of its menu.
  const lid = new Group(); lid.position.set(0, 8, 2.8); scene.add(lid);
  for (const n of ['LidShell', 'LidGlass', 'LidIcon']) { part[n].position.set(0, 0, 0); lid.add(part[n]); }
  // A sheet of glass with a real picture of the app. It rests in the lid; on the first screen it stands in front of it, larger and turned to the visitor.
  // menu: src and the SHEET of timeline.js. turn: degrees round x, y and z while it stands in front.
  const { size: [mw, mh], rest, out, turn } = menu, panel = new Mesh(new PlaneGeometry(1, mh / mw), new ShaderMaterial({ transparent: true, uniforms: { map: { value: menuMap }, on: { value: 1 }, s: { value: new Vector2(mw, mh) } },
    vertexShader: 'varying vec2 v; void main(){ v = uv; gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0); }',
    fragmentShader: `varying vec2 v; uniform sampler2D map; uniform float on; uniform vec2 s; void main(){ float k = s.x / 720.; vec2 q = abs((v - .5) * s) - s * .5 + 26. * k; float d = length(max(q, 0.)) - 26. * k, px = fwidth(d);
      vec3 c = texture2D(map, v).rgb; c += (.1 + .3 * smoothstep(.2, 1., v.y)) * (1. - smoothstep(0., 1.2 * px, abs(d + 1.2 * px)));
      gl_FragColor = vec4(mix(vec3(.02), c, on), 1. - smoothstep(-px, 0., d));\n#include <colorspace_fragment>\n}` }));
  // Inside of the lid faces down when it is closed; the picture's top edge is away from the hinge.
  lid.add(panel); const deg = Math.PI / 180;
  function sheet(t) { const [x, y, z, w] = rest.map((a, i) => lerp(a, out[i], t)); panel.position.set(x, y, 0.375 - z); panel.scale.set(w, w, 1); panel.rotation.set(Math.PI + turn[0] * deg * t, turn[1] * deg * t, turn[2] * deg * t); panel.renderOrder = t > 0 ? 9 : 0; }

  // The measuring wall. Silver is the recorded result with limits off, amber the setting being shown. Same zero, same scale.
  const outline = new MeshBasicMaterial({ color: SILVER }), G0 = new Group(); G0.position.set(GAUGE.x0, GAUGE.y, 0); scene.add(G0);
  const unit = new BoxGeometry(1, 0.05, 0.1); unit.translate(0.5, 0, 0);
  const cuts = {}, said = (level, right = false) => (cuts[`${level}${right}`] ??= etched(words(level), right));
  const gauge = Object.fromEntries(['power', 'work'].map((k) => {
    const mine = new Mesh(unit, bar(WARM, said(100))), off = new Mesh(unit, bar(SILVER, said(100, true), true)), z = GAUGE[k], w = 0.011, h = 0.128, line = (sx, sz, x, zz) => { const m = new Mesh(new BoxGeometry(sx, 0.012, sz), outline); m.position.set(x, -0.012, z + zz); G0.add(m); };
    mine.scale.x = off.scale.x = GAUGE.len; mine.position.z = off.position.z = z; mine.renderOrder = 3; off.renderOrder = 2; G0.add(mine, off);
    line(GAUGE.len + w, w, GAUGE.len / 2, h / 2); line(GAUGE.len + w, w, GAUGE.len / 2, -h / 2); line(w, h, 0, 0); line(w * 1.6, h, GAUGE.len, 0); return [k, { mine, off }];
  }));
  const divide = new Mesh(new BoxGeometry(0.014, 0.02, 0.86), new MeshBasicMaterial({ color: new Color('#fffaf0').multiplyScalar(1.3) })); divide.position.set(0, -0.1, 1.571); G0.add(divide);

  // Marks that slide along the two rails behind the glass.
  const N = 26, mark = new PlaneGeometry(0.06, 0.27), rail = { read: new InstancedMesh(mark, new MeshBasicMaterial(), N), write: new InstancedMesh(mark, new MeshBasicMaterial(), N) };
  for (const r of Object.values(rail)) { r.rotation.x = Math.PI / 2; r.frustumCulled = false; scene.add(r); }
  const sx = 1.0 - 0.425, sy = -5.1 + 1.92, m4 = new Matrix4();
  function marks(r, z, t, share) { for (let i = 0; i < N; i++) { const u = (((i / N + t) % 1) + 1) % 1, on = u < share ? 1 : 0; m4.makeScale(on, on, on); m4.setPosition(-1.4 + u * 2.8, z, 0); r.setMatrixAt(i, m4); } r.position.set(sx, sy, 0); r.instanceMatrix.needsUpdate = true; }

  // The five chapter plates. Each carries a macro picture; a chosen one becomes a window onto its own chapter.
  const blank = new CanvasTexture(Object.assign(document.createElement('canvas'), { width: 4, height: 4 })), glass = new WebGLRenderTarget(4, 4, { samples: 4, colorSpace: SRGBColorSpace, internalFormat: 'RGBA8' });
  glass.isXRRenderTarget = true;                                        // three then draws into it exactly as it draws on the page: same tone curve, same encoding, same blending
  const cards = [0, 1, 2, 3, 4].map((i) => {
    const o = part[`Card${i}`], face = new Mesh(new PlaneGeometry(CARD.w - 0.13, CARD.h - 0.13), new ShaderMaterial({ transparent: true, uniforms: { map: { value: blank }, has: { value: 0 }, view: { value: glass.texture }, open: { value: 0 }, size: { value: new Vector2(1, 1) }, light: { value: 1 } },
      vertexShader: 'varying vec2 v; void main(){ v = uv; gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0); }',
      fragmentShader: `varying vec2 v; uniform sampler2D map, view; uniform vec2 size; uniform float open, light, has;
        void main(){ vec2 s = vec2(2.07, 2.33), q = abs((v - .5) * s) - s * .5 + .11; float d = length(max(q, 0.)) - .11, a = 1. - smoothstep(-fwidth(d), 0., d); if (a < .01) discard;
          vec3 still = mix(vec3(.012), texture2D(map, v).rgb, has) * light * (1. + .16 * smoothstep(.62, .5, abs(v.x + v.y * .35 - .55)));
          gl_FragColor = vec4(still, a);
          #include <tonemapping_fragment>
          #include <colorspace_fragment>
          gl_FragColor.rgb = mix(gl_FragColor.rgb, texture2D(view, gl_FragCoord.xy / size).rgb, open);
        }` }));
    face.position.y = -0.054; face.rotation.x = Math.PI / 2; o.add(face); face.renderOrder = 8;
    return { o, face, u: face.material.uniforms, rest: o.position.clone(), turn: o.quaternion.clone() };
  });
  // Lines of a section drawing: the lid, then the axis and the seats of the three layers.
  const PINS = [38, 128, 208, 318].map((d) => (d * Math.PI) / 180), [gx, gy] = GPU;
  const plan = drawing([[[gx, gy, 0.6], [gx, gy, 7.6]], circle(gx, gy, 2.44, 4.02), circle(gx, gy, 2.32 + LAYERS.Optic, 3.36), circle(gx, gy, 2.5 + LAYERS.Dial, 4.1), circle(gx, gy, 2.66 + LAYERS.Bezel, 4.34),
    ...PINS.map((a) => [2.44, 4, 5, 6.2].map((z) => [gx + 3.72 * Math.cos(a), gy + 3.72 * Math.sin(a), z])), [[gx - 4.9, gy, 6.02], [gx + 4.9, gy, 6.02]]]);
  const lidPlan = drawing([circle(0, -8, 0.46, 7.66, 120, -Math.PI / 2, 1.5 * Math.PI), [[-8.6, -8, 0.46], [-7.5, -8, 0.46]], [[7.5, -8, 0.46], [8.6, -8, 0.46]], [[0, -16.6, 0.46], [0, -15.5, 0.46]]]);
  scene.add(plan); lid.add(lidPlan);
  // One passage only: the bright rim of the second fan peels off as fine metal and lies down as the edges of the four sheets of glass.
  const G = 2400, dust = new BufferGeometry(), from = new Float32Array(G * 3), to = new Float32Array(G * 3), rnd = new Float32Array(G * 3), order = new Float32Array(G);
  let sd = 11; const rand = () => (sd = (sd * 16807) % 2147483647) / 2147483647;
  for (let i = 0; i < G; i++) {
    const u = i / G, a = -2.5 + 2.6 * u, r = 1.66 + (i % 4) * 0.022 + (rand() - 0.5) * 0.012; order[i] = u; from.set([4.85 + r * Math.cos(a), -0.1 + r * Math.sin(a), 1.22], i * 3);
    const pane = i % 4; to.set([1.0 + 0.16 * pane + 1.35 - 2.7 * u, -5.1 + 0.46 * pane + (rand() - 0.5) * 0.03, 2.725], i * 3); rnd.set([rand() - 0.5, rand() - 0.5, rand()], i * 3);
  }
  dust.setAttribute('position', new BufferAttribute(from, 3)); dust.setAttribute('to', new BufferAttribute(to, 3)); dust.setAttribute('rnd', new BufferAttribute(rnd, 3)); dust.setAttribute('u', new BufferAttribute(order, 1));
  const grains = new Points(dust, new ShaderMaterial({ transparent: true, depthWrite: false, uniforms: { t: { value: 0 }, size: { value: 1 } },
    vertexShader: `attribute vec3 to, rnd; attribute float u; uniform float t, size; varying float f; void main(){ float w = u * .36 + rnd.z * .03, k = smoothstep(w, w + .6, t), b = 4. * k * (1. - k);
      vec3 p = mix(position, to, k) + rnd * vec3(.2, .2, .16) * b + vec3(.75, -.35, .85) * b * (.7 + .3 * sin(u * 6.28)); vec4 m = modelViewMatrix * vec4(p, 1.); gl_Position = projectionMatrix * m; gl_PointSize = clamp(size * (.008 + .017 * fract(rnd.x * 13.7)) / -m.z, 1., 7.);
      f = smoothstep(0., .1, t) * (1. - smoothstep(.88, 1., t)) * (.35 + .65 * fract(rnd.y * 9.1)); }`,
    fragmentShader: 'varying float f; void main(){ vec2 q = abs(gl_PointCoord - .5); if (q.x + q.y > .5) discard; gl_FragColor = vec4(vec3(.93, .91, .87), f); }' }));
  grains.frustumCulled = false; grains.renderOrder = 6; scene.add(grains);

  const key = new DirectionalLight('#fdf8ef', 1.35); key.position.set(-9, 7, 17); key.target.position.set(0, 0, 1); key.castShadow = true;
  Object.assign(key.shadow.camera, { left: -9, right: 9, top: 10, bottom: -9, near: 4, far: 34 }); key.shadow.mapSize.set(2048, 2048); key.shadow.bias = -0.0008; key.shadow.normalBias = 0.03; key.shadow.radius = 5; scene.add(key, key.target);
  const room = new PointLight('#ffe9cc', 0, 8, 1.1); room.position.set(GPU[0], GPU[1] - 0.6, 1.62); const wash = new AmbientLight('#fff4e2', 0); scene.add(room, wash);
  const glint = new PointLight('#ffffff', 0, 14, 1.4); scene.add(glint);

  const cam = new PerspectiveCamera(40, 1, 0.05, 160); cam.up.set(0, 0, 1);
  const v = new Vector3(), aim = new Vector3(), ax = new Vector3(), was = {}, q0 = new Quaternion(), up = new Vector3(0, 0, 1);
  const LIFT = { gpu: ['Dial', 'DialPointer'], cpu: ['ShutterFront', 'ShutterHub'], fans: ['RotorA', 'RotorB', 'HubMarkA', 'HubMarkB', 'HubDotA', 'HubDotB'], ai: ['Panes', 'PaneEdges'], restore: ['Lever', 'LeverTip'] };
  const home = Object.fromEntries(Object.entries(part).map(([n, o]) => [n, { p: o.position.clone(), q: o.quaternion.clone() }]));
  const spots = Object.fromEntries(Object.entries(part).filter(([n]) => n.startsWith('anchor_')).map(([n, o]) => [n.slice(7), o.position.toArray()]));
  spots.fans = [6.5, -0.72, 1.25];                                      // the rim of the fan that no other part hides from the front; its number leaves the blades in view
  const layer = Object.fromEntries(Object.keys(LAYERS).map((k) => [k, Object.keys(part).filter((n) => n.startsWith(k) && !n.endsWith('_mesh'))]));
  const wheel = ['ShutterFront', 'ShutterBack', 'ShutterHub', 'ShutterLamp', 'ShutterCan', 'ShutterPost'], ROLL = part.anchor_roll.position.clone(), SPLIT = (173 * Math.PI) / 180;
  const fins = Object.keys(part).filter((n) => /^Fin\d+$/.test(n)).map((n) => ({ o: part[n], i: Number(n.slice(3)), to: part[`anchor_fin${n.slice(3)}`] }));
  /* Where plate i stands. k.open: risen from the rim; k.at: the plate at the front; k.go: how far plate k.id has come to the lens. */
  function stand(c, i, k) {
    const near = clamp(1 - Math.abs(i - k.at)) * k.open, a = -Math.PI / 2 + CARD.step * (i - 2 + (2 - k.at) * k.open), late = smooth(Math.abs(i - 2) * 0.09, 0.64 + Math.abs(i - 2) * 0.09, k.open), r = CARD.r + (0.55 + 1.15 * near) * k.open;
    c.o.position.set(r * Math.cos(a), r * Math.sin(a), CARD.home + CARD.up * late + (k.seat?.[i] ?? 0) * 0.8 + 0.1 * near + 0.16 * ((k.over ?? {})[i] ?? 0) * (1 - near));
    c.o.quaternion.setFromAxisAngle(up, a + Math.PI / 2 + near * 0.16);
    if (k.id === i && k.go > 0) {
      // The end pose fills the picture: square to the lens and close enough that every edge has passed it.
      const t = k.go, tan = Math.tan((cam.fov * Math.PI) / 360), wide = tan * cam.aspect, far = Math.min((CARD.w - 0.5) / (2 * wide), (CARD.h - 0.5) / (2 * tan)) * 0.72, [sx, sy] = k.shift ?? [0, 0];
      // The picture is shifted, so the middle of the window is beside the axis of the lens.
      const mid = (d, x = 0) => v.set(-2 * wide * sx * d + x, 2 * tan * sy * d, -d).applyMatrix4(cam.matrixWorld), e = t * t * (3 - 2 * t);
      if (k.slide) { const u = 1 - (1 - t) ** 3; c.o.position.copy(mid(far, k.slide * (1 - u) * (wide * far + CARD.w * 0.62))); c.o.quaternion.copy(cam.quaternion).multiply(TILT).multiply(LEAN.setFromAxisAngle(up, -k.slide * 0.85 * (1 - u))); }
      else { c.o.position.lerp(mid(far), e); q0.copy(cam.quaternion).multiply(TILT).multiply(LEAN.setFromAxisAngle(up, 0.42 * Math.sin(Math.PI * e))); c.o.quaternion.slerp(q0, smooth(0, 0.92, e)); }
    }
  }
  const ray = new Raycaster(), v2 = new Vector2(), TILT = new Quaternion().setFromAxisAngle(new Vector3(1, 0, 0), -Math.PI / 2), LEAN = new Quaternion();
  let W = 1, H = 1;
  function pose(c, px = 0, py = 0) {
    cam.fov = c.fov; cam.position.set(...c.pos); aim.set(...c.at);
    if (px || py) { v.copy(cam.position).sub(aim); v.applyAxisAngle(cam.up, -px * 0.026); ax.crossVectors(cam.up, v).normalize(); v.applyAxisAngle(ax, py * 0.014); cam.position.copy(aim).add(v); }
    cam.lookAt(aim); if (c.roll) cam.rotateZ(c.roll);
    cam.setViewOffset(W, H, -c.shift[0] * W, -c.shift[1] * H, W, H); cam.updateMatrixWorld();
  }
  const blades = (a) => { part.RotorA.rotation.z = part.HubMarkA.rotation.z = a; part.RotorB.rotation.z = part.HubMarkB.rotation.z = a + 0.4; };
  /* Puts every part where this view says. Nothing here depends on the view before it. */
  function set(s) {
    lid.rotation.x = -s.lid; sheet((s.sheet ?? 0) * (1 - (s.cards?.open ?? 0))); panel.material.uniforms.on.value = s.menu * (1 - 0.72 * (s.cards?.open ?? 0));   // the menu steps back while the plates stand in front of it
    for (const [id, names] of Object.entries(LIFT)) for (const n of names) part[n].position.z = home[n].p.z + 0.22 * (s.hover?.[id] ?? 0);
    const st = s.stack ?? 0; for (const [k, names] of Object.entries(layer)) for (const n of names) { const l = LAYERS[k] * smooth(k === 'Bezel' ? 0 : k === 'Dial' ? 0.08 : 0.2, k === 'Bezel' ? 0.8 : k === 'Dial' ? 0.9 : 1, st); part[n].position.z = home[n].p.z + l + (k === 'Dial' ? 0.22 * (s.hover?.gpu ?? 0) * (LIFT.gpu.includes(n) ? 1 : 0) : 0); }
    const apart = 0.62 * smooth(0.35, 1, st); for (const [n, d] of [['BezelA', 1], ['BezelB', -1]]) { const a = SPLIT - Math.PI / 2; part[n].position.x = home[n].p.x + d * apart * Math.cos(a) ; part[n].position.y = home[n].p.y + d * apart * Math.sin(a); }
    part.Dial.rotation.z = s.dial; part.DialPointer.rotation.z = s.dial;
    const c = s.compare ?? 0, d = s.divider ?? 0.5, own = s.chosen ?? 1, lit = 0.35 + 0.75 * s.room;
    for (const k of ['power', 'work']) {
      const { mine, off } = gauge[k], u = mine.material.uniforms, o = off.material.uniforms; u.to.value = Math.min(s[k], lerp(1.01, d, c)); u.glow.value = lit; mine.position.y = -0.035 - 0.15 * own * (1 - c); u.color.value.copy(silver).lerp(warm, own); u.words.value = said(s.level ?? 100);
      o.from.value = d; o.show.value = c; o.glow.value = lit; off.position.y = -0.035;
    }
    divide.position.x = d * GAUGE.len; divide.scale.set(1, 1, Math.max(0.001, c)); divide.visible = c > 0.01; outline.color.copy(silver).multiplyScalar(0.25 + 0.6 * s.room);
    const roll = s.roll ?? 0; for (const n of wheel) { part[n].position.x = home[n].p.x + ROLL.x * roll; part[n].position.y = home[n].p.y + ROLL.y * roll; part[n].position.z += (n === 'ShutterFront' || n === 'ShutterHub' ? 0 : home[n].p.z - part[n].position.z) + ROLL.z * roll; }
    const turn = (-roll * ROLL.length()) / 1.33; part.ShutterBack.quaternion.copy(home.ShutterBack.q); part.ShutterBack.rotateZ(turn); part.ShutterFront.quaternion.copy(home.ShutterFront.q); part.ShutterFront.rotateZ(turn + s.shutter);
    for (const f of fins) { const n = fins.length, wait = (n - 1 - f.i) * 0.055, t = smooth(wait, wait + 0.44, s.fins ?? 0); f.o.position.lerpVectors(home[f.o.name].p, f.to.position, t); f.o.quaternion.slerpQuaternions(home[f.o.name].q, f.to.quaternion, t); }
    blades(s.fan);
    M.Blade.envMapIntensity = scene.environmentIntensity * (1 + 4 * (s.blade ?? 0));
    part.Lever.rotation.y = part.LeverTip.rotation.y = s.lever;
    rail.read.material.color.copy(silver).lerp(warm, s.aiOwn ?? 1).multiplyScalar(1.7); rail.write.material.color.copy(rail.read.material.color); marks(rail.read, 1.66, s.readAt, s.read); marks(rail.write, 1.28, s.writeAt, s.write);
    grains.visible = s.grain > 0 && s.grain < 1; grains.material.uniforms.t.value = s.grain; grains.material.uniforms.size.value = (H * renderer.getPixelRatio()) / (2 * Math.tan((s.cam.fov * Math.PI) / 360));
    M.Path.uniforms.spot.value = s.spot; M.Path.uniforms.glow.value = s.path;
    // Inside the dial the air turns pale for a moment: one continuous change from the dark table to the lit wall.
    const h = s.haze ?? 0; scene.fog.density = 0.16 * h * h; scene.background.copy(ink).lerp(pale, h * 0.92); wash.intensity = 1.5 * h; M.Halo.color.set('#fff6e6').multiplyScalar(0.5 + 1.1 * Math.max(h, st));
    plan.material.uniforms.k.value = lidPlan.material.uniforms.k.value = s.section ?? 0; plan.visible = lidPlan.visible = (s.section ?? 0) > 0.001;
    room.intensity = 3.4 * s.room + 5 * h; const near = Object.entries(s.hover ?? {}).reduce((a, b) => (b[1] > a[1] ? b : a), ['', 0]);
    if (near[1] > 0.01) { const [x, y, z] = spots[near[0]]; glint.intensity = 26 * near[1]; glint.position.set(x - 1.2 + (s.sweep ?? 0), y - 1.6, z + 2.2); }
    else { glint.intensity = 14 * s.menu * (1 - h); glint.position.set(s.cam.at[0] + 5 * s.px - 1, s.cam.at[1] + 1.5 - 4 * s.py, s.cam.at[2] + 3.5); }
    scene.environmentRotation.z = 0.16 * s.px;                         // the studio strip follows the pointer along the metal edges
    pose(s.cam, s.px, s.py);
    const k = { open: 0, at: 2, go: 0, id: -1, seat: s.seats, shift: s.cam.shift, ...s.cards }; cards.forEach((x, i) => { stand(x, i, k); x.u.open.value = k.id === i ? (k.slide ? 1 : smooth(0.04, 0.42, k.go)) : 0; x.u.light.value = lerp(0.42, 1, Math.max(clamp(1 - Math.abs(i - k.at) * 0.62), (k.over ?? {})[i] ?? 0)); x.face.visible = k.open > 0.02 || k.go > 0; });
    const key = [s.lid, s.dial, s.shutter, s.lever, st, roll, s.fins ?? 0, k.open, k.at, k.go, ...(s.seats ?? [])].map((x) => x.toFixed(3)).join(); if (was.k !== key) { was.k = key; renderer.shadowMap.needsUpdate = true; }
  }
  const warm = new Color(WARM), silver = new Color(SILVER);
  return {
    info: renderer.info,
    resize(width, height, ratio) { W = width; H = height; cam.aspect = W / H; renderer.setPixelRatio(ratio); renderer.setSize(W, H, false); const c = renderer.domElement; for (const x of cards) x.u.size.value.set(c.width, c.height); },
    draw(s) { set(s); renderer.render(scene, cam); },
    /* The picture before, with only the blades moved on. */
    turn(a) { blades(a); renderer.render(scene, cam); },
    /* Asks the browser to prepare the shaders beside the page, so that the first picture doesn't hold up a scroll. */
    async warm(s) { set(s); await renderer.compileAsync(scene, cam); },
    /* Whether the picture just drawn is really there. An empty buffer is pure black; the darkest part of the scene is not. Call it in the same task as draw(). */
    real() { const g = renderer.getContext(), w = g.drawingBufferWidth, h = g.drawingBufferHeight, px = new Uint8Array(4); if (g.isContextLost() || w < 2 || h < 2) return false; for (const [x, y] of [[0.5, 0.5], [0.72, 0.42], [0.3, 0.3], [0.7, 0.75]]) { g.readPixels(Math.floor(w * x), Math.floor(h * y), 1, 1, g.RGBA, g.UNSIGNED_BYTE, px); if (px[0] + px[1] + px[2] > 6) return true; } return false; },
    /* Draws the view behind a plate once. While the plate travels to the lens it shows exactly this picture, so the last frame of the move is the first of the chapter. */
    behind(s) {
      const c = renderer.domElement; glass.setSize(c.width, c.height); set({ ...s, cards: undefined });
      renderer.setRenderTarget(glass); renderer.render(scene, cam); renderer.setRenderTarget(null);
    },
    /* Frees the picture once no plate shows it. */
    forget() { glass.dispose(); },
    /* The plate under a point of the canvas, in CSS pixels, or -1. */
    hit(x, y) { ray.setFromCamera(v2.set((x / W) * 2 - 1, 1 - (y / H) * 2), cam); const h = ray.intersectObjects(cards.map((c) => c.face), false)[0]; return h ? cards.findIndex((c) => c.face === h.object) : -1; },
    /* Where the front plate stands on the page. */
    plate(i) { const o = cards[i].face; return [[-1, -1], [1, -1], [1, 1], [-1, 1]].map(([a, b]) => { v.set((a * (CARD.w - 0.13)) / 2, (b * (CARD.h - 0.13)) / 2, 0); o.localToWorld(v).project(cam); return [((v.x + 1) / 2) * W, ((1 - v.y) / 2) * H]; }); },
    async pictures(urls) { await Promise.all(urls.map(async (u, i) => { const t = await loadTexture(u, true); cards[i].u.map.value = t; cards[i].u.has.value = 1; })); },
    /* Where a point of the instrument is on the page, in CSS pixels of the canvas. */
    project(p, c) { pose(c); v.set(...p).project(cam); return { x: ((v.x + 1) / 2) * W, y: ((1 - v.y) / 2) * H, seen: v.z < 1 }; },
    anchors: spots,
    gauge: GAUGE,
    /* After a lost context: lets go of the canvas without closing it, so that a new world can use it. */
    release() { renderer.dispose(); },
    dispose() { glass.dispose(); renderer.dispose(); renderer.forceContextLoss(); },
  };
}
