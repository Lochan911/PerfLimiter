# The measuring table of the film "The 35 W test". A scene of its own: no part, camera or texture of the website's instrument is used.
# Usage: blender --background --factory-startup --python-exit-code 1 --python web/film/the-35w-test/scene.py -- --out build/film35/frames
#        [--frames 0-89,240-359] [--every 1] [--samples 96] [--scale 100] [--cpu] [--save file.blend]
# An own light set, own lenses, and a fresh Blender file each time. Units: 1 = 1 cm. X runs along the strips, zero is the fixed block on the left, Z is up. Frame n of the film is n/30 s.
# Colours: silver = limits off, amber = the chosen setting. Lengths come from site/data/benchmarks.json, nothing is typed here.
import bpy, json, math, os, sys
from math import pi, cos, sin, radians as rad
from mathutils import Vector, Matrix

args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
opt = lambda k, d=None: args[args.index(k) + 1] if k in args else d
HERE = os.path.dirname(os.path.abspath(__file__)); ROOT = os.path.abspath(os.path.join(HERE, "../../.."))
OUT = os.path.abspath(opt("--out", os.path.join(ROOT, "build/film35/frames"))); os.makedirs(OUT, exist_ok=True)
rows = {r["level"]: r for r in json.load(open(os.path.join(ROOT, "site/data/benchmarks.json")))["gpu"]}
L = 24.0                                                        # both strips with limits off
POWER, WORK = rows[50]["power_w"] / rows[100]["power_w"], rows[50]["gflops"] / rows[100]["gflops"]
FPS = 30
SHOTS = {"open": (0, 89), "power": (240, 359), "work": (360, 479), "end": (648, 719)}

bpy.ops.wm.read_factory_settings(use_empty=True)
S = bpy.context.scene; S.render.fps = FPS; S.frame_start, S.frame_end = 0, 719
S.unit_settings.system = "METRIC"; S.unit_settings.scale_length = .01

# ---------- materials ----------
def material(name, color, rough, metal=1.0, grain=0.0, along=True, scale=1.0, coat=0.0):
    m = bpy.data.materials.new(name); m.use_nodes = True; nt = m.node_tree; b = nt.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = (*color, 1); b.inputs["Roughness"].default_value = rough; b.inputs["Metallic"].default_value = metal; b.inputs["Coat Weight"].default_value = coat
    if grain:                                                   # machining lines along or across the part
        tc = nt.nodes.new("ShaderNodeTexCoord"); mp = nt.nodes.new("ShaderNodeMapping"); n = nt.nodes.new("ShaderNodeTexNoise"); r = nt.nodes.new("ShaderNodeMapRange"); bp = nt.nodes.new("ShaderNodeBump")
        mp.inputs["Scale"].default_value = ((.35, 60, 60) if along else (60, .35, 60)); mp.inputs["Scale"].default_value = [v * scale for v in mp.inputs["Scale"].default_value]
        n.inputs["Detail"].default_value = 4; n.inputs["Scale"].default_value = 1
        r.inputs["To Min"].default_value, r.inputs["To Max"].default_value = rough - grain, rough + grain
        bp.inputs["Strength"].default_value = .06; bp.inputs["Distance"].default_value = .01
        nt.links.new(tc.outputs["Object"], mp.inputs["Vector"]); nt.links.new(mp.outputs["Vector"], n.inputs["Vector"]); nt.links.new(n.outputs["Fac"], r.inputs["Value"])
        nt.links.new(r.outputs["Result"], b.inputs["Roughness"]); nt.links.new(n.outputs["Fac"], bp.inputs["Height"]); nt.links.new(bp.outputs["Normal"], b.inputs["Normal"])
    return m
