"""Blender scene for the TESSERA card of the HIDPhone board.

    /Applications/Blender.app/Contents/MacOS/Blender -b -P cad/render/scene.py -- [--final] [--marks] \
        [--cad=DIR] [--out=DIR] <shot> ...

Shots: SHOTCFG below. Every run builds the scene from `cad/out/render` (written by
`cad/shell.py`; `--cad=cad/out/compact/render` takes another version), so no .blend file holds stale
geometry. Images go to `cad/render/out` or to `--out`, each with a JSON file that says where the top
centre of every body lands in the picture. `--marks` writes only the JSON files.

Scene unit = 1 cm (STL millimetres x 0.1). All product bodies are children of the empty
"Card", whose local frame is the card frame of `cad/shell.py`.
"""
import json
import math
import os
import sys

import bmesh
import bpy
from bpy_extras.object_utils import world_to_camera_view
from mathutils import Vector

ARGS = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
QUALITY = "final" if "--final" in ARGS else "draft"
SHOTS = [a for a in ARGS if not a.startswith("--")]
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
S = 0.1  # mm -> scene units (cm)
OPTS = dict(a[2:].split("=", 1) for a in ARGS if a.startswith("--") and "=" in a)
CAD = os.path.abspath(OPTS.get("cad", os.path.join(ROOT, "cad/out/render")))
OUT = os.path.abspath(OPTS.get("out", os.path.join(ROOT, "cad/render/out")))
os.makedirs(OUT, exist_ok=True)


# ----------------------------------------------------------------- helpers
def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"
    prefs = bpy.context.preferences.addons["cycles"].preferences
    prefs.compute_device_type = "METAL"
    prefs.get_devices()
    for d in prefs.devices:
        d.use = True
    cy = sc.cycles
    cy.device = "GPU"
    cy.samples = {"draft": 48, "final": 384}[QUALITY]
    cy.use_denoising = True
    cy.max_bounces = 24
    cy.transmission_bounces = 24
    cy.glossy_bounces = 12
    cy.transparent_max_bounces = 24
    sc.render.film_transparent = False
    sc.view_settings.view_transform = "AgX"
    try:
        sc.view_settings.look = "AgX - Medium High Contrast"
    except TypeError:
        pass
    return sc


def principled(name, color, rough=0.5, metal=0.0, trans=0.0, ior=1.5, coat=0.0,
               emission=None, shadow_pass=0.0, layer_bump=0.0, noise_bump=0.0):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    bsdf = nt.nodes["Principled BSDF"]
    out = nt.nodes["Material Output"]
    bsdf.inputs["Base Color"].default_value = (*color[:3], 1)
    bsdf.inputs["Roughness"].default_value = rough
    bsdf.inputs["Metallic"].default_value = metal
    bsdf.inputs["Transmission Weight"].default_value = trans
    bsdf.inputs["IOR"].default_value = ior
    bsdf.inputs["Coat Weight"].default_value = coat
    if emission:
        bsdf.inputs["Emission Color"].default_value = (*emission[0], 1)
        bsdf.inputs["Emission Strength"].default_value = emission[1]
    if layer_bump or noise_bump:
        tc = nt.nodes.new("ShaderNodeTexCoord")
        bump = nt.nodes.new("ShaderNodeBump")
        bump.inputs["Distance"].default_value = 0.01
        if layer_bump:
            # 0.2 mm print layers = 0.02 units along the card's z axis
            sep = nt.nodes.new("ShaderNodeSeparateXYZ")
            wave = nt.nodes.new("ShaderNodeMath")
            wave.operation = "SINE"
            mul = nt.nodes.new("ShaderNodeMath")
            mul.operation = "MULTIPLY"
            mul.inputs[1].default_value = 2 * math.pi / 0.02
            nt.links.new(tc.outputs["Object"], sep.inputs[0])
            nt.links.new(sep.outputs["Z"], mul.inputs[0])
            nt.links.new(mul.outputs[0], wave.inputs[0])
            nt.links.new(wave.outputs[0], bump.inputs["Height"])
            bump.inputs["Strength"].default_value = layer_bump
        else:
            noise = nt.nodes.new("ShaderNodeTexNoise")
            noise.inputs["Scale"].default_value = 18
            noise.inputs["Detail"].default_value = 6
            nt.links.new(tc.outputs["Object"], noise.inputs["Vector"])
            nt.links.new(noise.outputs["Fac"], bump.inputs["Height"])
            bump.inputs["Strength"].default_value = noise_bump
        nt.links.new(bump.outputs["Normal"], bsdf.inputs["Normal"])
    if shadow_pass:
        # Let light reach the parts inside a clear shell: shadow rays pass the
        # shell tinted instead of being blocked by the refraction lobe.
        lp = nt.nodes.new("ShaderNodeLightPath")
        tr = nt.nodes.new("ShaderNodeBsdfTransparent")
        tr.inputs["Color"].default_value = (*[c * shadow_pass for c in color[:3]], 1)
        mix = nt.nodes.new("ShaderNodeMixShader")
        nt.links.new(lp.outputs["Is Shadow Ray"], mix.inputs["Fac"])
        nt.links.new(bsdf.outputs["BSDF"], mix.inputs[1])
        nt.links.new(tr.outputs["BSDF"], mix.inputs[2])
        nt.links.new(mix.outputs["Shader"], out.inputs["Surface"])
    return m


