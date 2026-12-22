# Builds the PerfLimiter instrument: one original object, 160 mm across, that the home page flies through.
# Writes instrument.glb (geometry only; the browser makes the materials) and baked contact shade.
# Usage: blender --background --factory-startup --python-exit-code 1 --python web/scene/build.py -- --out build/scene
# Units: 1 = 1 cm, Z up. Names must match web/scene/src/world.js. No text, logo or Apple part is modelled.
import bpy, math, os, sys
from math import pi, cos, sin, radians as rad
from mathutils import Matrix, Vector

args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
OUT = os.path.abspath(args[args.index("--out") + 1] if "--out" in args else "build/scene"); os.makedirs(OUT, exist_ok=True)
bpy.ops.wm.read_factory_settings(use_empty=True)
S = bpy.context.scene; S.unit_settings.system = "METRIC"; S.unit_settings.scale_length = .01
Z = 1.0                                             # top of the main plate
GPU, CPU, FANS, GLASS, SWITCH = (-2.2, 1.4), (2.85, -2.1), ((3.5, 3.3), (4.85, -.1)), (1.0, -5.1), (-3.65, -3.95)
MATS = {}
def mat(name):
    if name not in MATS:
        MATS[name] = bpy.data.materials.new(name)
    return MATS[name]
COLS = {}
def col(name):
    if name not in COLS:
        COLS[name] = bpy.data.collections.new(name); S.collection.children.link(COLS[name])
    return COLS[name]

def add(name, me, m, c, loc=(0, 0, 0), rot=(0, 0, 0), angle=32):
    me.materials.clear(); me.materials.append(mat(m))
    me.polygons.foreach_set("use_smooth", [True] * len(me.polygons)); me.set_sharp_from_angle(angle=rad(angle))
    o = bpy.data.objects.new(name, me); o.location, o.rotation_euler = loc, rot; col(c).objects.link(o)
    return o
def mesh(name, v, f):
    me = bpy.data.meshes.new(name); me.from_pydata(v, [], f); me.validate(); me.update(); return me

def rounded(pts, r, n=3, closed=True):
    """Round the corners of a polygon."""
    out = []; N = len(pts)
    for i, p in enumerate(pts):
        if not closed and i in (0, N - 1): out.append(p); continue
        a, b, c = Vector(pts[i - 1]), Vector(p), Vector(pts[(i + 1) % N]); u, w = (a - b), (c - b)
        k = min(r, u.length * .45, w.length * .45); p0, p1 = b + u.normalized() * k, b + w.normalized() * k
        for j in range(n + 1):
            t = j / n; q = p0 * (1 - t) ** 2 + b * 2 * t * (1 - t) + p1 * t * t; out.append(tuple(q))
    return out
def lathe(name, prof, m, c, seg=128, loc=(0, 0, 0), rot=(0, 0, 0), r=.04, closed=True, angle=32):
    """Turn a closed (radius, height) outline round Z."""
    p = rounded(prof, r) if r else prof; n = len(p); v = []; f = []
    for i in range(seg):
        a = 2 * pi * i / seg; v += [(x * cos(a), x * sin(a), z) for x, z in p]
    for i in range(seg):
        for j in range(n if closed else n - 1):
            a, b, d, e = i * n + j, i * n + (j + 1) % n, ((i + 1) % seg) * n + (j + 1) % n, ((i + 1) % seg) * n + j
            f.append((a, e, d, b))
    me = mesh(name, v, f); bm_clean(me); return add(name, me, m, c, loc, rot, angle)
def bm_clean(me):
    import bmesh
    bm = bmesh.new(); bm.from_mesh(me); bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-5); bmesh.ops.dissolve_degenerate(bm, edges=bm.edges, dist=1e-5)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces); bm.to_mesh(me); bm.free()
def plate(name, loops, z0, z1, m, c, bevel=.03, res=2, loc=(0, 0, 0), rot=(0, 0, 0), angle=32):
    """Flat part with holes and machined edges, from closed 2D outlines."""
    cu = bpy.data.curves.new(name, "CURVE"); cu.dimensions = "2D"; cu.fill_mode = "BOTH"
    cu.extrude, cu.bevel_depth, cu.bevel_resolution, cu.offset = (z1 - z0) / 2 - bevel, bevel, res, -bevel
    for L in loops:
        s = cu.splines.new("POLY"); s.points.add(len(L) - 1); s.use_cyclic_u = True
        for q, (x, y) in zip(s.points, L): q.co = (x, y, 0, 1)
    tmp = bpy.data.objects.new("tmp", cu); S.collection.objects.link(tmp); bpy.context.view_layer.update()
    me = bpy.data.meshes.new_from_object(tmp.evaluated_get(bpy.context.evaluated_depsgraph_get())); bpy.data.objects.remove(tmp)
    me.transform(Matrix.Translation((0, 0, (z0 + z1) / 2))); bm_clean(me); me.name = name
    return add(name, me, m, c, loc, rot, angle)
def ring(r, n=96, c=(0, 0), a0=0, a1=2 * pi):
    full = abs(a1 - a0 - 2 * pi) < 1e-6; k = n if full else n + 1
    return [(c[0] + r * cos(a0 + (a1 - a0) * i / n), c[1] + r * sin(a0 + (a1 - a0) * i / n)) for i in range(k)]