SILVER, AMBER = (.80, .79, .76), (.86, .40, .075)
M = {
    "Silver": material("Silver", (.86, .85, .82), .2), "Steel": material("Steel", (.55, .54, .52), .24, grain=.06), "Rod": material("Rod", (.72, .71, .69), .13),
    "Black": material("Black", (.011, .011, .011), .42, .5, grain=.07, scale=.6), "Body": material("Body", (.055, .055, .054), .36, .9, grain=.06, along=False, scale=.7),
    "Block": material("Block", (.075, .074, .071), .4, 1, grain=.07, along=False, scale=.6), "Dark": material("Dark", (.004, .004, .004), .6, 0), "Floor": material("Floor", (.012, .012, .012), .5, .3),
    "Ruler": material("Ruler", (.50, .49, .47), .34, grain=.05), "Ink": material("Ink", (.008, .008, .008), .5, 0), "Paint": material("Paint", (.78, .76, .71), .55, 0), "Witness": material("Witness", (.86, .85, .82), .35, .15),
    "Table": material("Table", (.0085, .0086, .0084), .5, 0),
}
# The strips change colour with the setting, so their colour is a number the film can animate.
def strip_material(name):
    m = material(name, SILVER, .3, grain=.07); nt = m.node_tree; b = nt.nodes["Principled BSDF"]; v = nt.nodes.new("ShaderNodeValue"); v.name = "setting"; x = nt.nodes.new("ShaderNodeMix"); x.data_type = "RGBA"
    x.inputs[6].default_value, x.inputs[7].default_value = (*SILVER, 1), (*AMBER, 1); nt.links.new(v.outputs[0], x.inputs[0]); nt.links.new(x.outputs[2], b.inputs["Base Color"]); return m
# Table: honed stone, a little uneven.
nt = M["Table"].node_tree; n = nt.nodes.new("ShaderNodeTexNoise"); n.inputs["Scale"].default_value = 1.6; n.inputs["Detail"].default_value = 9; r = nt.nodes.new("ShaderNodeMapRange"); r.inputs["To Min"].default_value, r.inputs["To Max"].default_value = .42, .66; nt.nodes["Principled BSDF"].inputs["Specular IOR Level"].default_value = .22
tc = nt.nodes.new("ShaderNodeTexCoord"); nt.links.new(tc.outputs["Object"], n.inputs["Vector"]); nt.links.new(n.outputs["Fac"], r.inputs["Value"]); nt.links.new(r.outputs["Result"], nt.nodes["Principled BSDF"].inputs["Roughness"])

# ---------- parts ----------
def link(o, m, parent=None, bevel=0.0, seg=3):
    S.collection.objects.link(o); o.data.materials.append(M[m] if isinstance(m, str) else m)
    if bevel: b = o.modifiers.new("edge", "BEVEL"); b.width, b.segments, b.limit_method, b.harden_normals = bevel, seg, "ANGLE", True
    for p in o.data.polygons: p.use_smooth = True
    o.data.set_sharp_from_angle(angle=rad(35))
    if parent: o.parent = parent
    return o
def box(name, x, y, z, m, parent=None, bevel=.05):
    v = [(a, b, c) for a in x for b in y for c in z]; f = [(0, 1, 3, 2), (4, 6, 7, 5), (0, 4, 5, 1), (2, 3, 7, 6), (0, 2, 6, 4), (1, 5, 7, 3)]
    me = bpy.data.meshes.new(name); me.from_pydata(v, [], f); me.update(); return link(bpy.data.objects.new(name, me), m, parent, bevel)
def turned(name, prof, m, at, axis="Z", parent=None, seg=72, knurl=0):
    """Turn an outline of (radius, height) pairs."""
    v, f = [], []; k = len(prof)
    for i in range(seg):
        a = 2 * pi * i / seg
        for r, h in prof:
            q = r * (1 - knurl * (i % 2)) if r > .9 * max(p[0] for p in prof) else r; v.append((q * cos(a), q * sin(a), h))
    for i in range(seg):
        for j in range(k - 1): a, b = i * k + j, ((i + 1) % seg) * k + j; f.append((a, b, b + 1, a + 1))
    me = bpy.data.meshes.new(name); me.from_pydata(v, [], f); me.validate(); me.update(); o = link(bpy.data.objects.new(name, me), m, parent); o.location = at
    if axis == "X": o.rotation_euler = (0, rad(90), 0)
    return o