def clean_mesh(ob, sharp_deg=28):
    me = ob.data
    bm = bmesh.new()
    bm.from_mesh(me)
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-5)
    bm.to_mesh(me)
    bm.free()
    for p in me.polygons:
        p.use_smooth = True
    me.set_sharp_from_angle(angle=math.radians(sharp_deg))
    me.update()


def import_stl(name, parent, mat):
    bpy.ops.wm.stl_import(filepath=os.path.join(CAD, name + ".stl"), global_scale=S)
    ob = bpy.context.selected_objects[0]
    ob.name = name
    clean_mesh(ob)
    ob.data.materials.clear()
    ob.data.materials.append(mat)
    ob.parent = parent
    return ob


def look_at(ob, target):
    d = Vector(target) - ob.location
    ob.rotation_euler = d.to_track_quat("-Z", "Y").to_euler()


def area(name, loc, target, size, power, color=(1, 1, 1)):
    ld = bpy.data.lights.new(name, "AREA")
    ld.shape = "RECTANGLE"
    ld.size, ld.size_y = size
    ld.energy = power
    ld.color = color
    ob = bpy.data.objects.new(name, ld)
    bpy.context.scene.collection.objects.link(ob)
    ob.location = loc
    look_at(ob, target)
    return ob


def camera(loc, target, lens=85, fstop=None, ortho=None):
    cd = bpy.data.cameras.new("Camera")
    cd.lens = lens
    cd.sensor_width = 36
    cd.clip_start, cd.clip_end = 0.1, 1000
    if ortho:
        cd.type = "ORTHO"
        cd.ortho_scale = ortho
    ob = bpy.data.objects.new("Camera", cd)
    bpy.context.scene.collection.objects.link(ob)
    ob.location = loc
    look_at(ob, target)
    if fstop:
        cd.dof.use_dof = True
        cd.dof.focus_distance = (Vector(target) - Vector(loc)).length
        cd.dof.aperture_fstop = fstop
    bpy.context.scene.camera = ob
    return ob


def rounded_box(name, size, radius, mat, loc=(0, 0, 0), segments=12):
    bpy.ops.mesh.primitive_cube_add(size=1, location=loc)
    ob = bpy.context.active_object
    ob.name = name
    ob.scale = size
    bpy.ops.object.transform_apply(scale=True)
    bev = ob.modifiers.new("bevel", "BEVEL")
    bev.width = radius
    bev.segments = segments
    bev.limit_method = "ANGLE"
    for p in ob.data.polygons:
        p.use_smooth = True
    ob.data.materials.append(mat)
    return ob


def disc(radius, depth, mat, loc):
    bpy.ops.mesh.primitive_cylinder_add(radius=radius, depth=depth, vertices=64, location=loc)
    ob = bpy.context.active_object
    ob.data.materials.append(mat)
    bpy.ops.object.shade_auto_smooth()
    return ob


