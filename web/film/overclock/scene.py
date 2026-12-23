# The room of the films "Overclock" (Mac) and "Gaming profile" (Windows). A scene of its own; nothing comes from another film, game or product.
# blender --background --factory-startup --python-exit-code 1 --python scene.py -- --film mac --format 16x9 --tex DIR --out DIR [--frames 0-89,200] [--samples 64] [--scale 100] [--save x.blend]
# 1 unit = 1 cm. The panel stands at y = 0 and looks to -y; Z is up. Frame n is n/30 s. Every frame is worked out from its number alone, so any part can be rendered again.
import bpy, bmesh, math, os, sys, random
from math import pi, cos, sin, radians as rad
from mathutils import Vector, Matrix
import numpy as np
A = sys.argv[sys.argv.index("--")+1:]; opt = lambda k, d=None: A[A.index("--"+k)+1] if "--"+k in A else d
FILM, TALL, TEX, OUT = opt("film", "mac"), opt("format", "16x9") == "9x16", os.path.abspath(opt("tex")), os.path.abspath(opt("out")); MAC = FILM == "mac"; FPS = 30; os.makedirs(OUT, exist_ok=True)
bpy.ops.wm.read_factory_settings(use_empty=True); S = bpy.context.scene; S.render.fps = FPS; S.unit_settings.system = "METRIC"; S.unit_settings.scale_length = .01
bpy.context.preferences.edit.keyframe_new_interpolation_type = "LINEAR"
clamp = lambda x: max(0., min(1., x)); step = lambda a, b, t: (lambda x: x*x*(3-2*x))(clamp((t-a)/(b-a))); lerp = lambda a, b, k: a+(b-a)*k
lin = lambda h: tuple((v/12.92 if v <= .04045 else ((v+.055)/1.055)**2.4) for v in (int(h[i:i+2], 16)/255 for i in (1, 3, 5)))
RED, BLUE, VIOLET, AMBER = (1, .045, .018), lin("#3F86FF"), lin("#A95CF0"), lin("#F2A93B"); HOT = RED if MAC else AMBER

# ---------- moments of the film, in seconds
if MAC: CLICK, RUN, SPIN, CPU_ON, GPU_ON, HERO, END = 2.9, 3.35, (4.9, 7.3), 8.9, 10.9, 13.0, 21.6
else:   CLICK, RUN, SPIN, CPU_ON, GPU_ON, HERO, END = 2.9, 3.35, (99, 100), 5.3, 5.9, 8.6, 14.4

# ---------- materials
VAL = {}
def material(name, color=(0, 0, 0), rough=.5, metal=0., coat=0., spec=.5):
    m = bpy.data.materials.new(name)
    if not m.node_tree: m.use_nodes = True
    b = next(n for n in m.node_tree.nodes if n.type == "BSDF_PRINCIPLED"); b.inputs["Base Color"].default_value = (*color, 1); b.inputs["Roughness"].default_value = rough; b.inputs["Metallic"].default_value = metal
    b.inputs["Coat Weight"].default_value = coat; b.inputs["Coat Roughness"].default_value = .06; b.inputs["Specular IOR Level"].default_value = spec; return m, m.node_tree, b
def value(nt, name, v=0.):
    n = nt.nodes.new("ShaderNodeValue"); n.outputs[0].default_value = v; VAL.setdefault(name, []).append(n); return n.outputs[0]
def setv(name, v):
    for n in VAL.get(name, []): n.outputs[0].default_value = v
def maths(nt, op, a, b=None, c=None, clampit=False):
    n = nt.nodes.new("ShaderNodeMath"); n.operation = op; n.use_clamp = clampit
    for i, x in enumerate((a, b, c)):
        if x is None: continue
        if isinstance(x, (int, float)): n.inputs[i].default_value = x
        else: nt.links.new(x, n.inputs[i])
    return n.outputs[0]
def uv(nt, name="UVMap"):
    n = nt.nodes.new("ShaderNodeUVMap"); n.uv_map = name; s = nt.nodes.new("ShaderNodeSeparateXYZ"); nt.links.new(n.outputs[0], s.inputs[0]); return n.outputs[0], s.outputs[0], s.outputs[1]
def grain(nt, b, scale, rough, spread, bump=0., stretch=(1, 1, 1)):
    t = nt.nodes.new("ShaderNodeTexCoord"); m = nt.nodes.new("ShaderNodeMapping"); m.inputs["Scale"].default_value = stretch; n = nt.nodes.new("ShaderNodeTexNoise"); n.inputs["Scale"].default_value = scale; n.inputs["Detail"].default_value = 6
    r = nt.nodes.new("ShaderNodeMapRange"); r.inputs["From Min"].default_value, r.inputs["From Max"].default_value = .3, .7; r.inputs["To Min"].default_value, r.inputs["To Max"].default_value = rough-spread, rough+spread
    nt.links.new(t.outputs["Object"], m.inputs[0]); nt.links.new(m.outputs[0], n.inputs["Vector"]); nt.links.new(n.outputs["Fac"], r.inputs["Value"]); nt.links.new(r.outputs[0], b.inputs["Roughness"])
    if bump: u = nt.nodes.new("ShaderNodeBump"); u.inputs["Strength"].default_value = bump; u.inputs["Distance"].default_value = .02; nt.links.new(n.outputs["Fac"], u.inputs["Height"]); nt.links.new(u.outputs[0], b.inputs["Normal"])
def glow(name, color, val, k=1., base=(.01, .01, .01)):
    m, nt, b = material(name, base, .35); b.inputs["Emission Color"].default_value = (*color, 1); nt.links.new(maths(nt, "MULTIPLY", value(nt, val), k), b.inputs["Emission Strength"]); return m
M = {}
M["Floor"], nt, b = material("Floor", (.0075, .0085, .0095), .2, 0, .35); grain(nt, b, .35, .24, .13, .05)
M["Blade"], nt, b = material("Blade", (.50, .50, .52), .24, 1); grain(nt, b, 5, .24, .07, .0, (1, 1, .1))
M["Edge"] = material("Edge", (.90, .87, .82), .14, 1)[0]; M["Dark"], nt, b = material("Dark", (.020, .021, .024), .34, .85, .2); grain(nt, b, 2.4, .36, .08)
M["Steel"] = material("Steel", (.42, .42, .44), .26, 1)[0]; M["Copper"] = material("Copper", (.78, .36, .17), .28, 1)[0]; M["Gold"] = material("Gold", (.86, .58, .24), .25, 1)[0]
M["Substrate"], nt, b = material("Substrate", (.010, .016, .017), .4, 0, .5); grain(nt, b, 6, .4, .1)
M["Die"] = material("Die", (.012, .012, .016), .09, .3, 1)[0]; M["Knob"], nt, b = material("Knob", (.80, .80, .79), .28, 0, .6); b.inputs["Emission Color"].default_value = (1, .97, .94, 1); b.inputs["Emission Strength"].default_value = .11; M["Black"] = material("Black", (.002, .002, .002), .8)[0]
g, nt, b = material("Glass", (.93, .96, 1), .0); b.inputs["Transmission Weight"].default_value = 1; b.inputs["IOR"].default_value = 1.45; M["Glass"] = g
M["Ring"] = glow("Ring", HOT, "ring", 1.); M["Back"], nt, b = material("Back", (.004, .004, .004), .8)
_, u, v = uv(nt); r = maths(nt, "SUBTRACT", 1., u); nt.links.new(maths(nt, "MULTIPLY", maths(nt, "POWER", r, 1.6), value(nt, "back")), b.inputs["Emission Strength"]); b.inputs["Emission Color"].default_value = (*HOT, 1)