def capscrew(x, y, z, r=.3, parent=None, turn=.2):
    """Socket head screw standing in its own counterbore."""
    turned("bore", [(0, .004), (r * 1.28, .004), (r * 1.28, .006)], "Dark", (x, y, z), parent=parent, seg=48)
    turned("screw", [(r * .52, -.02), (r * .52, .11), (r * .6, .13), (r * .93, .13), (r, .07), (r, 0)], "Steel", (x, y, z), parent=parent, seg=48)
    o = turned("socket", [(0, .02), (r * .54, .02)], "Dark", (x, y, z), parent=parent, seg=6); o.rotation_euler[2] = turn
FONT = None
for base in (bpy.utils.system_resource("DATAFILES", path="fonts") or "",):
    p = os.path.join(base, "Inter.woff2")
    if os.path.isfile(p): FONT = bpy.data.fonts.load(p)          # free font (OFL) that comes with Blender
def text(s, x, y, z, size, m="Paint", align="LEFT", parent=None, weight=.012, space=1.06):
    cu = bpy.data.curves.new(s, "FONT"); cu.body, cu.size, cu.align_x, cu.align_y, cu.offset, cu.space_character = s, size, align, "CENTER", weight, space
    if FONT: cu.font = FONT
    o = bpy.data.objects.new(s, cu); S.collection.objects.link(o); o.data.materials.append(M[m]); o.location = (x, y, z); o.parent = parent; return o

YA, YB = 2.7, -2.7; W = 1.9; RX = 29.2
box("Table", (-400, 400), (-400, 400), (-3, -1.6), "Table", bevel=0)
box("GrooveFloor", (-3, 30.6), (-6.3, 6.9), (-1.6, -.52), "Floor", bevel=.06)
for n, y in (("Top", (3.72, 7.0)), ("Mid", (-1.68, 1.68)), ("Low", (-6.4, -3.72))): box(f"Bed{n}", (-3, 30.7), y, (-.9, 0), "Black", bevel=.07)
box("ZeroBlock", (-13, 0), (-6.9, 7.5), (-1.55, 1.25), "Block", bevel=.1)
box("ZeroEdge", (-.34, -.16), (-6.2, 6.8), (1.24, 1.262), "Silver", bevel=0)
for y in (YA, YB): box("Mouth", (-.05, .004), (y - W / 2 - .07, y + W / 2 + .07), (-.5, .2), "Dark", bevel=0)
for y in (6.3, 0, -5.7): capscrew(-2.1, y, 1.25, .42, turn=y)
for y in (YA, YB): capscrew(-2.1, y, 1.25, .26, turn=1 + y)
# The fixed ruler between the strips, readable from both.
box("Ruler", (0, L + 4.9), (-.95, .95), (-.02, .07), "Ruler", bevel=.02)
for i in range(101):
    x, major, mid = L * i / 100, i % 10 == 0, i % 5 == 0; h = .52 if major else .34 if mid else .2; w = .028 if major else .016
    for s in (1, -1): box("tick", (x - w, x + w), sorted((s * .95, s * (.95 - h))), (.068, .0712), "Ink", bevel=0)