def sector(r0, r1, a0, a1, n=48, c=(0, 0)):
    return ring(r1, n, c, a0, a1) + ring(r0, n, c, a0, a1)[::-1]
def box(name, w, d, h, m, c, loc=(0, 0, 0), rot=(0, 0, 0), bevel=.02):
    return plate(name, [rounded([(-w / 2, -d / 2), (w / 2, -d / 2), (w / 2, d / 2), (-w / 2, d / 2)], bevel, 2)], 0, h, m, c, min(bevel, h * .3), 1, loc, rot)
def join(name, objs):
    bpy.ops.object.select_all(action="DESELECT")
    for o in objs: o.select_set(True)
    bpy.context.view_layer.objects.active = objs[0]; bpy.ops.object.transform_apply(location=False, rotation=True, scale=True); bpy.ops.object.join(); objs[0].name = name; return objs[0]
def ticks(name, spec, m, c, loc=(0, 0, 0), h=.012, parent_rot=(0, 0, 0)):
    """Fine inlaid marks: (angle, r0, r1, width)."""
    v, f = [], []
    for a, r0, r1, w in spec:
        d, t = Vector((cos(a), sin(a))), Vector((-sin(a), cos(a))) * w / 2; b = len(v)
        q = [d * r0 - t, d * r1 - t, d * r1 + t, d * r0 + t]
        v += [(x, y, h) for x, y in q]; f.append((b, b + 1, b + 2, b + 3))
    return add(name, mesh(name, v, f), m, c, loc, parent_rot)
def screw(x, y, z, r=.13, turn=0.0, c="Case"):
    o = lathe("Screw", [(0, 0), (r, 0), (r, .06), (r * .88, .085), (0, .085)], "Steel", c, 16, (x, y, z), r=0)
    s = box("Slot", r * 1.7, r * .24, .004, "Dark", c, (x, y, z + .083), (0, 0, turn), .004); return [o, s]
def empty(name, loc, c="Path", rot=(0, 0, 0)):
    o = bpy.data.objects.new(name, None); o.location, o.rotation_euler = loc, rot; o.empty_display_size = .3; col(c).objects.link(o)

# ---------- case ----------
lathe("CaseBody", [(0, 0), (7.3, 0), (7.75, .28), (8, .75), (8, 2.45), (7.86, 2.8), (7.42, 2.8), (7.3, 2.66), (7.3, 2.32), (6.78, 2.32), (6.7, 2.24), (6.7, .5), (0, .5)], "Aluminium", "Case", 144, r=.05)
lathe("CaseBand", [(8.0, 1.05), (8.035, 1.07), (8.035, 1.13), (8.0, 1.15)], "Dark", "Case", 192, r=0)
plate("Plate", [ring(6.7, 160), ring(1.68, 72, FANS[0]), ring(1.68, 72, FANS[1])], .82, Z, "Plate", "Case", .02, 1)
# gauge scale on the lip: 11 long marks like the app's sliders, open at the bottom like the menu-bar icon
A0, A1 = rad(228), rad(-48)
at = lambda k: A0 + (A1 - A0) * k
ticks("LipTicks", [(at(i / 50), 6.86 if i % 5 else 6.84, 7.05 if i % 5 else 7.22, .022 if i % 5 else .045) for i in range(51)], "Engrave", "Case", (0, 0, 2.32))
ticks("EntryTick", [(rad(-97), 6.78, 7.26, .07)], "Light", "Path", (0, 0, 2.323))
# five seats in the rim. The chapter plates stand in them; a plate's top edge ends flush with the metal.
CARD_R, CARD_W, CARD_H, CARD_T = 7.64, 2.2, 2.46, .1; CARD_A = [rad(-90 + 28 * (i - 2)) for i in range(5)]
seats = []
for i, a in enumerate(CARD_A):
    seats.append(box("Seat", CARD_W + .1, CARD_T + .07, .004, "Dark", "Cards", (CARD_R * cos(a), CARD_R * sin(a), 2.799), (0, 0, a + pi / 2), .03))
join("Seats", seats)
for i, a in enumerate(CARD_A):
    # Origin: the middle of the plate. Width X, height Z, picture side -Y.
    c = plate(f"Card{i}", [rounded([(-CARD_W / 2, -CARD_H / 2), (CARD_W / 2, -CARD_H / 2), (CARD_W / 2, CARD_H / 2), (-CARD_W / 2, CARD_H / 2)], .16, 6)], -CARD_T / 2, CARD_T / 2, "Aluminium", "Cards", .028, 3)
    pins = [lathe("Pin", [(0, -.1), (.028, -.1), (.045, -.07), (.045, .02), (0, .02)], "Steel", "Cards", 16, (x, -CARD_H / 2, 0), (rad(-90), 0, 0), r=0) for x in (-.7, .7)]
    c = join(f"Card{i}", [c] + pins); c.data.transform(Matrix.Rotation(rad(90), 4, "X")); c.location = (CARD_R * cos(a), CARD_R * sin(a), 2.812 - CARD_H / 2); c.rotation_euler = (0, 0, a + pi / 2)