# ---------- shapes
def link(me, name, m, parent=None, bevel=0., seg=3, sharp=35):
    o = bpy.data.objects.new(name, me); S.collection.objects.link(o); me.materials.append(M[m] if isinstance(m, str) else m); me.polygons.foreach_set("use_smooth", [True]*len(me.polygons)); me.set_sharp_from_angle(angle=rad(sharp))
    if bevel: k = o.modifiers.new("edge", "BEVEL"); k.width, k.segments, k.limit_method, k.harden_normals = bevel, seg, "ANGLE", True
    o.parent = parent; return o
def mesh(name, V, F, m, **k): me = bpy.data.meshes.new(name); me.from_pydata(V, [], F); me.update(); return link(me, name, m, **k)
def box(name, x, y, z, m, **k): return mesh(name, [(a, b, c) for a in x for b in y for c in z], [(0, 1, 3, 2), (4, 6, 7, 5), (0, 4, 5, 1), (2, 3, 7, 6), (0, 2, 6, 4), (1, 5, 7, 3)], m, **k)
def outline(x0, x1, z0, z1, r, n=10): return [(cx+r*cos(a0+pi/2*i/n), cz+r*sin(a0+pi/2*i/n)) for cx, cz, a0 in ((x1-r, z1-r, 0), (x0+r, z1-r, pi/2), (x0+r, z0+r, pi), (x1-r, z0+r, 1.5*pi)) for i in range(n+1)]
def slab(name, x0, x1, z0, z1, r, y0, y1, m, **k):
    p = outline(x0, x1, z0, z1, r); n = len(p); return mesh(name, [(x, y0, z) for x, z in p]+[(x, y1, z) for x, z in p], [tuple(range(n)), tuple(range(2*n-1, n-1, -1))]+[(i, i+n, (i+1) % n+n, (i+1) % n) for i in range(n)], m, **k)
def turned(name, prof, m, seg=128, parent=None, uvs=False, **k):
    """Turns an outline of (radius, y) round the y axis."""
    n = len(prof); V = [(r*cos(2*pi*i/seg), y, r*sin(2*pi*i/seg)) for i in range(seg) for r, y in prof]; F = [(i*n+j, i*n+j+1, ((i+1) % seg)*n+j+1, ((i+1) % seg)*n+j) for i in range(seg) for j in range(n-1)]
    o = mesh(name, V, F, m, parent=parent, **k)
    if uvs:
        L = o.data.uv_layers.new(name="UVMap"); R = max(p[0] for p in prof)
        for l in o.data.loops: c = o.data.vertices[l.vertex_index].co; L.data[l.index].uv = (math.hypot(c.x, c.z)/R, 0)
    return o
def quad(name, x0, x1, z0, z1, y, m, r=.0):
    p = outline(x0, x1, z0, z1, r or .001, 8); o = mesh(name, [(x, y, z) for x, z in p], [tuple(range(len(p)-1, -1, -1))], m); L = o.data.uv_layers.new(name="UVMap")
    for l in o.data.loops: c = o.data.vertices[l.vertex_index].co; L.data[l.index].uv = ((c.x-x0)/(x1-x0), (c.z-z0)/(z1-z0))
    return o

# ---------- floor and what runs on it
box("Floor", (-200, 200), (-200, 200), (-1, 0), "Floor")
def ribbons(name, paths, width, front, color, hue2=None):
    """Copper lines in the floor. The light has reached as far as the value `front` says; a bright head, a calm tail, slow pulses."""
    V, F, U = [], [], []
    for path, shift in paths:
        P = [Vector((*p, 0)) for p in path]; d = shift; b = len(V)
        for i, p in enumerate(P):
            t1 = (P[i]-P[i-1]).normalized() if i else (P[1]-P[0]).normalized(); t2 = (P[i+1]-P[i]).normalized() if i < len(P)-1 else t1; t = (t1+t2).normalized(); w = width/2/max(.3, t.dot(t1)); q = Vector((-t.y, t.x, 0))*w
            d += (P[i]-P[i-1]).length if i else 0; V += [tuple(p+q+Vector((0, 0, .012))), tuple(p-q+Vector((0, 0, .012)))]; U += [(d, 0), (d, 1)]
        F += [(b+2*i, b+2*i+1, b+2*i+3, b+2*i+2) for i in range(len(P)-1)]
    m, nt, bs = material(name, (.62, .30, .15), .3, 1); _, u, v = uv(nt); fr = value(nt, front); d = maths(nt, "SUBTRACT", fr, u); on = maths(nt, "MULTIPLY", d, 4., clampit=True)
    head = maths(nt, "MULTIPLY", maths(nt, "EXPONENT", maths(nt, "MULTIPLY", d, -.9)), 11.); wave = maths(nt, "POWER", maths(nt, "MULTIPLY_ADD", maths(nt, "SINE", maths(nt, "MULTIPLY", maths(nt, "SUBTRACT", maths(nt, "MULTIPLY", value(nt, "pulse"), 1.), u), .55)), .5, .5), 10.)
    e = maths(nt, "MULTIPLY", on, maths(nt, "ADD", head, maths(nt, "ADD", .55, maths(nt, "MULTIPLY", wave, 3.)))); nt.links.new(maths(nt, "MULTIPLY", e, value(nt, "traces", 1.)), bs.inputs["Emission Strength"]); bs.inputs["Emission Color"].default_value = (*color, 1)
    o = mesh(name, V, F, m, sharp=180); L = o.data.uv_layers.new(name="UVMap")
    for l in o.data.loops: L.data[l.index].uv = U[l.vertex_index]
    return o
CH = Vector((0, -10.2, 0))                                                    # middle of the chip
centre = [([(x*.23, -.75), (x*.23, -5.2-.10*abs(x)), (x*.33, -5.5-.10*abs(x)), (x*.33, CH.y+3.1)], 0) for x in range(-7, 8)]; ribbons("ToChip", centre, .075, "front", HOT)
outside = []
for s in (-1, 1):
    for i in range(9): x0 = s*(2.05+.19*i); y = -(3.6-.19*i); x1 = s*(10.9-.19*i); outside.append(([(x0, -.75), (x0, y+.5), (x0+s*.5, y), (x1-s*.5, y), (x1, y+.5), (x1, .4)], 0))