text("LIMITS OFF", L + .32, 0, .0715, .58, "Ink")
for x in (L + 4.1,): capscrew(x + .35, 0, .07, .2)
text("GPU POWER", .75, 6.2, .003, 1.0); text("THROUGHPUT", .75, -5.42, .003, 1.0)
for x in (15, 27.6): capscrew(x, 6.1, 0, .27, turn=x); capscrew(x, -5.45, 0, .27, turn=x + 1)
# Witness: a silver outline in the groove and two inlaid marks keep the original length.
for y in (YA, YB):
    a, b, k = y - W / 2, y + W / 2, .11
    box("w", (0, L), (a, a + k), (-.52, -.46), "Witness", bevel=0); box("w", (0, L), (b - k, b), (-.52, -.46), "Witness", bevel=0); box("w", (L - k, L), (a, b), (-.52, -.46), "Witness", bevel=0)
    for u, v in ((b + .16, b + 1.35) if y > 0 else (b + .16, b + .72), (a - .72, a - .16) if y > 0 else (a - 1.35, a - .16)): box("Witness", (L - .055, L + .055), (u, v), (-.02, .035), "Witness", bevel=.008)
# Rails with their end supports.
for y in (YA, YB):
    for s in (-1, 1): turned("Rail", [(0, 0), (.13, 0), (.15, .02), (.15, RX - .02), (.13, RX), (0, RX)], "Rod", (-.02, y + s * 1.42, .62), "X", seg=40)
    box("RailEnd", (RX - .4, RX + .7), (y - 2.0, y + 2.0), (-.02, 1.05), "Body", bevel=.07)
    for s in (-1, 1): capscrew(RX + .15, y + s * 1.42, 1.05, .22, turn=s)

def lane(name, y, share):
    """One strip with the stop that pushes it."""
    e = bpy.data.objects.new(name, None); S.collection.objects.link(e); e.location = (L, y, 0); m = strip_material(f"Strip{name}")
    s = box(f"Strip{name}", (-L - 6, 0), (-W / 2, W / 2), (-.49, .16), m, e, .045)
    for i in range(0, 11): box("mark", (-L * i / 10 - .014, -L * i / 10 + .014), (W / 2 - .42, W / 2 - .06), (.158, .1615), "Ink", e, 0) if 0 < i else None
    box("Blade", (.004, .2), (-W / 2 - .02, W / 2 + .02), (-.4, .92), "Steel", e, .03)
    box("Carriage", (.2, 2.5), (-1.86, 1.86), (.36, 1.18), "Body", e, .08)
    box("Bridge", (.55, 2.15), (-1.0, 1.0), (1.16, 1.36), "Steel", e, .05)
    for u in (.42, 1.68):
        for v in (-1.42, 1.42): turned("Bearing", [(.17, 0), (.3, 0), (.34, .04), (.34, .56), (.3, .6), (.17, .6)], "Steel", (u, v, .62), "X", e, 56)
    turned("Knob", [(0, .62), (.3, .62), (.34, .58), (.5, .58), (.56, .52), (.56, .1), (.5, .04), (.36, .04), (.36, 0)], "Rod", (1.35, 0, 1.36), parent=e, seg=120, knurl=.05)
    for u, v in ((.8, -.78), (.8, .78), (1.92, -.78), (1.92, .78)): capscrew(u, v, 1.36, .12, e, u + v)
    # Pointer to the ruler: its edge is the stop's edge.
    d = -1 if y > 0 else 1; me = bpy.data.meshes.new("Pointer"); z0, z1 = .19, .27; p = [(0, d * 1.7), (0, d * 2.28), (.16, d * 2.28), (1.0, d * 1.86), (1.0, d * 1.7)]
    v = [(a, b, z) for z in (z0, z1) for a, b in p]; k = len(p); me.from_pydata(v, [], [tuple(range(k)), tuple(range(k, 2 * k))] + [(i, (i + 1) % k, (i + 1) % k + k, i + k) for i in range(k)]); me.update(); link(bpy.data.objects.new("Pointer", me), "Silver", e, .008)
    return e, m, share
A, B = lane("Power", YA, POWER), lane("Work", YB, WORK)

# ---------- light ----------
def panel(name, at, look, w, h, power, tint=(1, .97, .92), camera=False):
    d = bpy.data.lights.new(name, "AREA"); d.shape, d.size, d.size_y, d.energy, d.color = "RECTANGLE", w, h, power, tint; o = bpy.data.objects.new(name, d); S.collection.objects.link(o)
    o.location = at; o.rotation_euler = (Vector(look) - Vector(at)).to_track_quat("-Z", "Y").to_euler(); o.visible_camera = camera; return o