parts = []
for a in (18, 58, 123, 171, 214, 247, 291, 331): parts += screw(6.32 * cos(rad(a)), 6.32 * sin(rad(a)), Z, .15, rad(a * 3))
# ---------- lid, pivot on the hinge ----------
H = (0, 8.0, 2.8)
lid = [lathe("LidShell", [(0, .62), (7.2, .62), (7.78, .5), (8, .22), (8, 0), (7.62, 0), (7.5, .12), (7.45, .36), (7.3, .42), (0, .42)], "Aluminium", "Case", 144, r=.05)]
for o in lid: o.data.transform(Matrix.Translation((0, -8, 0))); o.location = H
o = lathe("LidGlass", [(0, .405), (7.32, .405), (7.32, .385), (0, .385)], "Black", "Case", 128, r=0); o.data.transform(Matrix.Translation((0, -8, 0))); o.location = H; lid.append(o)
# the menu-bar gauge, drawn as in the app: arc open at the bottom, needle to the upper left
g = 7.4 / 10; k = 4.6 / 7.4
i0, i1 = math.atan2(-4.2, -5.6) % (2 * pi), math.atan2(-4.2, 5.6)
arc = plate("LidArc", [sector(4.6 - .28, 4.6 + .28, i1, i0, 96)], .618, .632, "Light", "Case", .003, 1)
nd = Vector((-2.8, 4)).normalized(); q = Vector((-nd.y, nd.x)); L = 4.88 * k
needle = plate("LidNeedle", [[tuple(q * -.28), tuple(nd * L + q * -.2), tuple(nd * L + q * .2), tuple(q * .28)]], .618, .632, "Light", "Case", .003, 1)
hub = plate("LidHub", [ring(.87, 48)], .618, .634, "Light", "Case", .003, 1)
icon = join("LidIcon", [arc, needle, hub]); icon.data.transform(Matrix.Translation((0, -8.6, 0))); icon.location = H
hinge = []
for x in (-1.5, 0, 1.5):
    o = lathe("Hinge", [(0, -.72), (.2, -.72), (.2, .72), (0, .72)], "Steel", "Case", 32, (x, 8.12, 2.72), (0, rad(90), 0), r=.03); hinge.append(o)
parts += [join("HingeAll", hinge)]
# ---------- 01 power dial: a covered round room ----------
gx, gy = GPU; W0, W1 = 3.36, 4.02
gapA, gapB = (rad(-113), rad(-79)), (rad(-33), rad(-3))      # way in, way out
long_ = plate("WallLong", [sector(W0, W1, gapB[1], gapA[0] + 2 * pi, 120)], Z, 2.42, "Graphite", "GPU_Dial", .045, 2, (gx, gy, 0))
short = plate("WallShort", [sector(W0, W1, gapA[1], gapB[0], 24)], Z, 2.42, "Graphite", "GPU_Dial", .045, 2, (gx, gy, 0))
top = plate("DialScale", [ring(4.06, 160), ring(3.3, 160)], 2.42, 2.52, "Aluminium", "GPU_Dial", .02, 1, (gx, gy, 0))
ticks("DialTicks", [(at(i / 50), 3.78 if i % 5 else 3.62, 3.95, .02 if i % 5 else .045) for i in range(51)], "Engrave", "GPU_Dial", (gx, gy, 2.522), .004)
# knob: knurled, with skylight slots that light the room below
kn = 84; outline = []
for i in range(kn):
    a = 2 * pi * i / kn; s = pi / kn
    outline += [(3.24 * cos(a - s * .5), 3.24 * sin(a - s * .5)), (3.24 * cos(a + s * .35), 3.24 * sin(a + s * .35)), (3.17 * cos(a + s * .75), 3.17 * sin(a + s * .75)), (3.17 * cos(a + s * 1.3), 3.17 * sin(a + s * 1.3))]
slots = [sector(1.15, 2.15, a - rad(4.2), a + rad(4.2), 5) for a in (2 * pi * i / 12 + rad(15) for i in range(12))]
dial = [plate("Knob", [outline] + slots, 2.36, 2.86, "Aluminium", "GPU_Dial", .025, 0, (gx, gy, 0)),
        lathe("KnobCap", [(0, 2.8), (.92, 2.8), (.92, 2.94), (.7, 2.98), (0, 2.98)], "Steel", "GPU_Dial", 72, (gx, gy, 0), r=.03),
        lathe("KnobFace", [(2.3, 2.85), (2.3, 2.885), (2.34, 2.9), (3.02, 2.9), (3.06, 2.885), (3.06, 2.85)], "Ceramic", "GPU_Dial", 144, (gx, gy, 0), r=.012)]
join("Dial", dial)
ticks("DialPointer", [(0, 2.36, 3.04, .09)], "Warm", "GPU_Dial", (gx, gy, 2.901), .004)
# The dial is built in three layers over the wall. They lift apart along four keyed pins: split bezel, scale with its knob, optical plate.
PIN = [rad(a) for a in (38, 128, 208, 318)]
for n, a0 in (("A", rad(38 + 45)), ("B", rad(38 + 225))):
    half = plate("Half", [sector(4.0, 4.3, a0 - pi / 2 + .004, a0 + pi / 2 - .004, 90)], 2.38, 2.66, "Aluminium", "GPU_Dial", .035, 2)
    lip = plate("Lip", [sector(3.9, 4.1, a0 - pi / 2 + .004, a0 + pi / 2 - .004, 90)], 2.55, 2.645, "Aluminium", "GPU_Dial", .018, 1)
    keys = [box("Key", .3, .26, .11, "Steel", "GPU_Dial", (4.15 * cos(a0 + d), 4.15 * sin(a0 + d), 2.62), (0, 0, a0 + d), .03) for d in (-1.1, 0, 1.1)]
    b = join(f"Bezel{n}", [half, lip] + keys); b.location = (gx, gy, 0)