# --------------------------------------------------------------- materials
def materials(shell):
    m = {}
    shells = {
        # name: (colour, roughness, transmission, shadow tint)
        "clear": ((0.86, 0.93, 0.95), 0.22, 0.94, 0.9),
        "smoke": ((0.10, 0.11, 0.13), 0.20, 0.90, 0.5),
        "bone": ((0.86, 0.84, 0.78), 0.55, 0.0, 0.0),
        "signal": ((0.95, 0.27, 0.05), 0.5, 0.0, 0.0),
    }
    col, rough, trans, tint = shells[shell]
    m["shell"] = principled("shell_" + shell, col, rough=rough, trans=trans, ior=1.57,
                            shadow_pass=tint, layer_bump=0.12)
    m["cell"] = principled("cell_foil", (0.72, 0.73, 0.75), rough=0.38, metal=1.0, noise_bump=0.05)
    m["cell_tape"] = principled("tape", (0.80, 0.62, 0.20), rough=0.35, trans=0.5)
    m["ring"] = principled("ring_steel", (0.62, 0.63, 0.66), rough=0.28, metal=1.0)
    m["steel"] = principled("steel", (0.75, 0.75, 0.77), rough=0.22, metal=1.0)
    m["pcb"] = principled("module_pcb", (0.012, 0.03, 0.14), rough=0.35, coat=0.6)
    m["parts"] = principled("module_parts", (0.02, 0.02, 0.022), rough=0.45)
    m["antenna"] = principled("antenna_ceramic", (0.78, 0.77, 0.72), rough=0.5)
    m["knob"] = principled("knob", (0.015, 0.015, 0.016), rough=0.5)
    m["switch_frame"] = principled("switch_frame", (0.05, 0.05, 0.055), rough=0.38, metal=1.0)
    m["phenolic"] = principled("phenolic", (0.50, 0.30, 0.12), rough=0.6)
    m["mic_pcb"] = principled("mic_pcb", (0.13, 0.02, 0.26), rough=0.35, coat=0.6)
    m["capsule"] = principled("capsule", (0.80, 0.80, 0.82), rough=0.3, metal=1.0, noise_bump=0.02)
    m["felt"] = principled("felt", (0.01, 0.01, 0.011), rough=0.95, noise_bump=0.3)
    m["wire_red"] = principled("wire_red", (0.62, 0.02, 0.02), rough=0.45)
    m["wire_black"] = principled("wire_black", (0.012, 0.012, 0.013), rough=0.45)
    m["wire_yellow"] = principled("wire_yellow", (0.80, 0.50, 0.02), rough=0.45)
    m["wire_white"] = principled("wire_white", (0.78, 0.78, 0.76), rough=0.45)
    m["floor_dark"] = principled("floor_dark", (0.012, 0.012, 0.014), rough=0.55)
    m["floor_light"] = principled("floor_light", (0.42, 0.42, 0.41), rough=0.7)
    m["phone"] = principled("phone_frame", (0.20, 0.20, 0.21), rough=0.42, metal=0.9)
    m["phone_glass"] = principled("phone_glass", (0.035, 0.036, 0.04), rough=0.5, coat=0.3)
    m["lens"] = principled("lens", (0.005, 0.005, 0.01), rough=0.03, coat=1.0)
    return m


MATMAP = {"tray": "shell", "lid": "shell", "cell": "cell", "cell_tape": "cell_tape", "ring": "ring",
          "module_pcb": "pcb", "module_usb": "steel", "module_parts": "parts", "module_antenna": "antenna",
          "switch_body": "switch_frame", "switch_base": "phenolic", "switch_pins": "steel", "switch_knob": "knob",
          "mic_pcb": "mic_pcb", "mic_capsule": "capsule", "mic_felt": "felt", "mic_parts": "parts",
          "wires_red": "wire_red", "wires_black": "wire_black", "wires_yellow": "wire_yellow", "wires_white": "wire_white"}