ribbons("ToSides", outside, .07, "front", HOT)
rnd = random.Random(4); far = []                                              # quiet lines further out, so that the floor is a machine and not a table
for s in (-1, 1):
    for i in range(16):
        y = -5.0-.42*i; x0 = s*(3.7 if y < -7.2 and y > -13.4 else 4.6); L_ = rnd.uniform(5, 24); k = rnd.uniform(.6, 2.2); far.append(([(x0, y), (x0+s*L_, y), (x0+s*(L_+k), y-k), (x0+s*(L_+k+rnd.uniform(3, 16)), y-k)], 11+rnd.uniform(0, 3)))
ribbons("Far", far, .06, "front", HOT)
for i in range(46):                                                           # small parts beside the lines
    s = rnd.choice((-1, 1)); x, y = s*rnd.uniform(5.2, 24), rnd.uniform(-15, -4.6); w, d, h = rnd.choice(((.5, .28, .22), (.9, .5, .3), (.35, .35, .5), (1.5, 1.5, .28)))
    if MAC and abs(x) < 17 and y > -5.2: continue
    box("Part", (x-w/2, x+w/2), (y-d/2, y+d/2), (0, h), "Dark", bevel=.03)
    for q in (-1, 1): box("Foot", (x+q*w/2-.05, x+q*w/2+.05), (y-d/2+.02, y+d/2-.02), (0, h*.8), "Steel")

# ---------- the chip: a drawn one. Its cells stand for cores, their places are free
box("Sub", (-3.05, 3.05), (CH.y-3.05, CH.y+3.05), (0, .3), "Substrate", bevel=.05); box("Frame", (-2.62, 2.62), (CH.y-2.62, CH.y+2.62), (.3, .42), "Steel", bevel=.04); box("Die", (-2.35, 2.35), (CH.y-2.35, CH.y+2.35), (.3, .5), "Die", bevel=.03)
for i in range(22):
    for q in (-1, 1): t = -2.75+5.5*i/21; box("Pad", (t-.055, t+.055), (CH.y+q*2.84-.09, CH.y+q*2.84+.09), (.3, .315), "Gold"); box("Pad", (q*2.84-.09, q*2.84+.09), (CH.y+t-.055, CH.y+t+.055), (.3, .315), "Gold")