pins = [lathe("Pin", [(0, 1.2), (.05, 1.2), (.085, 1.27), (.085, 2.46), (0, 2.46)], "Steel", "GPU_Dial", 20, (3.72 * cos(a), 3.72 * sin(a), 0), r=0) for a in PIN]
o = join("DialPins", pins); bpy.ops.object.transform_apply(location=True, rotation=False, scale=False); o.location = (gx, gy, 0)
o = join("Sockets", [lathe("Socket", [(0, 2.424), (.13, 2.424), (.13, 2.42), (0, 2.42)], "Dark", "GPU_Dial", 24, (gx + 3.72 * cos(a), gy + 3.72 * sin(a), 0), r=0) for a in PIN])
lathe("OpticGlass", [(0, 2.33), (3.2, 2.33), (3.2, 2.35), (0, 2.35)], "Glass", "GPU_Dial", 96, (gx, gy, 0), r=0)
ring_ = lathe("OpticRing", [(3.06, 2.3), (3.32, 2.3), (3.32, 2.355), (3.1, 2.355), (3.06, 2.34)], "Steel", "GPU_Dial", 128, (gx, gy, 0), r=.01)
lathe("OpticHalo", [(2.86, 2.322), (3.05, 2.322), (3.05, 2.328), (2.86, 2.328)], "Halo", "GPU_Dial", 128, (gx, gy, 0), r=0)
ticks("OpticMarks", [(at(i / 10), 2.45, 2.72, .03) for i in range(11)], "Halo", "GPU_Dial", (gx, gy, 0), 2.326)
# The bright lower edge of the plate comes down as the upper edge of the measuring wall.
WY = gy + 2.5
bar = [box("Bar", 3.86, .05, .05, "Steel", "GPU_Dial", (gx, WY - .02, 2.02), (0, 0, 0), .012)] + [box("Strut", .06, .05, .3, "Steel", "GPU_Dial", (gx + x, WY - .02, 2.05), (0, 0, 0), .01) for x in (-1.8, 1.8)]
join("OpticBar", bar); box("OpticEdge", 3.84, .03, .016, "Halo", "GPU_Dial", (gx, WY - .035, 2.005), (0, 0, 0), .004)
# inside: a flat measuring wall. Two recessed channels share one zero and one ruler of eleven marks.
T0, T1 = rad(134), rad(46)
back_ = [box("Back", 4.06, .1, 1.0, "Black", "GPU_Dial", (gx, WY + .07, 1.03), (0, 0, 0), .02)]
for z in (1.86, 1.7, 1.42, 1.26): back_.append(box("Rib", 3.98, .06, .022, "Black", "GPU_Dial", (gx, WY + .0, z), (0, 0, 0), .006))
for x in (-1.97, 1.97): back_.append(box("End", .05, .08, .96, "Black", "GPU_Dial", (gx + x, WY + .0, 1.05), (0, 0, 0), .012))
join("GaugeBack", back_)
join("GaugeMarks", [box("Mark", .02 if i % 5 else .032, .012, .09 if i % 5 else .15, "Aluminium", "GPU_Dial", (gx - 1.9 + 3.8 * i / 10, WY + .012, 1.525 if i % 5 else 1.495), (0, 0, 0), .003) for i in range(11)])
ticks("RoomTicks", [(T0 + (T1 - T0) * i / 20, 2.86, 3.02 if i % 5 else 3.12, .018 if i % 5 else .035) for i in range(21)], "Engrave", "GPU_Dial", (gx, gy, Z), .004)
lathe("RoomStep", [(2.76, Z), (2.72, Z + .05), (2.62, Z + .05), (2.58, Z)], "Steel", "GPU_Dial", 128, (gx, gy, 0), r=0, closed=False)
# ---------- 02 rotary shutter ----------
AX = Vector((cos(rad(232)) * cos(rad(30)), sin(rad(232)) * cos(rad(30)), sin(rad(30))))
ROT = AX.to_track_quat("Z", "Y").to_euler(); CC = Vector((*CPU, 2.18)); N = 12
def slotted(r0, r1, width, rin, rout, n=N):
    return [sector(r0, r1, 2 * pi * i / n - width / 2, 2 * pi * i / n + width / 2, 8) for i in range(n)]
teeth = []
for i in range(36):
    a = 2 * pi * i / 36; teeth += [(1.21 * cos(a), 1.21 * sin(a)), (1.33 * cos(a + .035), 1.33 * sin(a + .035)), (1.33 * cos(a + .06), 1.33 * sin(a + .06)), (1.22 * cos(a + .12), 1.22 * sin(a + .12))]