# -------------------------------------------------------------------- scene
def build(shot):
    cfg = SHOTCFG[shot]
    sc = reset()
    sc.render.resolution_x, sc.render.resolution_y = cfg.get("res", (2400, 1500))
    sc.render.resolution_percentage = 50 if QUALITY == "draft" else 100
    m = materials(cfg.get("shell", "clear"))
    manifest = json.load(open(os.path.join(CAD, "manifest.json")))
    X, Y, Z = manifest["card"]

    pivot = bpy.data.objects.new("CardPivot", None)
    card = bpy.data.objects.new("Card", None)
    for o in (pivot, card):
        sc.collection.objects.link(o)
    card.parent = pivot
    card.location = (-X / 2 * S, -Y / 2 * S, -Z / 2 * S)
    pivot.location = cfg.get("loc", (0, 0, Z / 2 * S))
    pivot.rotation_euler = [math.radians(a) for a in cfg.get("rot", (0, 0, 0))]

    ex = cfg.get("explode", 0.0)
    hide = tuple(cfg.get("hide", ())) + (("wires",) if ex else ())
    for b in manifest["bodies"]:
        name = b["body"]
        ob = import_stl(name, card, m[MATMAP.get(name, "steel" if name.startswith("screw_") else "shell")])
        ob.location = Vector(b["explode_offset"]) * ex * S
        ob.hide_render = name.startswith(hide)

    # stage
    theme = cfg.get("theme", "dark")
    world = bpy.data.worlds.new("World")
    world.use_nodes = True
    bg = world.node_tree.nodes["Background"]
    bg.inputs["Color"].default_value = (0.004, 0.004, 0.006, 1) if theme == "dark" else (0.9, 0.9, 0.88, 1)
    bg.inputs["Strength"].default_value = 1.0 if theme == "dark" else 0.2
    sc.world = world
    if cfg.get("floor", True):
        bpy.ops.mesh.primitive_plane_add(size=400, location=(0, 0, cfg.get("floor_z", 0)))
        fl = bpy.context.active_object
        fl.name = "Floor"
        fl.data.materials.append(m["floor_dark" if theme == "dark" else "floor_light"])
    if cfg.get("phone"):
        # the card turns by 90 degrees about z: its ring centre sits on the phone's centre line
        rx, ry = manifest["ring_centre"]
        phone(m, ((Y / 2 - ry) * S, (rx - X / 2) * S))
    k = cfg.get("light", 0.3)
    if theme == "dark":
        area("Key", (-10, -14, 22), (0, 0, 0), (26, 14), 9000 * k, (1.0, 0.96, 0.9))
        area("RimWarm", (18, 10, 6), (0, 0, 0.5), (10, 3), 5200 * k, (1.0, 0.42, 0.12))
        area("RimCool", (-20, 12, 5), (0, 0, 0.5), (12, 3), 4200 * k, (0.25, 0.6, 1.0))
        area("Top", (0, 4, 26), (0, 0, 0), (30, 30), 2500 * k)
        if cfg.get("bounce"):
            # a soft panel behind the card: flat metal seen at a low angle mirrors it instead of the black world
            area("Bounce", (14, 24, 14), (0, 0, 0.5), (30, 16), cfg["bounce"] * k, (1.0, 0.97, 0.92))
    else:
        area("Key", (-12, -16, 26), (0, 0, 0), (30, 20), 9000 * k)
        area("Fill", (18, -6, 14), (0, 0, 0), (16, 16), 2000 * k, (0.92, 0.96, 1.0))
        area("Back", (4, 20, 14), (0, 0, 0), (26, 8), 4000 * k, (1.0, 0.95, 0.9))
    camera(cfg["cam"], cfg.get("target", (0, 0, 0.35)), cfg.get("lens", 85), cfg.get("fstop"),
           cfg.get("ortho"))
    sc.view_settings.exposure = cfg.get("exposure", 0.0)
    # where each body lands in the picture, as fractions from the top left: the deck's callouts use it
    bpy.context.view_layer.update()
    marks = {}
    for b in manifest["bodies"]:
        ob = bpy.data.objects[b["body"]]
        box = [Vector(c) for c in ob.bound_box]
        lo, hi = box[0], box[6]
        top = ob.matrix_world @ Vector(((lo.x + hi.x) / 2, (lo.y + hi.y) / 2, hi.z))
        u, v, _ = world_to_camera_view(sc, sc.camera, top)
        marks[b["body"]] = [round(u, 4), round(1 - v, 4)]
    json.dump(marks, open(os.path.join(OUT, shot + ".json"), "w"), indent=1)
    sc.render.filepath = os.path.join(OUT, shot + ".png")
    sc.render.image_settings.file_format = "PNG"
    if "--marks" in ARGS:
        return
    bpy.ops.render.render(write_still=True)
    print("rendered", sc.render.filepath)