cells = []                                                                     # x, y, width, depth, delay, kind
if MAC:
    for i in range(12): cells.append((-1.86+.62*(i % 6)+.31-.0, 1.72-.66*(i//6), .52, .56, .10*(i % 6)+.12*(i//6), 0))
    for i in range(4): cells.append((-1.55+.62*i*1.0+.0+.0, .52, .52, .34, .5+.06*i, 0))
    for i in range(40): cells.append((-1.93+.429*(i % 10), -.12-.52*(i//10), .345, .42, .035*(i % 10)+.10*(i//10), 1))
else:
    for i in range(24): cells.append((-1.75+.70*(i % 6), 1.62-1.08*(i//6), .58, .92, .06*(abs(i % 6-2.5))+.10*(i//6), 0))
V, F, U = [], [], []
for x, y, w, d, late, kind in cells:
    b = len(V); V += [(x+a*w/2, CH.y+y+c*d/2, .512) for a, c in ((-1, -1), (1, -1), (1, 1), (-1, 1))]; F.append((b, b+1, b+2, b+3)); U.append(((0, 0), (1, 0), (1, 1), (0, 1)))
m, nt, b = material("Cells", (.02, .02, .025), .16, .2, 1); att = nt.nodes.new("ShaderNodeAttribute"); att.attribute_name = "late"; kd = nt.nodes.new("ShaderNodeAttribute"); kd.attribute_name = "kind"; _, u, v = uv(nt)
grid = nt.nodes.new("ShaderNodeTexBrick"); grid.inputs["Scale"].default_value = 9; grid.inputs["Mortar Size"].default_value = .06; grid.inputs["Color1"].default_value = (1, 1, 1, 1); grid.inputs["Color2"].default_value = (.35, .35, .35, 1); grid.inputs["Mortar"].default_value = (.04, .04, .04, 1); nt.links.new(uv(nt)[0], grid.inputs["Vector"])
edge = maths(nt, "MULTIPLY", maths(nt, "MULTIPLY", maths(nt, "MULTIPLY", u, maths(nt, "SUBTRACT", 1., u)), 4.), maths(nt, "MULTIPLY", maths(nt, "MULTIPLY", v, maths(nt, "SUBTRACT", 1., v)), 4.)); rim = maths(nt, "ADD", .35, maths(nt, "MULTIPLY", maths(nt, "SUBTRACT", 1., maths(nt, "POWER", edge, .35)), 1.6))
def lit(name): d = maths(nt, "SUBTRACT", value(nt, name), att.outputs["Fac"]); return maths(nt, "ADD", maths(nt, "MULTIPLY", d, 5., clampit=True), maths(nt, "MULTIPLY", maths(nt, "MULTIPLY", d, 9., clampit=True), maths(nt, "MULTIPLY", maths(nt, "EXPONENT", maths(nt, "MULTIPLY", d, -4.)), 1.6)))
on = maths(nt, "ADD", maths(nt, "MULTIPLY", lit("cpu"), maths(nt, "SUBTRACT", 1., kd.outputs["Fac"])), maths(nt, "MULTIPLY", lit("gpu"), kd.outputs["Fac"]))
bw = nt.nodes.new("ShaderNodeRGBToBW"); nt.links.new(grid.outputs["Color"], bw.inputs[0]); nt.links.new(maths(nt, "MULTIPLY", maths(nt, "MULTIPLY", on, maths(nt, "ADD", rim, maths(nt, "MULTIPLY", bw.outputs[0], .55))), value(nt, "cells", 1.25)), b.inputs["Emission Strength"])
mx = nt.nodes.new("ShaderNodeMix"); mx.data_type = "RGBA"; nt.links.new(kd.outputs["Fac"], mx.inputs[0]); mx.inputs[6].default_value = (*(BLUE if MAC else AMBER), 1); mx.inputs[7].default_value = (*VIOLET, 1); nt.links.new(mx.outputs[2], b.inputs["Emission Color"])
o = mesh("Cells", V, F, m); L = o.data.uv_layers.new(name="UVMap")
for p, c in zip(o.data.polygons, U):
    for l, w in zip(p.loop_indices, c): L.data[l].uv = w
for nm, k in (("late", 4), ("kind", 5)): o.data.attributes.new(nm, "FLOAT", "FACE").data.foreach_set("value", [float(c[k]) for c in cells])

# ---------- a breath of light far behind, so that the dark has depth
m, nt, b = material("Far wall", (0, 0, 0), 1); _, u, v = uv(nt); q = maths(nt, "POWER", maths(nt, "SUBTRACT", 1., u, clampit=True), 2.2); nt.links.new(maths(nt, "MULTIPLY", q, value(nt, "wall")), b.inputs["Emission Strength"]); mx = nt.nodes.new("ShaderNodeMix"); mx.data_type = "RGBA"; nt.links.new(value(nt, "wallred"), mx.inputs[0]); mx.inputs[6].default_value = (.25, .42, .75, 1); mx.inputs[7].default_value = (*HOT, 1); nt.links.new(mx.outputs[2], b.inputs["Emission Color"]); o = turned("Wall", [(.01, 0), (15, 0), (30, 0), (45, 0), (60, 0)], m, uvs=True); o.location = (0, 34, 8)

# ---------- the panel: the real picture inside a sheet of glass
def picture(name, files, val):
    """A picture that gives its own light; `files` = (picture, light before the click or None)."""
    m, nt, b = material(name, (.003, .003, .003), .5); t = nt.nodes.new("ShaderNodeTexImage"); t.image = bpy.data.images.load(files[0]); t.interpolation = "Cubic"; nt.links.new(uv(nt)[0], t.inputs[0]); nt.links.new(t.outputs[0], b.inputs["Emission Color"]); e = value(nt, val)
    if files[1]:
        q = nt.nodes.new("ShaderNodeTexImage"); q.image = bpy.data.images.load(files[1]); q.image.colorspace_settings.name = "Non-Color"; nt.links.new(uv(nt)[0], q.inputs[0]); e = maths(nt, "MAXIMUM", e, maths(nt, "MULTIPLY", q.outputs[0], value(nt, val+"-before")))
    fall = nt.nodes.new("ShaderNodeMapRange"); fall.interpolation_type = "SMOOTHSTEP"; fall.inputs["From Min"].default_value, fall.inputs["From Max"].default_value = (.50, .66) if MAC else (2, 3); fall.inputs["To Min"].default_value, fall.inputs["To Max"].default_value = 1, .07      # the light stands on the switch, not on the sliders above it
    nt.links.new(uv(nt)[2], fall.inputs["Value"]); light = maths(nt, "MULTIPLY", e, fall.outputs[0])
    if not MAC and val == "panel":                                             # the words under the tiles describe the profile that was chosen before; their light goes out before the click
        r = nt.nodes.new("ShaderNodeMapRange"); r.inputs["From Min"].default_value, r.inputs["From Max"].default_value = .690, .706; nt.links.new(uv(nt)[2], r.inputs["Value"]); light = maths(nt, "MULTIPLY", light, maths(nt, "MAXIMUM", r.outputs[0], value(nt, "under")))
    nt.links.new(light, b.inputs["Emission Strength"]); return m
Z0 = 1.0
if MAC:
    PW, PH = 7.17, 17.45; place = lambda px, py: (px/100-PW/2, Z0+(1745-py)/100); pic = picture("Panel", (TEX+"/panel.png", TEX+"/panel-title.png"), "panel"); SW, SH, SR = .84, .50, .25; SX, SZ = place(632, 902)
else:
    k = 1.32; PW, PH = 9.90*k, 6.93*k; place = lambda px, py: ((px-3)*k/100-PW/2, Z0+(696-py)*k/100); pic = picture("Panel", (TEX+"/performance.png", None), "panel"); SX, SZ = place(467, 149)
quad("Picture", -PW/2, PW/2, Z0, Z0+PH, .07, pic, .16); slab("Sheet", -PW/2-.34, PW/2+.34, Z0-.62, Z0+PH+.34, .42, 0, .42, "Glass", bevel=.07, seg=4); slab("TrackEdge", SX-SW/2-.018, SX+SW/2+.018, SZ-SH/2-.018, SZ+SH/2+.018, SR+.018, -.035, .02, "Steel") if MAC else None; quad("Behind", -PW/2-.02, PW/2+.02, Z0-.02, Z0+PH+.02, .10, "Black", .16)
box("Socket", (-PW/2-1.1, PW/2+1.1), (-.62, 1.05), (0, .52), "Dark", bevel=.08); quad("Seam", -PW/2-.5, PW/2+.5, .20, .27, -.625, glow("Seam", HOT, "seam", 1.))
if MAC:
    slab("Track", SX-SW/2, SX+SW/2, SZ-SH/2, SZ+SH/2, SR, -.05, .02, glow("Track", RED, "switch", 1., (.10, .10, .105)), bevel=.018)
    KNOB = turned("Knob", [(0, -.17), (.17, -.17), (.192, -.155), (.20, -.13), (.20, -.05), (0, -.05)], "Knob", 72)
else:
    def frame_(name, x0, x1, z0, z1, r, w, y0, y1, m):
        """A thin frame round a rectangle."""
        f, g = outline(x0, x1, z0, z1, r), outline(x0-w, x1+w, z0-w, z1+w, r+w); n = len(f); V = [(x, y, z) for y in (y0, y1) for q in (f, g) for x, z in q]
        return mesh(name, V, [q for i in range(n) for j in ((i+1) % n,) for q in ((i, j, n+j, n+i), (n+i, n+j, 3*n+j, 3*n+i), (2*n+i, 3*n+i, 3*n+j, 2*n+j), (2*n+i, 2*n+j, j, i))], m)
    frame_("Key", place(399, 0)[0], place(535, 0)[0], place(0, 202)[1], place(0, 96)[1], .09, .035, -.06, .02, glow("Key", AMBER, "switch", 1., (.05, .05, .05)))
    TW, TH = 9.4, 9.4*107/137; quad("Picture2", -TW/2, TW/2, Z0+.4, Z0+.4+TH, .07, picture("Tile", (TEX+"/gaming.png", None), "tile"), .42); slab("Sheet2", -TW/2-.4, TW/2+.4, Z0-.62, Z0+TH+.8, .6, 0, .42, "Glass", bevel=.07, seg=4); quad("Behind2", -TW/2-.02, TW/2+.02, Z0+.38, Z0+.42+TH, .10, "Black", .42)
    frame_("Key2", -TW/2, TW/2, Z0+.4, Z0+.4+TH, .42, .09, -.10, .02, glow("Key2", AMBER, "switch", 1.6, (.05, .05, .05)))
    GATES = [-4.2-4.6*i for i in range(6)]
    for i, y in enumerate(GATES): frame_("Gate", -9.6, 9.6, .02, 12.4, 1.6, .13, y-.12, y+.12, glow("Gate%d" % i, AMBER, "gate%d" % i, 1., (.09, .09, .10)))
    KNOB = None

# ---------- the rotors
ROT = []; HUBS = []; FANS = [(-9.9, 1.8, 7.3, 13), (9.9, 1.8, 7.3, -13)]
def rotor(x, y, z, turn, hand):
    e = bpy.data.objects.new("Fan", None); S.collection.objects.link(e); e.location = (x, y, z); e.rotation_euler = (0, 0, rad(turn)); w = bpy.data.objects.new("Wheel", None); S.collection.objects.link(w); w.parent = e; ROT.append((w, hand)); hub = bpy.data.objects.new("HubTurn", None); S.collection.objects.link(hub); hub.parent = e; HUBS.append((hub, hand)); N = 17
    V, F, V2, F2 = [], [], [], []; nr, nc = 18, 8
    for a in range(N):
        for side in (0, 1):
            for i in range(nr+1):
                q = i/nr; r = 1.25+3.72*q; a0 = 2*pi*a/N+hand*.62*q**1.5; pitch = rad(lerp(58, 27, q**.8)); c = lerp(1.05, 1.95, q)*(1-.10*max(0, q-.85)/.15)
                for j in range(nc+1):
                    s = j/nc-.5; th = .055*(1-(2*s)**4)*(1.2-.6*q)*(1 if side else -1); camber = .20*c*(1-4*s*s)*.5; tn = s*c*cos(pitch)-(camber+th)*sin(pitch); ax = s*c*sin(pitch)+(camber+th)*cos(pitch); g = a0+hand*tn/r; V.append((r*cos(g), ax, r*sin(g)))
            b = len(V)-(nr+1)*(nc+1)
            for i in range(nr):
                for j in range(nc): p = b+i*(nc+1)+j; f = (p, p+1, p+nc+2, p+nc+1); F.append(f if (side == 1) == (hand == 1) else f[::-1])
    mesh("Blades", V, F, "Blade", parent=w, sharp=80)
    turned("Hub", [(0, -1.15), (.25, -1.13), (.62, -.98), (.98, -.66), (1.2, -.22), (1.27, .3), (1.27, 1.0), (0, 1.0)], "Dark", parent=hub); sp = []                       # a spiral on the hub shows that it turns
    for i in range(61): q = i/60; r = .10+.98*q; yy = -1.165+.02+(1.15-.66)*(max(0, r-.25)/.73)**1.9 if r < .98 else -.66+(r-.98)*2; g = hand*q*2*pi*1.05; wd = .02+.05*q; sp += [((r-wd)*cos(g), yy-.022, (r-wd)*sin(g)), ((r+wd)*cos(g), yy+.0, (r+wd)*sin(g))]
    mesh("Spiral", sp, [(2*i, 2*i+1, 2*i+3, 2*i+2) for i in range(60)], "Copper", parent=hub, sharp=180)
    turned("Shroud", [(5.12, 1.6), (5.12, -.5), (5.2, -.95), (5.45, -1.3), (5.85, -1.35), (6.15, -1.1), (6.2, -.6), (6.2, 1.6), (5.12, 1.6)], "Dark", parent=e, seg=160); turned("Lip", [(5.36, -1.262), (5.42, -1.33), (5.52, -1.366), (5.6, -1.372)], "Edge", parent=e, seg=160)
    turned("LightRing", [(5.10, .55), (5.10, .75)], "Ring", parent=e, seg=160); turned("BackLight", [(.1, 2.5), (5.1, 2.5)], "Back", parent=e, uvs=True, seg=96)
    for i in range(5): g = 2*pi*i/5+.3; o = box("Strut", (1, 5.2), (1.35, 1.6), (-.13, .13), "Dark", parent=e, bevel=.03); o.rotation_euler = (0, g, 0)
    for i in range(24): g = 2*pi*i/24; o = turned("Screw", [(0, -.03), (.07, -.03), (.085, 0), (.085, .05)], "Steel", 20, parent=e); o.location = (5.9*cos(g), -1.35, 5.9*sin(g))
    o = box("Foot", (-2.2, 2.2), (-.9, 1.5), (-z, -5.4), "Dark", parent=e, bevel=.1); return w
if MAC:
    for (x, y, z, a), h in zip(FANS, (1, -1)): rotor(x, y, z, a, h)

# ---------- dust in the air
DN = 1500 if MAC else 900; rs = np.random.RandomState(9); d0 = rs.rand(DN, 6); DUST = bpy.data.meshes.new("Dust"); DUST.from_pydata([(0, 0, 0)]*(DN*4), [], [(4*i, 4*i+1, 4*i+2, 4*i+3) for i in range(DN)]); m = glow("Dust", (1, .80, .70), "dust", 1.); link(DUST, "Dust", m); bpy.data.objects["Dust"].visible_shadow = False
def spun(t):
    """Fan: speed 0..1 and how many turns until now. The speed on screen is an illustration."""
    a, b = SPIN; f = lambda x: clamp((x-a)/(b-a))**2*(3-2*clamp((x-a)/(b-a))); T = np.linspace(0, max(t, .01), 240); return f(t), float(np.trapezoid([f(x) for x in T], T))
def dust(t, cam):
    v, turns = spun(t); go = turns*15 if MAC else max(0, t-RUN)*1.0+max(0, t-CPU_ON)*9; n = DN*2//3; P = np.zeros((DN, 3)); D = np.zeros((DN, 3)); size = .010+.022*d0[:, 3]**3
    P[:, 0] = (d0[:, 0]-.5)*44+np.sin(t*.25+d0[:, 4]*6)*.6; P[:, 1] = -24+34*d0[:, 1]; P[:, 2] = (d0[:, 2]*17+t*.16*(d0[:, 5]-.3)) % 17; D[:, 2] = 1e-3
    if MAC and v > .001:                                                       # what comes out of the fans: towards the viewer, turning and opening
        s = np.where(np.arange(n) % 2 == 0, -1, 1); y = (d0[:n, 1]*30+go*(.7+.6*d0[:n, 4])) % 30; r = (1.4+3.5*np.sqrt(d0[:n, 0]))*(1+y*.022); a = d0[:n, 2]*2*pi+s*(-1)*(y*.10); turn = np.radians(np.where(s < 0, FANS[0][3], FANS[1][3])); w = np.minimum(1, v*3)
        lx, lz = r*np.cos(a), r*np.sin(a); X = np.where(s < 0, FANS[0][0], FANS[1][0])+lx*np.cos(turn)+y*np.sin(turn); Y = FANS[0][1]-1.2-y*np.cos(turn)+lx*np.sin(turn); Zz = FANS[0][2]+lz
        P[:n] = P[:n]*(1-w)+np.stack([X, Y, Zz], 1)*w; k = 15*v*(.7+.6*d0[:n, 4])/FPS*1.7; D[:n] = np.stack([np.sin(turn), -np.cos(turn), 0*turn], 1)*k[:, None]
    if not MAC and t > CPU_ON: y = (d0[:n, 1]*34+go*(.6+.8*d0[:n, 4])) % 34; P[:n, 1] = 8-y; D[:n, 1] = -min(1, (t-CPU_ON)*.7)*9*(.6+.8*d0[:n, 4])/FPS*.55
    P[:, 2] = np.maximum(P[:, 2], .05); near = np.linalg.norm(P-np.array(cam), axis=1); size = size*np.clip((near-1.4)/3, 0, 1); view = P-np.array(cam); q = np.cross(D, view); q /= np.linalg.norm(q, axis=1)[:, None]+1e-9; u = np.cross(q, view); u /= np.linalg.norm(u, axis=1)[:, None]+1e-9
    L = D*.5; short = np.linalg.norm(L, axis=1) < size; L = np.where(short[:, None], u*size[:, None], L); V = np.stack([P-L, P-q*size[:, None], P+L, P+q*size[:, None]], 1); DUST.vertices.foreach_set("co", V.reshape(-1).astype(np.float32)); DUST.update()

# ---------- lights
LAMP = {}
def lamp(name, at, look, w, h, power, color=(1, 1, 1), ball=False):
    d = bpy.data.lights.new(name, "POINT" if ball else "AREA"); d.energy, d.color = power, color
    if ball: d.shadow_soft_size = w
    else: d.shape, d.size, d.size_y = "RECTANGLE", w, h
    o = bpy.data.objects.new(name, d); S.collection.objects.link(o); o.location = at; o.rotation_euler = (Vector(look)-Vector(at)).to_track_quat("-Z", "Y").to_euler(); o.visible_camera = o.visible_transmission = False; LAMP[name] = (d, power); return o
COOL, WARM = (.72, .84, 1), (1, .78, .58)
lamp("Over", (0, 14, 26), (0, 0, 6), 34, 3, 9000, COOL); lamp("EdgeL", (-24, 5, 12), (-6, 0, 7), 2, 16, 5200, COOL); lamp("EdgeR", (24, 5, 12), (6, 0, 7), 2, 16, 5200, COOL); lamp("Front", (-9, -30, 20), (0, -4, 4), 12, 5, 2600, WARM); lamp("ChipEdge", (4.5, -4.2, 3.4), CH, 5, .6, 90, COOL)
lamp("Click", (SX, -1.0, SZ), (SX*.4, -9, 1), .35, 0, 900, HOT, True); lamp("Glow", (0, -3.2, 5.5), (0, -12, 0), 1.6, 0, 1300, HOT, True)
if MAC:
    for i, (x, y, z, a) in enumerate(FANS): lamp("Hot%d" % i, (x*1.02, 4.0, z), (x*.8, -10, z-2), 8, 8, 1000, RED); lamp("Face%d" % i, (x*.35, -9, z+7), (x, 1, z), 1.2, 7, 2600, COOL)
def only(names, objs):
    """These lamps reach only these things: no lamp shows as a white patch on the glass or the floor."""
    c = bpy.data.collections.new("Only"); [c.objects.link(o) for o in objs if o.name not in c.objects]
    for n in names:
        if n in LAMP: bpy.data.objects[n].light_linking.receiver_collection = c
solid = [o for o in S.collection.objects if o.type == "MESH"]; base = lambda o: o.name.split(".")[0]; wheels = [o for o in solid if base(o) in ("Blades", "Hub", "Spiral", "Shroud", "Lip", "Strut", "Screw", "Foot")]
only(["Face0", "Face1", "Hot0", "Hot1"], wheels); only(["Over"], [o for o in solid if base(o) not in ("Die", "Cells", "Frame", "ToChip", "ToSides", "Far")]); only(["Glow", "Click"], [o for o in solid if base(o) not in ("Sheet", "Picture", "Sheet2", "Picture2", "Gate", "Cells", "Die", "Track", "Key")]); only(["Front"], [o for o in solid if base(o) not in ("Sheet", "Picture", "Sheet2", "Picture2", "Gate", "Behind", "Die", "Floor", "Cells")]); only(["EdgeL", "EdgeR"], [o for o in solid if base(o) not in ("Floor", "Part", "Frame", "ToChip", "ToSides", "Far", "Die", "Cells")]); only(["ChipEdge"], [o for o in solid if base(o) in ("Sub", "Frame", "Pad")])
for n in ("Click", "Glow"): bpy.data.objects[n].visible_glossy = False
lamp("Finger", (SX-1.4, -3.4, SZ+3.2), (SX, 0, SZ), .9, .9, 420, COOL); only(["Finger"], [o for o in solid if base(o) in ("Track", "TrackEdge", "Knob", "Key")]) if MAC else bpy.data.objects.remove(bpy.data.objects["Finger"])
S.world = bpy.data.worlds.new("W")
if not S.world.node_tree: S.world.use_nodes = True
next(n for n in S.world.node_tree.nodes if n.type == "BACKGROUND").inputs[0].default_value = (.0016, .0018, .0024, 1)

# ---------- camera: (time, place, looks at, lens, blur of the lens, sharp at)
def path(keys, t):
    """Smooth way through the keys (Hermite). A key holds time and numbers."""
    if t <= keys[0][0]: return keys[0][1]
    if t >= keys[-1][0]: return keys[-1][1]
    i = next(i for i in range(len(keys)-1) if keys[i][0] <= t < keys[i+1][0]); h = keys[i+1][0]-keys[i][0]; x = (t-keys[i][0])/h; p0, p1 = keys[i][1], keys[i+1][1]
    tan = lambda j: [0.]*len(p0) if j in (0, len(keys)-1) and not keys[j][2:] else [(b-a)/(keys[min(j+1, len(keys)-1)][0]-keys[max(j-1, 0)][0]) for a, b in zip(keys[max(j-1, 0)][1], keys[min(j+1, len(keys)-1)][1])]
    a, b = tan(i), tan(i+1); return [(2*x**3-3*x**2+1)*p+(x**3-2*x*x+x)*h*u+(-2*x**3+3*x*x)*q+(x**3-x*x)*h*w for p, q, u, w in zip(p0, p1, a, b)]
F1 = FANS[1]; far_ = 1
if MAC and not TALL: SHOTS = [
    (0, 4.0, [(0, (-15, -31, 2.2, 1, 0, 8.4, 30, .25, 1)), (1.1, (-10.5, -25, 3.4, .8, 0, 8.6, 31, .25, 1), 1), (2.35, (-.2, -8.4, 8.6, .35, 0, 9.15, 36, .16, 1)), (2.9, (.1, -8.0, 8.7, .45, 0, 9.12, 36, .16, 1), 1), (4.0, (.5, -7.3, 8.9, .6, 0, 9.05, 36, .16, 1), 1)]),
    (4.0, 5.5, [(4.0, (1.2, -5.0, 6.8, 2.6, -1.5, 1.2, 24, .3, 1)), (4.7, (3.6, -9.4, 2.0, 6.4, -2.0, 1.4, 24, .3, 1), 1), (5.5, (7.2, -13.2, 1.5, 10.6, 0, 5.0, 24, .3, 1), 1)]),
    (5.5, 8.6, [(5.5, (8.6, -14.6, 3.2, 14.4, 1, 6.6, 26, .3, 1), 1), (8.6, (12.6, -11.6, 6.8, 14.6, 1, 7.2, 25, .3, 1), 1)]),
    (8.6, 13.0, [(8.6, (-5.8, -18.4, 4.9, -.2, -10.2, 1.55, 35, .10, 1), 1), (10.7, (-1.8, -19.2, 5.3, .2, -10.0, 1.55, 35, .10, 1), 1), (13.0, (3.4, -18.6, 4.8, .6, -10.2, 1.55, 35, .10, 1), 1)]),
    (13.0, 99, [(13.0, (0, -22, 3.0, 0, 0, 8.6, 25, .4, 1), 1), (15.2, (0, -27.5, 3.4, 0, 0, 8.7, 28, .4, 1), 1), (21.6, (0, -30.5, 3.8, 0, 0, 8.8, 30, .4, 1))])]
elif MAC: SHOTS = [
    (0, 4.0, [(0, (-9, -36, 2.2, 0, 0, 9.4, 30, .25, 1)), (1.1, (-6, -29, 4, .2, 0, 9.4, 31, .25, 1), 1), (2.35, (.0, -13.4, 8.9, .0, 0, 9.0, 36, .16, 1)), (2.9, (.2, -12.9, 9.0, .1, 0, 9.0, 36, .16, 1), 1), (4.0, (.5, -12.0, 9.2, .3, 0, 9.0, 36, .16, 1), 1)]),
    (4.0, 5.5, [(4.0, (1.2, -6.4, 8.8, 2.6, -1.5, 2.2, 24, .3, 1)), (4.7, (4.6, -11.4, 2.6, 6.6, -2.0, 2.6, 24, .3, 1), 1), (5.5, (8.2, -15.6, 1.7, 9.8, 0, 6.6, 24, .3, 1), 1)]),
    (5.5, 8.6, [(5.5, (5.4, -17.0, 3.6, 9.9, 1, 9.6, 27, .3, 1), 1), (8.6, (8.2, -14.4, 6.8, 9.9, 1, 9.9, 26, .3, 1), 1)]),
    (8.6, 13.0, [(8.6, (-4.0, -20.4, 7.0, .1, -10.2, 1.2, 34, .10, 1), 1), (10.7, (-1.4, -20.8, 7.4, 0, -10.2, 1.2, 34, .10, 1), 1), (13.0, (2.4, -20.4, 6.8, -.1, -10.2, 1.2, 34, .10, 1), 1)]),
    (13.0, 99, [(13.0, (0, -23, 3.4, 0, 0, 8.4, 25, .4, 1), 1), (15.2, (0, -29.5, 4.6, 0, 0, 8.8, 27, .4, 1), 1), (21.6, (0, -32.5, 5.0, 0, 0, 9.0, 28, .4, 1))])]
elif not TALL: SHOTS = [
    (0, 3.9, [(0, (-15, -33, 2.4, -1, 0, 6.2, 27, .25, 1)), (1.1, (-9.5, -25, 3.6, -.8, 0, 6.6, 29, .25, 1), 1), (2.35, (-1.3, -5.6, 7.8, -.40, 0, 8.22, 36, .16, 1)), (2.9, (-1.1, -5.2, 7.9, -.42, 0, 8.22, 36, .16, 1), 1), (3.9, (-.7, -4.7, 8.05, -.42, 0, 8.22, 36, .16, 1), 1)]),
    (3.9, 5.2, [(3.9, (-3.4, -7.4, 4.6, -.6, -1.6, .6, 24, .3, 1)), (4.5, (-3.0, -12.4, 2.0, .2, -4.4, .8, 24, .3, 1), 1), (5.2, (-3.6, -16.0, 2.2, .3, -8.6, 1.0, 25, .2, 1), 1)]),
    (5.2, 8.6, [(5.2, (-5.8, -18.4, 4.4, -.2, -10.2, 1.7, 33, .10, 1), 1), (7.0, (-1.4, -19.2, 5.1, .1, -10.0, 1.6, 34, .10, 1), 1), (8.6, (3.2, -18.4, 4.6, .4, -10.2, 1.6, 35, .10, 1), 1)]),
    (8.6, 99, [(8.6, (0, -22, 2.6, 0, 0, 5.6, 24, .4, 1), 1), (10.4, (0, -30, 4.0, 0, 0, 6.6, 26, .4, 1), 1), (14.4, (0, -34, 4.6, 0, 0, 6.8, 28, .4, 1))])]
else: SHOTS = [
    (0, 3.9, [(0, (-8, -40, 2.6, -.4, 0, 7.6, 28, .25, 1)), (1.1, (-5, -30, 4, -.4, 0, 7.6, 29, .25, 1), 1), (2.35, (-.9, -6.4, 7.9, -.42, 0, 8.1, 36, .16, 1)), (2.9, (-.8, -6.0, 7.95, -.42, 0, 8.12, 36, .16, 1), 1), (3.9, (-.6, -5.4, 8.05, -.42, 0, 8.15, 36, .16, 1), 1)]),
    (3.9, 5.2, [(3.9, (-2.6, -9.4, 6.0, -.4, -1.6, 2.4, 24, .3, 1)), (4.5, (-2.4, -14.4, 3.0, .1, -4.4, 2.4, 24, .3, 1), 1), (5.2, (-2.8, -18.6, 3.4, .2, -8.6, 2.0, 26, .2, 1), 1)]),
    (5.2, 8.6, [(5.2, (-4.0, -20.4, 6.4, .1, -10.2, 1.3, 33, .10, 1), 1), (7.0, (-1.0, -20.8, 7.2, 0, -10.2, 1.2, 34, .10, 1), 1), (8.6, (2.4, -20.4, 6.8, -.1, -10.2, 1.2, 34, .10, 1), 1)]),
    (8.6, 99, [(8.6, (0, -24, 3.0, 0, 0, 6.6, 23, .4, 1), 1), (10.4, (0, -33, 4.4, 0, 0, 7.4, 24, .4, 1), 1), (14.4, (0, -37, 5.0, 0, 0, 7.6, 25, .4, 1))])]
if opt("cams"): SHOTS = eval(open(opt("cams")).read())
CAM = bpy.data.objects.new("Cam", bpy.data.cameras.new("Cam")); S.collection.objects.link(CAM); S.camera = CAM; CAM.data.sensor_width = 36; CAM.data.sensor_fit = "HORIZONTAL" if not TALL else "VERTICAL"; CAM.data.sensor_height = 36; CAM.data.clip_end = 500; CAM.data.dof.use_dof = True
def camera(t, shot):
    x, y, z, a, b, c, lens, stop, _ = path(shot[2], t); p = Vector((x, y, z)); d = Vector((a, b, c))-p; return p, d.to_track_quat("-Z", "Y").to_euler(), lens, stop, d.length

# ---------- one moment
def moment(f):
    t = f/FPS; v, turns = spun(t); on = step(CLICK, CLICK+.30, t); late = step(CLICK+.12, CLICK+.75, t); hero = step(HERO, HERO+.2, t); end = step(18.7, 19.4, t) if MAC else 0
    setv("panel", (1.75*late*(.30 if 8.6 <= t < HERO else 1)) if MAC else lerp(.0, 1.0, step(0, .8, t))); setv("panel-before", .85*step(1.0, 2.0, t)*(1-late)); setv("switch", .50*on); setv("seam", 2.2*step(RUN, RUN+.25, t)); setv("front", max(0, t-RUN-.05)*13 if t > RUN else -1); setv("pulse", t*7); setv("wall", lerp(.045, .10, on)); setv("wallred", on); setv("traces", .30 if t < 5.5 else .45 if t < 8.6 or t >= HERO else .22)
    setv("ring", 2.4*step(SPIN[0], SPIN[0]+.7, t)); setv("back", .22*step(SPIN[0], SPIN[1], t)); setv("cpu", (t-CPU_ON)*1.6 if t > CPU_ON else 0); setv("gpu", (t-GPU_ON)*1.6 if t > GPU_ON else 0); setv("dust", lerp(.05, .20, max(v, .35*on)))
    if not MAC:
        setv("tile", 1.7); setv("under", 1-step(1.5, 2.2, t)); setv("wallred", 0); setv("wall", .075); setv("dust", .05+.30*step(CPU_ON, CPU_ON+1, t)); setv("cpu", (t-CPU_ON)*1.5 if t > CPU_ON else 0); setv("panel", .95*step(.1, 1.0, t)*(t < 3.9))
        for i in range(6): setv("gate%d" % i, (.10+1.0*(.5+.5*sin(2*pi*(t*.95-i/6)))**3)*step(RUN+.12*i, RUN+.12*i+.4, t))      # a slow wave of light, one crest a second
        for o in bpy.data.objects:
            if o.name in ("Picture", "Sheet", "Behind", "Key"): o.hide_render = t >= HERO
            if o.name in ("Picture2", "Sheet2", "Behind2", "Key2"): o.hide_render = t < HERO
    quiet = 1-.80*step(.9, 1.8, t)*(1-step(5.0, 6.6, t)) if MAC else 1                                 # in the dive the room steps back, the switch stays
    for n, k in {"Click": on, "Glow": .5*late, "Hot0": v, "Hot1": v, "Over": (1 if not TALL else lerp(.4, .3, step(3, 4, t)))*(quiet if t < 5.5 else 1), "EdgeL": quiet, "EdgeR": quiet, "Front": .35+.4*on, "ChipEdge": step(7, 8.5, t) if MAC else 1, "Face0": lerp(.5, .10, step(1.2, 1.9, t))+.42*v, "Face1": lerp(.5, .10, step(1.2, 1.9, t))+.42*v}.items():
        if n in LAMP: LAMP[n][0].energy = LAMP[n][1]*k
    return t, turns
def key(f):
    """This frame and the next, for the blur of what moves."""
    shot = next(s for s in SHOTS if s[0]*FPS <= f+1e-6 < s[1]*FPS); moment(f); R.motion_blur_shutter = 1. if shot is SHOTS[1] else .55
    for o in [CAM]+([KNOB] if KNOB else [])+[w for w, _ in ROT+HUBS]: o.animation_data_clear()
    for g in (f, f+1):
        t = g/FPS; p, r, lens, stop, dist = camera(t, shot)
        if g > f: r.make_compatible(CAM.rotation_euler)
        CAM.location, CAM.rotation_euler = p, r; CAM.keyframe_insert("location", frame=g); CAM.keyframe_insert("rotation_euler", frame=g)
        if g == f: CAM.data.lens = lens; CAM.data.dof.aperture_fstop = stop; CAM.data.dof.focus_distance = dist; dust(t, p)
        if KNOB: q = step(CLICK-.06, CLICK+.14, t); KNOB.location = (SX+lerp(-.17, .17, q), 0, SZ); KNOB.keyframe_insert("location", frame=g)
        for w, h in HUBS: w.rotation_euler = (0, -h*2*pi*3.4*spun(t)[1], 0); w.keyframe_insert("rotation_euler", frame=g)
        for w, h in ROT:                                                         # the blades as a film camera sees them: blurred over part of a step, and like under a stroboscope they only drift. Never more than two blades a second pass a spot, so nothing flickers
            v = spun(f/FPS)[0]; one = 2*pi/17; X = np.linspace(0, f/FPS, 400); seen = float(np.trapezoid([min(2*pi*3.4*spun(x)[0], 1.9*one) for x in X], X)); real = 2*pi*3.4*v/FPS*R.motion_blur_shutter; smear = max(min(real, .55*one), .55*one*step(.01, .22, v)); w.rotation_euler = (0, -h*(seen+smear/R.motion_blur_shutter*(g-f)), 0); w.keyframe_insert("rotation_euler", frame=g)
_key = key
def key(f):
    """As above, and every movement inside one picture runs evenly."""
    _key(f)
    for o in [CAM]+([KNOB] if KNOB else [])+[w for w, _ in ROT+HUBS]:
        for l in o.animation_data.action.layers:
            for st in l.strips:
                for bag in st.channelbags:
                    for c in bag.fcurves:
                        for k in c.keyframe_points: k.interpolation = "LINEAR"
R = S.render; C = S.cycles; R.engine = "CYCLES"; R.resolution_x, R.resolution_y = (1080, 1920) if TALL else (1920, 1080); R.resolution_percentage = int(opt("scale", 100)); R.image_settings.file_format = "PNG"; R.image_settings.color_mode = "RGB"; R.image_settings.compression = 40; R.dither_intensity = 1
C.samples = int(opt("samples", 64)); C.use_adaptive_sampling = True; C.adaptive_threshold = .02; C.use_denoising = True; C.denoiser = "OPENIMAGEDENOISE"; C.denoising_use_gpu = True; C.max_bounces = 7; C.transmission_bounces = 6; C.caustics_reflective = C.caustics_refractive = False; C.sample_clamp_indirect = 3; R.use_persistent_data = True
R.use_motion_blur = True; R.motion_blur_shutter = .55; R.motion_blur_position = "START"; S.view_settings.view_transform = "Khronos PBR Neutral"
for q in R.motion_blur_shutter_curve.curves[0].points: q.location.y = 1                # the shutter opens and closes at once
R.motion_blur_shutter_curve.update()
for w, _ in ROT+HUBS: w.cycles.motion_steps = 5
for o in bpy.data.objects:
    if o.parent in [w for w, _ in ROT+HUBS]: o.cycles.motion_steps = 5
if "--cpu" not in A:
    pr = bpy.context.preferences.addons["cycles"].preferences; pr.compute_device_type = "METAL"; pr.refresh_devices()
    for d in pr.devices: d.use = d.type == "METAL"
    C.device = "GPU"
frames = []
for part in opt("frames", "0").split(","): a, _, b = part.partition("-"); frames += range(int(a), int(b or a)+1)
import time
stop_at = time.time()+float(opt("seconds", 1e9))                                # leaves after so many seconds, so that others get the graphics chip too
for f in frames:
    name = os.path.join(OUT, f"f{f:04d}.png")
    if "--missing" in A and os.path.exists(name): continue
    if time.time() > stop_at: print("PAUSE at", f, flush=True); break
    key(f); S.frame_set(f); C.seed = f; R.filepath = name+".part.png"; t = time.time()
    if opt("save"): bpy.ops.wm.save_as_mainfile(filepath=os.path.abspath(opt("save"))); break
    bpy.ops.render.render(write_still=True); os.replace(name+".part.png", name); print("FRAME", f, "%.1f s" % (time.time()-t), flush=True)
else: print("ALL DONE", flush=True)