full = 2 * pi / N * .52
plate("ShutterBack", [teeth] + slotted(.52, 1.09, full, 0, 0), -.05, .03, "Steel", "CPU_Wheel", .012, 1, CC, ROT)
plate("ShutterFront", [ring(1.17, 96), ring(.3, 32)] + slotted(.5, 1.11, full, 0, 0), .09, .15, "Graphite", "CPU_Wheel", .012, 1, CC, ROT)
lathe("ShutterHub", [(0, .1), (.36, .1), (.36, .22), (.22, .3), (0, .3)], "Warm", "CPU_Wheel", 48, CC, ROT, r=.03)
lathe("ShutterLamp", [(.46, -.13), (1.13, -.13), (1.13, -.16), (.46, -.16)], "Lamp", "CPU_Wheel", 96, CC, ROT, r=0)
lathe("ShutterCan", [(0, -.3), (1.17, -.3), (1.23, -.24), (1.23, -.08), (1.16, -.08), (1.16, -.2), (0, -.2)], "Graphite", "CPU_Wheel", 96, CC, ROT, r=.02)
back = CC - AX * .34
post = [box("Post", .34, .5, back.z - Z + .1, "Aluminium", "CPU_Wheel", (back.x, back.y, Z), (0, 0, rad(232 + 90)), .05), box("Foot", 1.1, .7, .14, "Aluminium", "CPU_Wheel", (back.x, back.y, Z), (0, 0, rad(232 + 90)), .05)]
join("ShutterPost", post)
# It rolls aside on this rail and uncovers the mouth of the air channel.
ROLL = Vector((cos(rad(322)), sin(rad(322)), 0)) * 1.72 + Vector((0, 0, .3)); empty("anchor_roll", tuple(ROLL))
r0 = Vector((back.x, back.y, 0)); rl = []
for d in (-.27, .27):
    q = Vector((-sin(rad(322)), cos(rad(322)), 0)) * d; m_ = r0 + q + ROLL * .42
    rl.append(box("Rail", 2.5, .07, .07, "Steel", "CPU_Wheel", (m_.x, m_.y, Z), (0, 0, rad(322)), .015))
join("ShutterRail", rl)
# ---------- 03 fans ----------
def blade(n=13, hub=.5, tip=1.5):
    v, f = [], []; R, C = 8, 2
    for b in range(n):
        base = len(v); a = 2 * pi * b / n
        for side in (0, 1):
            for i in range(R + 1):
                s = i / R; r = hub * .92 + (tip - hub * .92) * s; sweep = .62 * s ** 1.4; chord = .36 * (1 - .18 * s) / r * (r * .55 + .45)
                for j in range(C + 1):
                    u = j / C; th = a + sweep + (u - .5) * chord * 1.5; z = .32 - .44 * u + .05 * sin(pi * u) + (.022 if side else -.022) * (1 - (2 * u - 1) ** 2 * .7)
                    v.append((r * cos(th), r * sin(th), z))
        w, h = C + 1, R + 1; I = lambda s, i, j: base + s * w * h + i * w + j
        for i in range(R):
            for j in range(C):
                f.append((I(1, i, j), I(1, i, j + 1), I(1, i + 1, j + 1), I(1, i + 1, j))); f.append((I(0, i, j), I(0, i + 1, j), I(0, i + 1, j + 1), I(0, i, j + 1)))
        for j in range(C): f.append((I(0, R, j), I(1, R, j), I(1, R, j + 1), I(0, R, j + 1)))
        for i in range(R): f.append((I(0, i, 0), I(1, i, 0), I(1, i + 1, 0), I(0, i + 1, 0))); f.append((I(0, i, C), I(0, i + 1, C), I(1, i + 1, C), I(1, i, C)))
    return mesh("Blades", v, f)
for n, (x, y) in zip("AB", FANS):
    c = f"Fan_{n}"; zc = .74
    b = add(f"Blades{n}", blade(), "Steel", c, (x, y, zc), angle=40)
    h = lathe(f"Hub{n}", [(0, -.2), (.5, -.2), (.5, .3), (.4, .4), (0, .4)], "Graphite", c, 56, (x, y, zc), r=.06); join(f"Rotor{n}", [b, h])
    lathe(f"HubDot{n}", [(0, .4), (.1, .4), (.1, .415), (0, .415)], "Warm", c, 24, (x, y, zc), r=0)
    ticks(f"HubMark{n}", [(rad(20), .2, .36, .035)], "Engrave", c, (x, y, zc), .403)
    lathe(f"Collar{n}", [(1.58, .5), (1.58, 1.16), (1.63, 1.22), (1.74, 1.22), (1.79, 1.16), (1.79, Z - .01), (1.66, Z - .01), (1.66, .5)], "Aluminium", c, 96, (x, y, 0), r=.02)
    sc = []
    for k_ in range(4): a_ = rad(45 + 90 * k_ + (20 if n == "B" else -8)); sc += screw(x + 1.685 * cos(a_), y + 1.685 * sin(a_), 1.205, .062, a_ * 2, c)
    join(f"ShroudScrews{n}", sc); lathe(f"Groove{n}", [(1.6, 1.222), (1.615, 1.224), (1.63, 1.2222)], "Dark", c, 96, (x, y, 0), r=0, closed=False)
    lathe(f"Well{n}", [(0, .5), (1.6, .5), (1.6, .53), (0, .53)], "Black", c, 48, (x, y, 0), r=0)