S.world = bpy.data.worlds.new("W"); S.world.use_nodes = True; S.world.node_tree.nodes["Background"].inputs[0].default_value = (.010, .0101, .0103, 1)
strip_ = panel("LongStrip", (12, 26, 46), (12, 0, 0), 90, 5, 6.5e4); rear = panel("Rear", (30, 58, 12), (12, 0, 0), 80, 3, 2.6e4, (1, .98, .95)); warm = panel("Warm", (-14, -20, 9), (6, 0, 0), 5, 5, 5e3, (1, .62, .3))
sweep = panel("Sweep", (-60, 0, 80), (12, 0, 0), 16, 70, 2.2e4)
linked = bpy.data.collections.new("NoTable"); rear.light_linking.receiver_collection = linked     # the rear strip draws edges, it doesn't wash the table
for o in S.collection.objects:
    if o.type in {"MESH", "FONT"} and o.name != "Table": linked.objects.link(o)
flag = box("NegativeFill", (-30, 60), (-60, -59), (0, 40), "Dark", bevel=0); flag.visible_camera = False

# ---------- film ----------
clamp = lambda x: max(0.0, min(1.0, x)); smooth = lambda a, b, t: (lambda x: x * x * (3 - 2 * x))(clamp((t - a) / (b - a)))
settle = lambda a, b, t: 1 - (1 - clamp((t - a) / (b - a))) ** 3.2                       # quick travel, slow last millimetre
lerp = lambda a, b, k: a + (b - a) * k
cams = {}
def camera(name, lens, stop, focus=None):
    d = bpy.data.cameras.new(name); d.lens = lens; d.sensor_width = 36; d.clip_end = 2000; d.dof.use_dof = stop is not None
    if stop: d.dof.aperture_fstop = stop
    o = bpy.data.objects.new(name, d); S.collection.objects.link(o); cams[name] = o; return o
camera("open", 100, None); camera("power", 70, 1.1); camera("work", 100, None); camera("end", 50, 1.2)
def aim(o, pos, look, roll=0.0, focus=None):
    o.location = pos; d = Vector(look) - Vector(pos); o.rotation_euler = d.to_track_quat("-Z", "Y").to_euler() if abs(d.x) + abs(d.y) > .01 else (0, 0, 0)
    if focus: o.data.dof.focus_distance = (Vector(focus) - Vector(pos)).length
def pose(f):
    """Everything about frame f. Pure: the same frame always gives the same picture."""
    t = f / FPS; a = b = L; ca = cb = 0.0; key, k_rear, k_warm, k_sweep, sx, back = 1.0, 1.0, 1.0, 1.0, -60, (30, 58, 12)
    if f <= 180:                                                # both strips are pushed home, one after the other
        a, b = L + 2.6 * (1 - settle(.05, .62, t)), L + 2.6 * (1 - settle(.32, .95, t)); z = lerp(116, 111, smooth(0, 3, t)); aim(cams["open"], (13.6, 4.0, z), (13.6, 4.0, 0)); sx = lerp(-70, 95, smooth(.1, 3, t)); k_warm = .2; key = .55; k_sweep = .42
    elif f <= 359:
        k = settle(8.18, 9.5, t); a = L * lerp(1, POWER, k); ca = 1; cb = 1; s = smooth(8, 12, t); x = L * POWER
        aim(cams["power"], (lerp(31.6, 30.2, s), lerp(-19.0, -18.2, s), lerp(14.6, 13.6, s)), (lerp(14.0, 13.5, s), 3.6, 2.0), focus=(x + .3, YA - .5, .6)); key, k_rear, k_warm, k_sweep = .55, 1.5, 1.2, .0
    elif f <= 600:
        k = settle(12.25, 13.35, t); a = L * POWER; b = L * lerp(1, WORK, k); ca = cb = 1; z = lerp(114, 111, smooth(12, 16, t)); aim(cams["work"], (13.6, 4.0, z), (13.6, 4.0, 0)); sx = lerp(-46, 6, smooth(12, 16, t)); k_warm = .2; key = .5; k_sweep = .36
    else:
        s = smooth(21.6, 23.2, t); aim(cams["end"], (lerp(12.2, 12.9, s), -34, 25), (lerp(13.2, 13.7, s), 0, 4.7), focus=(13, 0, 0)); key, k_rear, k_warm, k_sweep = .3, .8, .6, 0; back = (2, 62, 42)
    return a, b, ca, cb, key, k_rear, k_warm, k_sweep, sx, back
