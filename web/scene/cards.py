# Path-traced macro pictures for the five chapter plates, taken from the instrument that build.py saved.
# Run through cards.mjs, which passes the cameras and part positions of the tour, so a plate and its chapter share one angle.
# Usage: blender --background --python-exit-code 1 --python web/scene/cards.py -- build/scene/instrument.blend build/cards/views.json build/cards [samples]
import bpy, json, math, sys
from mathutils import Vector, Quaternion, Matrix
blend, views, out, samples = (sys.argv[sys.argv.index("--") + 1:] + ["160"])[:4]
bpy.ops.wm.open_mainfile(filepath=blend); S = bpy.context.scene; V = json.load(open(views)); O = bpy.data.objects
S.render.engine = "CYCLES"; S.cycles.samples = int(samples); S.cycles.use_denoising = True; S.cycles.seed = 4
try:
    p = bpy.context.preferences.addons["cycles"].preferences; p.compute_device_type = "METAL"; p.get_devices(); [setattr(d, "use", True) for d in p.devices]; S.cycles.device = "GPU"
except Exception as e: print("rendering on the processor:", e)
S.render.resolution_x, S.render.resolution_y = 720, 810; S.view_settings.view_transform = "AgX"; S.view_settings.look = "AgX - Medium High Contrast"; S.view_settings.exposure = V["exposure"]

def surface(name, color, rough, metal, lines=0, emit=0, glass=False):
    m = bpy.data.materials.get(name)
    if not m: return
    m.use_nodes = True; nt = m.node_tree; nt.nodes.clear(); b = nt.nodes.new("ShaderNodeBsdfPrincipled"); o = nt.nodes.new("ShaderNodeOutputMaterial"); nt.links.new(b.outputs[0], o.inputs[0])
    c = tuple(int(color[i:i + 2], 16) / 255 for i in (1, 3, 5)); c = tuple(x / 12.92 if x < .04 else ((x + .055) / 1.055) ** 2.4 for x in c)
    b.inputs["Base Color"].default_value = (*c, 1); b.inputs["Roughness"].default_value = rough; b.inputs["Metallic"].default_value = metal
    if emit: b.inputs["Emission Color"].default_value = (*c, 1); b.inputs["Emission Strength"].default_value = emit
    if glass: b.inputs["Transmission Weight"].default_value = 1; b.inputs["IOR"].default_value = 1.45
    if lines:                                                                   # fine directional machining
        g = nt.nodes.new("ShaderNodeTexCoord"); s = nt.nodes.new("ShaderNodeMapping"); s.inputs["Scale"].default_value = (.6, 90, 90); n = nt.nodes.new("ShaderNodeTexNoise"); n.inputs["Scale"].default_value = 2; n.inputs["Detail"].default_value = 3
        u = nt.nodes.new("ShaderNodeBump"); u.inputs["Strength"].default_value = lines; u.inputs["Distance"].default_value = .02
        nt.links.new(g.outputs["Object"], s.inputs[0]); nt.links.new(s.outputs[0], n.inputs["Vector"]); nt.links.new(n.outputs["Fac"], u.inputs["Height"]); nt.links.new(u.outputs[0], b.inputs["Normal"])
surface("Aluminium", "#b9b8b2", .27, 1, .12); surface("Steel", "#9a9994", .2, 1, .06); surface("Graphite", "#3c3d3b", .33, 1, .1); surface("Black", "#0d0e0e", .3, .2); surface("Warm", "#e4a24a", .2, 1); surface("Plate", "#4c4c49", .36, 1, .2)
surface("Dark", "#040404", .6, 0); surface("Engrave", "#050505", .5, 0); surface("Ceramic", "#e9e5da", .16, 0); surface("Glass", "#c9cac4", .02, 0, glass=True); surface("Lamp", "#ffe9c8", .5, 0, emit=5); surface("Light", "#fff4e2", .5, 0, emit=3); surface("Path", "#ffedd0", .5, 0, emit=3.2); surface("Halo", "#fff2dd", .5, 0, emit=2.2); surface("Table", "#141514", .5, .2)