# ---------- the air channel between shutter and fans ----------
D0, D1, D2, DZ = Vector((2.27, -.8)), Vector((2.42, .15)), Vector((2.52, 1.02)), 1.6
def way(t): return D0 * (1 - t) ** 2 + D1 * 2 * t * (1 - t) + D2 * t * t
def heading(t): d = (D1 - D0) * (1 - t) + (D2 - D1) * t; return math.atan2(d.y, d.x)
def stand(t): p = way(t); return (p.x, p.y, DZ), (rad(90), 0, heading(t) + pi / 2)      # local X across, local Y up, local Z along the channel
def arch(ro, ri, foot, n=26):
    o_ = [(ro * cos(pi * i / n), ro * sin(pi * i / n)) for i in range(n + 1)]; i_ = [(ri * cos(pi * i / n), ri * sin(pi * i / n)) for i in range(n + 1)]
    return [(ro, foot)] + o_ + [(-ro, foot), (-ri, foot)] + i_[::-1] + [(ri, foot)]
FINS = 11
for i in range(FINS):
    # At rest the fins form one block near the fans. Open, they stand evenly along the whole channel.
    p, r_ = stand(.97 - .062 * i); fin = plate(f"Fin{i}", [arch(.655, .5, -.5)], -.045, .045, "Aluminium", "Duct", .012, 1, p, r_, 40)
    p, r_ = stand(.95 - .9 * i / (FINS - 1)); empty(f"anchor_fin{i}", p, "Duct", r_)
fr = []
for t in (.0, 1.0): p, r_ = stand(t); fr.append(plate("Frame", [arch(.71, .52, -.6)], -.05, .05, "Graphite", "Duct", .02, 2, p, r_, 40))
for ang in (18, 90, 162):                                                       # the rods the fins slide on
    v, f_ = [], []; K_, Q = 18, 10
    for k_ in range(K_ + 1):
        p, h_ = way(k_ / K_), heading(k_ / K_); side = Vector((sin(h_), -cos(h_), 0)); c_ = Vector((p.x, p.y, DZ)) + side * .59 * cos(rad(ang)) + Vector((0, 0, .59 * sin(rad(ang))))
        for q_ in range(Q): u_ = 2 * pi * q_ / Q; v.append(tuple(c_ + side * .03 * cos(u_) + Vector((0, 0, .03 * sin(u_)))))
        if k_: f_ += [((k_ - 1) * Q + q_, (k_ - 1) * Q + (q_ + 1) % Q, k_ * Q + (q_ + 1) % Q, k_ * Q + q_) for q_ in range(Q)]
    fr.append(add("Rod", mesh("Rod", v, f_), "Steel", "Duct"))
bpy.ops.object.select_all(action="DESELECT")
join("DuctFrame", fr[:2]); join("DuctRods", fr[2:])
# ---------- 04 smoked glass ----------
sx, sy = GLASS
for i in range(4): box(f"Pane{i}", 2.7, .11, 1.62, "Glass", "Memory_Glass", (sx + .16 * i, sy + .46 * i, Z + .12), (0, 0, 0), .03)
edges = [box("PaneEdge", 2.66, .07, .012, "Aluminium", "Memory_Glass", (sx + .16 * i, sy + .46 * i, Z + 1.738), (0, 0, 0), .003) for i in range(4)]; join("PaneEdges", edges)
join("Panes", [bpy.data.objects[f"Pane{i}"] for i in range(4)])
sh = [box("Shoe", .2, 2.0, .3, "Aluminium", "Memory_Glass", (sx + x, sy + .7, Z), (0, 0, rad(-19) * 0), .04) for x in (-1.02, 1.5)]
join("Shoes", sh)
for n, z in (("Read", 1.62), ("Write", 1.24)):
    box(f"Rail{n}", 2.95, .1, .05, "Graphite", "Memory_Glass", (sx - .425, sy + 1.98, Z + z - Z - .0), (0, 0, 0), .012)
box("RailBack", 2.95, .08, 1.05, "Black", "Memory_Glass", (sx - .425, sy + 2.1, Z), (0, 0, 0), .02)
# ---------- 05 return switch ----------
wx, wy = SWITCH
lathe("SwitchBase", [(0, Z - .01), (1.12, Z - .01), (1.12, Z + .16), (1.02, Z + .24), (.5, Z + .24), (.42, Z + .14), (0, Z + .14)], "Aluminium", "Restore", 96, (wx, wy, 0), r=.03)
lever = [lathe("Lever", [(0, -.1), (.12, -.1), (.1, .3), (.13, .95), (.24, 1.12), (.27, 1.3), (.2, 1.46), (0, 1.5)], "Steel", "Restore", 40, (wx, wy, Z + .2), r=.05)]
lathe("LeverTip", [(0, 1.49), (.2, 1.455), (.275, 1.3), (.255, 1.18)], "Warm", "Restore", 40, (wx, wy, Z + .2), r=0, closed=False)
ticks("SwitchMarks", [(rad(180), .62, .92, .06), (0, .62, .92, .06)], "Engrave", "Restore", (wx, wy, Z + .242), .003)
# ---------- the path of light ----------
P = [(-.82, -6.68), (-1.35, -5.3), (-1.95, -3.7), (-2.55, -2.3), (-2.5, -.6), (-1.6, .5), (-.4, .75), (.7, .62), (1.55, .15), (1.75, -.9), (1.5, -2.2), (2.3, -2.95), (3.75, -2.6), (3.4, -1.2), (2.85, .2), (3.3, 1.35), (4.6, 1.92), (5.75, 1.75), (6.85, .3), (6.6, -1.8), (5.1, -3.6), (3.9, -4.3), (3.0, -3.75), (1.4, -3.4), (-.2, -3.45), (-.95, -4.3), (-.98, -5.6), (-.84, -6.62)]
P = [p if math.hypot(*p) < 6.55 else tuple(Vector(p).normalized() * 6.55) for p in P]; P[0] = (-.82, -6.62)
def spline(p, n=14):
    out = []
    for i in range(len(p) - 1):
        a, b, c, d = (Vector(p[max(0, min(len(p) - 1, k))]) for k in (i - 1, i, i + 1, i + 2))
        for j in range(n):
            t = j / n; out.append(.5 * (2 * b + (c - a) * t + (2 * a - 5 * b + 4 * c - d) * t * t + (3 * b - a - 3 * c + d) * t ** 3))
    return out + [Vector(p[-1])]