def phone(m, ring):
    """A plain iPhone 16, back up. The ring centre is the phone's centre (73.82 from the top)."""
    rx, ry = ring
    w, h, t = 7.163, 14.764, 0.781
    rounded_box("Phone", (w, h, t), 0.36, m["phone_glass"], (rx, ry, t / 2))
    rounded_box("PhoneFrame", (w + 0.02, h + 0.02, t - 0.24), 0.11, m["phone"], (rx, ry, t / 2))
    # camera plateau: its lower edge is 30.10 mm above the ring centre
    pw, ph, pt = 1.8, 3.6, 0.185
    ix, iy = rx - w / 2 + 0.75 + pw / 2, ry + 3.01 + ph / 2
    rounded_box("Plateau", (pw, ph - pw, pt), 0.01, m["phone_glass"], (ix, iy, t + pt / 2), segments=2)
    for dy in (-(ph - pw) / 2, (ph - pw) / 2):
        disc(pw / 2, pt, m["phone_glass"], (ix, iy + dy, t + pt / 2))
        disc(0.70, pt + 0.08, m["phone"], (ix, iy + dy, t + pt / 2 + 0.04))
        disc(0.50, pt + 0.09, m["lens"], (ix, iy + dy, t + pt / 2 + 0.045))


# -------------------------------------------------------------------- shots
SHOTCFG = {
    # closed card, lid face to the camera, floating
    "hero": dict(rot=(18, -14, 24), loc=(0, 0, 3.0), cam=(4, -27, 15), target=(0, 0, 2.9), lens=85,
                 fstop=8, shell="clear"),
    # the README banner: the hero pose in a wide frame, the card to the right of the title
    "banner": dict(rot=(18, -14, 24), loc=(0, 0, 3.0), cam=(0.5, -27, 14.3), target=(-3.5, 0, 2.2), lens=48,
                   fstop=8, shell="clear", res=(3000, 1200)),
    # same pose, opaque shell
    "hero_bone": dict(rot=(18, -14, 24), loc=(0, 0, 3.0), cam=(4, -27, 15), target=(0, 0, 2.9),
                      lens=85, fstop=8, shell="bone"),
    # phone face with the magnet ring
    "ring_side": dict(rot=(198, 14, -24), loc=(0, 0, 3.0), cam=(-3, -27, 14), target=(0, 0, 2.9),
                      lens=85, fstop=8, shell="signal"),
    # exploded, light stage
    "exploded": dict(rot=(0, 0, 28), loc=(0, 0, 4.0), explode=1.0, theme="light", shell="bone",
                     cam=(8, -36, 27.5), target=(0, 0, 6.5), lens=95, res=(2400, 1800)),
    # exploded, dark stage, clear shell
    "exploded_dark": dict(rot=(0, 0, 28), loc=(0, 0, 4.0), explode=1.0, shell="clear", bounce=2500,
                          cam=(8, -36, 27.5), target=(0, 0, 6.5), lens=95, res=(2400, 1800)),
    # lid off: module, microphone board, switch, cell and the wires
    "open": dict(rot=(0, 0, 18), hide=("lid",), cam=(-12, -21, 15), target=(0, 0, 0.3), lens=85,
                 fstop=5.6, shell="bone", bounce=2500),
    # macro on the module and its USB-C corner, the microphone board behind
    "macro": dict(rot=(0, 0, 0), hide=("lid",), cam=(-6.6, -7.9, 3.6), target=(-2.4, -1.2, 0.45), lens=100,
                  fstop=4, shell="clear", bounce=2500),
    # macro on the grille over the capsule and the switch in its bay
    "mic": dict(rot=(0, 0, 180), cam=(5.6, -8.6, 5.6), target=(2.05, -2.0, 0.7), lens=62, fstop=16,
                shell="clear", bounce=2500),
    # top view, lid off
    "top": dict(rot=(0, 0, 0), hide=("lid",), theme="light", shell="bone", cam=(0, 0, 40),
                target=(0, 0, 0), ortho=10.5, res=(2400, 1600)),
    # on the back of a phone: the card stands upright, the far end toward the cameras
    "phone": dict(rot=(0, 0, 90), loc=(0, 0, 0.781 + 0.4), phone=True,
                  cam=(-11, -19, 15), target=(0, 0.6, 0.6), lens=50, fstop=8, shell="clear", light=0.45),
}

for s in SHOTS:
    build(s)