W = bpy.data.worlds.new("Room"); W.use_nodes = True; W.node_tree.nodes["Background"].inputs[0].default_value = (.012, .012, .0115, 1); S.world = W
def card(x, y, z, w, h, power, tint=(1, .985, .95)):
    L = bpy.data.lights.new("L", "AREA"); L.shape = "RECTANGLE"; L.size, L.size_y, L.energy, L.color = w, h, power, tint; o = O.new("L", L); S.collection.objects.link(o); o.location = (x, y, z); o.rotation_euler = (-Vector((x, y, z))).to_track_quat("-Z", "Y").to_euler()
card(-7, 6, 15, 18, 3.2, 5200); card(5, 15, 6, 24, 1.2, 4200); card(-15, -5, 8, 1.2, 14, 1700); card(6, -13, 5, 10, .8, 500, (1, .74, .42)); card(-2, -16, 9, 14, 1.2, 1500)
rest = {o.name: (o.location.copy(), o.rotation_euler.to_quaternion(), o.rotation_mode) for o in O if o.type == "MESH"}
def bar(name, x, y, z, w, m): o = O.new(name, bpy.data.meshes.new(name)); o.data.from_pydata([(x + a * w, y - .16 + b * .05, z + c * .05) for a in (0, 1) for b in (0, 1) for c in (-1, 1)], [], [(0, 1, 3, 2), (4, 6, 7, 5), (0, 4, 5, 1), (2, 3, 7, 6), (1, 5, 7, 3), (0, 2, 6, 4)]); o.data.materials.append(m); S.collection.objects.link(o)
bpy.data.materials.new("Amber"); surface("Amber", "#e4a24a", .4, 0, emit=.85)
for k in ("power", "work"): bar(k, V["gauge"]["x0"], V["gauge"]["y"], V["gauge"][k], V["gauge"]["len"] * V["share"][k], bpy.data.materials["Amber"])
for i in range(V["marks"]):
    for z, share in ((1.66, V["share"]["read"]), (1.28, V["share"]["write"])):
        u = i / V["marks"]
        if u < share: bar("mark", .575 - 1.4 + u * 2.8, -3.18 + .16, z, .06, bpy.data.materials["Amber"])
for n, v in V["views"].items():
    for k in ("OpticGlass", "Panes"): O[k].hide_render = k == "OpticGlass" and n == "gpu"          # its mirror image would look like two more bars
    for k, (l, q, mode) in rest.items(): O[k].rotation_mode = "QUATERNION"; O[k].location, O[k].rotation_quaternion = l, q
    s = v["set"]
    for k in ("LidShell", "LidGlass", "LidIcon"): O[k].rotation_quaternion = Quaternion((1, 0, 0), -s["lid"])
    for k in ("Dial", "DialPointer"): O[k].rotation_quaternion = Quaternion((0, 0, 1), s["dial"])
    O["ShutterFront"].rotation_quaternion = rest["ShutterFront"][1] @ Quaternion((0, 0, 1), s["shutter"])
    for k in ("RotorA", "HubMarkA"): O[k].rotation_quaternion = Quaternion((0, 0, 1), .4)
    for k in ("Lever", "LeverTip"): O[k].rotation_quaternion = Quaternion((0, 1, 0), s["lever"])
    for f in [o for o in O if o.name.startswith("Fin")]:
        e = O[f"anchor_{f.name.lower()}"]; f.location = f.location.lerp(e.location, s["fins"]); f.rotation_quaternion = f.rotation_quaternion.slerp(e.rotation_euler.to_quaternion(), s["fins"])
    c = bpy.data.cameras.new(n); o = O.new(n, c); S.collection.objects.link(o); S.camera = o; pos, aim = Vector(v["pos"]), Vector(v["at"]); o.location = pos; o.rotation_euler = (aim - pos).to_track_quat("-Z", "Y").to_euler(); c.clip_start = .02
    c.sensor_fit = "VERTICAL"; c.angle_y = math.radians(v["fov"]); c.dof.use_dof = True; c.dof.focus_distance = (Vector(v["focus"]) - pos).length; c.dof.aperture_fstop = v["stop"]
    S.render.filepath = f"{out}/{n}.png"; bpy.ops.render.render(write_still=True); print("PICTURE", n)