C = spline(P); D = [0]
for a, b in zip(C, C[1:]): D.append(D[-1] + (b - a).length)
def ribbon(name, w, z, m):
    v, f, uv = [], [], []
    for i, p in enumerate(C):
        t = (C[min(i + 1, len(C) - 1)] - C[max(i - 1, 0)]).normalized(); q = Vector((-t.y, t.x)) * w / 2
        v += [(*(p + q), z), (*(p - q), z)]
        if i: b = 2 * i; f.append((b - 2, b - 1, b + 1, b))
    me = mesh(name, v, f); lay = me.uv_layers.new(name="UVMap")
    for L_ in me.loops: lay.data[L_.index].uv = (D[L_.vertex_index // 2] / D[-1], L_.vertex_index % 2)
    return add(name, me, m, "Path")
ribbon("Groove", .19, Z + .004, "Dark"); ribbon("PathLight", .062, Z + .008, "Path")
join("Screws", parts)
# ---------- anchors for the page ----------
for n, p in {"gpu": (gx, gy, 2.95), "cpu": tuple(CC), "fans": ((FANS[0][0] + FANS[1][0]) / 2, (FANS[0][1] + FANS[1][1]) / 2, 1.2), "ai": (sx + .3, sy + .6, 2.6), "restore": (wx, wy, 2.4), "entry": (-.86, -7.0, 2.33)}.items(): empty(f"anchor_{n}", p)

# ---------- contact shade, baked with Cycles ----------
S.render.engine = "CYCLES"; S.cycles.samples = 256; S.cycles.use_denoising = False
try:
    pr = bpy.context.preferences.addons["cycles"].preferences; pr.compute_device_type = "METAL"; pr.get_devices()
    for d in pr.devices: d.use = True
    S.cycles.device = "GPU"
except Exception as e: print("CPU baking", e)
S.world = bpy.data.worlds.new("W"); S.world.light_settings.distance = 2.2
bpy.ops.mesh.primitive_plane_add(size=64); table = bpy.context.object; table.name = "Table"; table.data.materials.append(mat("Table")); col("Case").objects.link(table); S.collection.objects.unlink(table)
hide = [bpy.data.objects[n] for n in ("LidShell", "LidGlass", "LidIcon")]
MOVES = ("Dial", "Bezel", "Optic", "Shutter", "Fin", "Card"); group = lambda o: next((m for m in MOVES if o.name.startswith(m) and o.name not in ("DialPins_", "ShutterRail")), "")
for o in bpy.data.objects:
    if o.type == "MESH" and (o in hide or group(o) in ("Shutter", "Fin", "Card") or o.data.materials[0].name == "Glass"): o.hide_render = True
glass = bpy.data.objects["Panes"]
def shade_image(o, name, size, span):
    me = o.data; uv = me.uv_layers.get("UVMap") or me.uv_layers.new(name="UVMap")
    for L_ in me.loops: p = me.vertices[L_.vertex_index].co; uv.data[L_.index].uv = (p.x / span + .5, p.y / span + .5)
    im = bpy.data.images.new(name, size, size, float_buffer=False); m = me.materials[0]; m.use_nodes = True; nt = m.node_tree
    t = nt.nodes.new("ShaderNodeTexImage"); t.image = im; nt.nodes.active = t
    bpy.ops.object.select_all(action="DESELECT"); o.select_set(True); bpy.context.view_layer.objects.active = o
    bpy.ops.object.bake(type="AO", margin=6, target="IMAGE_TEXTURES"); im.filepath_raw = os.path.join(OUT, name + ".png"); im.file_format = "PNG"; im.save(); nt.nodes.remove(t)
S.world.light_settings.distance = 6; table.location.z = -.001;  shade_image(table, "shade-table", 1024, 64)
S.world.light_settings.distance = 1.6; shade_image(bpy.data.objects["Plate"], "shade-plate", 1024, 13.6)
# Everything else: shade per vertex, by casting rays a little above the surface.
from mathutils.bvhtree import BVHTree
flat = {"Engrave", "Light", "Path", "Lamp", "Glass", "Table", "Plate", "Dark", "Halo"}
solid = [o for o in bpy.data.objects if o.type == "MESH" and o not in hide and o.data.materials and o.data.materials[0].name not in {"Glass", "Light", "Path", "Engrave", "Halo"}]
def tree_of(objs):
    vs, fs = [], []
    for o in objs:
        k = len(vs); mw = o.matrix_world; vs += [mw @ v.co for v in o.data.vertices]; fs += [[i + k for i in p.vertices] for p in o.data.polygons]
    return BVHTree.FromPolygons(vs, fs)
# A part is shaded by what never moves and by its own group, so opening the case shows no shadow that hangs in the air.
bpy.context.view_layer.update(); trees = {g: tree_of([o for o in solid if group(o) in ("", g)]) for g in ("",) + MOVES}; RAYS = []
for i in range(36):
    u, t = (i + .5) / 36, i * 2.399963; RAYS.append(Vector((math.sqrt(u) * cos(t), math.sqrt(u) * sin(t), math.sqrt(1 - u))))
for o in [o for o in bpy.data.objects if o.type == "MESH" and o.data.materials and o.data.materials[0].name not in flat]:
    me = o.data; layer = me.color_attributes.new("AO", "BYTE_COLOR", "POINT"); me.color_attributes.active_color = layer; mw = o.matrix_world; r3 = mw.to_3x3(); tree = trees[group(o)]
    free = o in hide or group(o) in ("Card", "Fin")
    for v in me.vertices:
        val = 1.0
        if not free:
            n = (r3 @ v.normal).normalized(); q = n.to_track_quat("Z", "X"); at0 = mw @ v.co + n * .035; hit = 0
            for d in RAYS:
                h = tree.ray_cast(at0, q @ d, 2.4)
                if h[0] is not None: hit += 1 - h[3] / 2.4 * .75
            val = max(.06, 1 - hit / len(RAYS))
        layer.data[v.index].color = (val, val, val, 1)
for o in bpy.data.objects: o.hide_render = False
# ---------- do the moving parts fit? ----------
def shifted(objs, fn):
    vs, fs = [], []
    for o in objs:
        k = len(vs); mw = fn(o); vs += [mw @ v.co for v in o.data.vertices]; fs += [[i + k for i in p.vertices] for p in o.data.polygons]
    return BVHTree.FromPolygons(vs, fs)
OB = bpy.data.objects; still = [o for o in solid if not group(o)]; low = [o for o in still if o.name not in ("Plate", "ShutterRail", "Screws")]; bad = []
wheel = [OB[n] for n in ("ShutterBack", "ShutterFront", "ShutterCan", "ShutterHub")]
glassy = [OB["Panes"], OB["PaneEdges"]]
def hits(moving, others): return [o.name for o in others if moving.overlap(tree_of([o]))]
for k in range(13):
    t = k / 12; turn = Matrix.Translation(CC) @ Matrix.Rotation(-t * ROLL.length / 1.33, 4, AX) @ Matrix.Translation(-CC)
    h = hits(shifted(wheel, lambda o: Matrix.Translation(ROLL * t) @ turn @ o.matrix_world), low + glassy + [o for o in solid if group(o) in ("Dial", "Bezel", "Fin")])
    if h: bad.append(f"shutter at {t:.2f}: {h}")
ducts = [OB["DuctFrame"]]; others = [o for o in low if not o.name.startswith(("Duct", "Groove"))] + [o for o in solid if group(o) in ("Dial", "Bezel", "Optic")]; around = tree_of(others)
if tree_of(ducts).overlap(around): bad.append(f"duct frame: {hits(tree_of(ducts), others)}")
for i in range(FINS):
    a_, b_ = OB[f"Fin{i}"], OB[f"anchor_fin{i}"]
    for k in range(7):
        t = k / 6; m_ = Matrix.LocRotScale(a_.location.lerp(b_.location, t), a_.rotation_euler.to_quaternion().slerp(b_.rotation_euler.to_quaternion(), t), None)
        if shifted([a_], lambda o: m_).overlap(around): bad.append(f"fin {i} at {t:.2f}"); break
for n in "AB":                                                                   # whole circle swept by the blades against everything that stands still
    c_ = OB[f"Rotor{n}"]; reach = max(math.hypot(v.co.x, v.co.y) for v in c_.data.vertices); top_ = max(v.co.z for v in c_.data.vertices) + c_.location.z
    if reach > 1.56 or top_ > 1.2: bad.append(f"rotor {n} {reach:.2f} {top_:.2f}")
    print("ROTOR", n, "reach", round(reach, 3), "of 1.58, top", round(top_, 3))
seat = tree_of([OB["CaseBody"]]); print("FIT", "every moving part is clear" if not bad else bad)
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(OUT, "instrument.blend"))
bpy.ops.export_scene.gltf(filepath=os.path.join(OUT, "raw.glb"), export_format="GLB", export_yup=False, export_apply=True, export_animations=False, export_vertex_color="ACTIVE", export_all_vertex_colors=False, export_materials="EXPORT", export_image_format="NONE")
big = sorted(((sum(len(p.vertices) - 2 for p in o.data.polygons), o.name) for o in bpy.data.objects if o.type == "MESH"), reverse=True)[:12]; print("BIGGEST", big)
print("TRIS", sum(len(p.vertices) - 2 for o in bpy.data.objects if o.type == "MESH" for p in o.data.polygons), "OBJECTS", len(bpy.data.objects), "PATH", round(D[-1], 2))