def light(o, full, k): o.data.energy = full * k

frames = []
for part in opt("--frames", ",".join(f"{a}-{b}" for a, b in SHOTS.values())).split(","):
    a, _, b = part.partition("-"); frames += list(range(int(a), int(b or a) + 1))
frames = frames[::int(opt("--every", 1))]
R = S.render; R.engine = "CYCLES"; R.resolution_x, R.resolution_y, R.resolution_percentage = 1920, 1080, int(opt("--scale", 100)); R.image_settings.file_format = "JPEG"; R.image_settings.color_mode = "RGB"; R.image_settings.quality = 98
C = S.cycles; C.samples = int(opt("--samples", 96)); C.use_adaptive_sampling = True; C.adaptive_threshold = .015; C.use_denoising = True; C.denoiser = "OPENIMAGEDENOISE"; C.max_bounces = 6; C.caustics_reflective = C.caustics_refractive = False; C.sample_clamp_indirect = 4; R.use_persistent_data = True
R.use_motion_blur = True; R.motion_blur_shutter = .5; R.motion_blur_position = "START"
S.view_settings.view_transform = "AgX"; S.view_settings.look = "AgX - Medium High Contrast"
kind = "CPU"
if "--cpu" not in args:                                          # a graphics chip only makes this faster; it is never required
    pr = bpy.context.preferences.addons["cycles"].preferences
    for api in ("METAL", "OPTIX", "CUDA", "HIP"):
        try:
            pr.compute_device_type = api; pr.get_devices()
            if any(d.type == api for d in pr.devices):
                for d in pr.devices: d.use = d.type == api
                C.device = "GPU"; kind = api; break
        except TypeError: pass
print("DEVICE", kind, "POWER", round(POWER, 4), "WORK", round(WORK, 4), flush=True)

def key_objects(f):
    """Only this frame and the next are keyed, for the short blur of a moving part."""
    for o, m in ((A[0], 0), (B[0], 1)):
        if o.animation_data: o.animation_data_clear()
        for g in (f, f + 1): o.location.x = pose(min(g, 719))[m]; o.keyframe_insert("location", index=0, frame=g)
    last = pose(f); A[1].node_tree.nodes["setting"].outputs[0].default_value, B[1].node_tree.nodes["setting"].outputs[0].default_value = last[2], last[3]
    light(strip_, 6.5e4, last[4]); light(rear, 2.6e4, last[5]); light(warm, 5e3, last[6]); light(sweep, 2.2e4, last[7]); sweep.location.x = last[8]
    rear.location = last[9]; rear.rotation_euler = (Vector((12, 0, 0)) - Vector(last[9])).to_track_quat("-Z", "Y").to_euler()
for f in frames:
    shot = next((n for n, (a, b) in SHOTS.items() if a <= f <= b), None)
    if not shot: continue
    key_objects(f); S.camera = cams[shot]; C.seed = 35 + f; S.frame_set(f); R.filepath = os.path.join(OUT, f"b{f:04d}.jpg")
    if opt("--save"): bpy.ops.wm.save_as_mainfile(filepath=os.path.abspath(opt("--save"))); break
    bpy.ops.render.render(write_still=True)
print("DONE", len(frames), flush=True)
