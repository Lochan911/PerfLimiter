/* Draws the instrument. It knows nothing about scrolling or measurements: the page hands it one complete view and it draws one frame. */
import {
  BufferAttribute, BufferGeometry, CanvasTexture, Color, DirectionalLight, DoubleSide, Group, InstancedMesh, Matrix4, Mesh, MeshBasicMaterial,
  MeshStandardMaterial, NeutralToneMapping, NoColorSpace, PCFShadowMap, PerspectiveCamera, PlaneGeometry, PMREMGenerator, PointLight, Points, RepeatWrapping, Scene, ShaderMaterial, SRGBColorSpace, TextureLoader, Vector3, WebGLRenderer,
} from 'three';
import { GLTFLoader } from 'three/examples/jsm/loaders/GLTFLoader.js';

const Z = 1, GPU = [-2.2, 1.4], WARM = '#e4af65', INK = '#0d0e0e';
const T0 = (134 * Math.PI) / 180, T1 = (46 * Math.PI) / 180;           // where both tracks start and end on the wall

/* A dark studio: one long softbox above, a thin rear strip, a low side card. Rendered once into reflections. */
function studio(renderer) {
  const s = new Scene(), card = (x, y, z, w, h, power, tint = '#ffffff') => {
    const m = new Mesh(new PlaneGeometry(w, h), new MeshBasicMaterial({ color: new Color(tint).multiplyScalar(power), side: DoubleSide }));
    m.position.set(x, y, z); m.lookAt(0, 0, 0); s.add(m);
  };
  s.background = new Color('#1c1c1b');
  card(-7, 5, 15, 17, 6.5, 6.2, '#fffaf2');
  card(2, 19, 6, 30, 2.4, 16, '#fbfaf6');
  card(17, -3, 6, 5, 12, 4, '#fff1dd');
  card(-17, -6, 5, 3, 14, 4);
  card(0, -18, 9, 16, 2, 4);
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

/* A strip of light whose lit length is a number from 0 to 1. */
const strip = (color, opts = {}) => new ShaderMaterial({
  uniforms: { color: { value: new Color(color) }, dim: { value: opts.dim ?? 0.07 }, lit: { value: 1 }, glow: { value: 1 }, spot: { value: -1 }, base: { value: opts.base ?? 1 } },
  vertexShader: 'varying vec2 v; void main(){ v = uv; gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0); }',
  fragmentShader: `varying vec2 v; uniform vec3 color; uniform float dim, lit, glow, spot, base;
    void main(){ float w = fwidth(v.x) + 1e-5, on = 1.0 - smoothstep(lit - w, lit + w, v.x), edge = smoothstep(0.0, .22, v.y) * smoothstep(0.0, .22, 1.0 - v.y);
      float near = spot < 0.0 ? 0.0 : exp(-pow((v.x - spot) / .045, 2.0));
      gl_FragColor = vec4(color * (mix(dim, base, on) + near * 1.4) * glow * mix(.55, 1.0, edge), 1.0);
      #include <tonemapping_fragment>
      #include <colorspace_fragment>
    }`, side: DoubleSide,
});
function wallBand(r, z0, z1, n = 128) {
  const p = [], uv = [], ix = [];
  for (let i = 0; i <= n; i++) { const a = T0 + (T1 - T0) * (i / n); for (const [z, v] of [[z0, 0], [z1, 1]]) { p.push(GPU[0] + r * Math.cos(a), GPU[1] + r * Math.sin(a), z); uv.push(i / n, v); } if (i) { const b = i * 2; ix.push(b - 2, b, b - 1, b - 1, b, b + 1); } }
  const g = new BufferGeometry(); g.setAttribute('position', new BufferAttribute(new Float32Array(p), 3)); g.setAttribute('uv', new BufferAttribute(new Float32Array(uv), 2)); g.setIndex(ix); return g;
}
const loadTexture = (url, colour) => new Promise((ok, no) => new TextureLoader().load(url, (t) => { t.colorSpace = colour ? SRGBColorSpace : NoColorSpace; t.anisotropy = 8; ok(t); }, undefined, no));

/* The model is stored gzipped; browsers unpack that themselves. */
async function loadModel(url) {
  const res = await fetch(url); if (!res.ok) throw new Error(`model ${res.status}`);
  const buffer = await new Response(res.body.pipeThrough(new DecompressionStream('gzip'))).arrayBuffer();
  return new GLTFLoader().parseAsync(buffer, '');
}

export async function createWorld(canvas, { base, menu, lost }) {
  const renderer = new WebGLRenderer({ canvas, antialias: true, alpha: false, powerPreference: 'default', stencil: false });
  canvas.addEventListener('webglcontextlost', (e) => { e.preventDefault(); lost?.(); });
  renderer.toneMapping = NeutralToneMapping; renderer.toneMappingExposure = 1; renderer.shadowMap.enabled = true; renderer.shadowMap.type = PCFShadowMap; renderer.shadowMap.autoUpdate = false;
  const [gltf, plateShade, tableShade, menuMap] = await Promise.all([
    loadModel(`${base}instrument.bin`), loadTexture(`${base}shade-plate.webp`), loadTexture(`${base}shade-table.webp`), loadTexture(menu, true)]);
  const scene = new Scene(); scene.background = new Color(INK); scene.environment = studio(renderer); scene.environmentIntensity = 0.8;
  const lines = brushed(512, false), rings = brushed(1024, true); lines.repeat.set(1, 1);
  const metal = (color, roughness, metalness = 1, extra = {}) => new MeshStandardMaterial({ color, roughness, metalness, vertexColors: true, ...extra });
  const M = {
    Aluminium: metal('#a8a7a1', 0.36), Steel: metal('#8d8c88', 0.24), Graphite: metal('#4a4b48', 0.4), Black: metal('#141514', 0.3, 0.15), Warm: metal(WARM, 0.28),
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
  root.traverse((o) => { part[o.name] = o; if (!o.isMesh) return; const n = o.material.name; o.material = M[n] ?? M.Dark; o.castShadow = !['Engrave', 'Light', 'Path', 'Lamp', 'Glass', 'Dark'].includes(n); o.receiveShadow = !['Path', 'Light', 'Lamp', 'Glass'].includes(n); });
  part.Panes.children[0].renderOrder = 5;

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
  const w = 9.9, h = (w * 772) / 720, panel = new Mesh(new PlaneGeometry(w, h), new ShaderMaterial({ transparent: true, uniforms: { map: { value: menuMap }, on: { value: 1 } },
    vertexShader: 'varying vec2 v; void main(){ v = uv; gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0); }',
    fragmentShader: `varying vec2 v; uniform sampler2D map; uniform float on; void main(){ vec2 s = vec2(720., 772.), q = abs((v - .5) * s) - s * .5 + 26.; float d = length(max(q, 0.)) - 26.;
      vec4 c = texture2D(map, v); gl_FragColor = vec4(mix(vec3(.02), c.rgb, on), 1. - smoothstep(-fwidth(d), 0., d));\n#include <colorspace_fragment>\n}` }));
  // Inside of the lid faces down when it is closed; the picture's top edge is away from the hinge.
  panel.position.set(0, -7.75, 0.375); panel.rotation.set(Math.PI, 0, 0); lid.add(panel);

  const tracks = { power: new Mesh(wallBand(3.24, 1.66, 1.77), strip('#f3efe6', { dim: 0.06 })), work: new Mesh(wallBand(3.24, 1.245, 1.355), strip(WARM, { dim: 0.06 })) };
  scene.add(tracks.power, tracks.work);

  // Marks that slide along the two rails behind the glass.
  const N = 34, mark = new PlaneGeometry(0.06, 0.27), rail = { read: new InstancedMesh(mark, new MeshBasicMaterial({ color: '#d9d5cb' }), N), write: new InstancedMesh(mark, new MeshBasicMaterial({ color: WARM }), N) };
  for (const r of Object.values(rail)) { r.rotation.x = Math.PI / 2; r.frustumCulled = false; scene.add(r); }
  const sx = 1.0 + 0.25, sy = -5.1 + 1.92, m4 = new Matrix4();
  function marks(r, z, t, share) { for (let i = 0; i < N; i++) { const u = (((i / N + t) % 1) + 1) % 1, on = u < share ? 1 : 0; m4.makeScale(on, on, on); m4.setPosition(-2.08 + u * 4.16, z, 0); r.setMatrixAt(i, m4); } r.position.set(sx, sy, 0); r.instanceMatrix.needsUpdate = true; }

  // One passage only: the bright rim of the second fan comes apart into metal dust and settles as the edge of the glass.
  const G = 1100, dust = new BufferGeometry(), from = new Float32Array(G * 3), to = new Float32Array(G * 3), rnd = new Float32Array(G * 3);
  let sd = 11; const rand = () => (sd = (sd * 16807) % 2147483647) / 2147483647;
  for (let i = 0; i < G; i++) {
    const u = i / G, a = -2.5 + 2.6 * u, r = 1.68 + (rand() - 0.5) * 0.1; from.set([4.85 + r * Math.cos(a), -0.1 + r * Math.sin(a), 1.22], i * 3);
    const pane = i % 4; to.set([1.0 + 0.16 * pane + 1.35 - 2.7 * u, -5.1 + 0.46 * pane + (rand() - 0.5) * 0.08, 2.74], i * 3); rnd.set([rand() - 0.5, rand() - 0.5, rand()], i * 3);
  }
  dust.setAttribute('position', new BufferAttribute(from, 3)); dust.setAttribute('to', new BufferAttribute(to, 3)); dust.setAttribute('rnd', new BufferAttribute(rnd, 3));
  const grains = new Points(dust, new ShaderMaterial({ transparent: true, depthWrite: false, uniforms: { t: { value: 0 }, size: { value: 1 } },
    vertexShader: `attribute vec3 to, rnd; uniform float t, size; varying float f; void main(){ float k = smoothstep(rnd.z * .3, .7 + rnd.z * .3, t), b = 4. * k * (1. - k);
      vec3 p = mix(position, to, k) + rnd * vec3(1.5, 1.5, 1.1) * b + vec3(.5, -.2, .7) * b * .7; vec4 m = modelViewMatrix * vec4(p, 1.); gl_Position = projectionMatrix * m; gl_PointSize = clamp(size * (.012 + .026 * fract(rnd.x * 13.7)) / -m.z, 1., 9.);
      f = smoothstep(0., .1, t) * (1. - smoothstep(.88, 1., t)) * (.35 + .65 * fract(rnd.y * 9.1)); }`,
    fragmentShader: 'varying float f; void main(){ vec2 q = abs(gl_PointCoord - .5); if (q.x + q.y > .5) discard; gl_FragColor = vec4(vec3(.93, .91, .87), f); }' }));
  grains.frustumCulled = false; grains.renderOrder = 6; scene.add(grains);

  const key = new DirectionalLight('#fff4e4', 1.35); key.position.set(-9, 7, 17); key.target.position.set(0, 0, 1); key.castShadow = true;
  Object.assign(key.shadow.camera, { left: -9, right: 9, top: 10, bottom: -9, near: 4, far: 34 }); key.shadow.mapSize.set(2048, 2048); key.shadow.bias = -0.0008; key.shadow.normalBias = 0.03; key.shadow.radius = 5; scene.add(key, key.target);
  const room = new PointLight('#ffe9cc', 0, 8, 1.1); room.position.set(GPU[0], GPU[1] - 0.6, 1.62); scene.add(room);
  const glint = new PointLight('#ffffff', 0, 14, 1.4); scene.add(glint);

  const cam = new PerspectiveCamera(40, 1, 0.05, 160); cam.up.set(0, 0, 1);
  const v = new Vector3(), aim = new Vector3(), ax = new Vector3(), was = {};
  const quarter = { front: part.ShutterFront.quaternion.clone() };
  const LIFT = { gpu: ['Dial', 'DialPointer'], cpu: ['ShutterFront', 'ShutterHub'], fans: ['RotorA', 'RotorB', 'HubMarkA', 'HubMarkB', 'HubDotA', 'HubDotB'], ai: ['Panes', 'PaneEdges'], restore: ['Lever', 'LeverTip'] };
  const home = Object.fromEntries(Object.values(LIFT).flat().map((n) => [n, part[n].position.z]));
  const spots = Object.fromEntries(Object.entries(part).filter(([n]) => n.startsWith('anchor_')).map(([n, o]) => [n.slice(7), o.position.toArray()]));
  spots.fans = [5.35, -0.5, 1.25];                                      // the fan that no other part hides from the front
  let W = 1, H = 1;
  function pose(c, px = 0, py = 0) {
    cam.fov = c.fov; cam.position.set(...c.pos); aim.set(...c.at);
    if (px || py) { v.copy(cam.position).sub(aim); v.applyAxisAngle(cam.up, -px * 0.026); ax.crossVectors(cam.up, v).normalize(); v.applyAxisAngle(ax, py * 0.014); cam.position.copy(aim).add(v); }
    cam.lookAt(aim); if (c.roll) cam.rotateZ(c.roll);
    cam.setViewOffset(W, H, -c.shift[0] * W, -c.shift[1] * H, W, H); cam.updateMatrixWorld();
  }
  return {
    info: renderer.info,
    resize(width, height, ratio) { W = width; H = height; cam.aspect = W / H; renderer.setPixelRatio(ratio); renderer.setSize(W, H, false); },
    draw(s) {
      lid.rotation.x = -s.lid; panel.material.uniforms.on.value = s.menu;
      part.Dial.rotation.z = s.dial; part.DialPointer.rotation.z = s.dial;
      tracks.power.material.uniforms.lit.value = s.power; tracks.work.material.uniforms.lit.value = s.work;
      tracks.power.material.uniforms.glow.value = tracks.work.material.uniforms.glow.value = s.room;
      part.ShutterFront.quaternion.copy(quarter.front); part.ShutterFront.rotateZ(s.shutter);
      part.RotorA.rotation.z = part.HubMarkA.rotation.z = s.fan; part.RotorB.rotation.z = part.HubMarkB.rotation.z = s.fan + 0.4;
      part.Lever.rotation.y = part.LeverTip.rotation.y = s.lever;
      marks(rail.read, 1.66, s.readAt, s.read); marks(rail.write, 1.28, s.writeAt, s.write);
      grains.visible = s.grain > 0 && s.grain < 1; grains.material.uniforms.t.value = s.grain; grains.material.uniforms.size.value = (H * renderer.getPixelRatio()) / (2 * Math.tan((s.cam.fov * Math.PI) / 360));
      M.Path.uniforms.spot.value = s.spot; M.Path.uniforms.glow.value = s.path;
      room.intensity = 3.4 * s.room; const near = Object.entries(s.hover ?? {}).reduce((a, b) => (b[1] > a[1] ? b : a), ['', 0]);
      for (const [id, names] of Object.entries(LIFT)) for (const n of names) part[n].position.z = home[n] + 0.22 * (s.hover?.[id] ?? 0);
      if (near[1] > 0.01) { const [x, y, z] = spots[near[0]]; glint.intensity = 26 * near[1]; glint.position.set(x - 1.2, y - 1.6, z + 2.2); }
      else { glint.intensity = 14 * s.menu; glint.position.set(s.cam.at[0] + 5 * s.px - 1, s.cam.at[1] + 1.5 - 4 * s.py, s.cam.at[2] + 3.5); }
      const k = `${s.lid.toFixed(3)}|${s.dial.toFixed(3)}|${s.shutter.toFixed(3)}|${s.lever.toFixed(3)}`; if (was.k !== k) { was.k = k; renderer.shadowMap.needsUpdate = true; }
      pose(s.cam, s.px, s.py); renderer.render(scene, cam);
    },
    /* Where a point of the instrument is on the page, in CSS pixels of the canvas. */
    project(p, c) { pose(c); v.set(...p).project(cam); return { x: ((v.x + 1) / 2) * W, y: ((1 - v.y) / 2) * H, seen: v.z < 1 }; },
    anchors: spots,
    dispose() { renderer.dispose(); renderer.forceContextLoss(); },
  };
}
