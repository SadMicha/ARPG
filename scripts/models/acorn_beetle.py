"""ENM_Swarmer_Glimmerwood: the Acorn Beetle (Glimmerwood swarmer skin, 04 §3.3).

Re-runnable Blender build script (owner's Creature_Prompt_v2 template, ROUNDED style).
Run inside Blender:  exec(open(r"<repo>/scripts/models/acorn_beetle.py").read())
Everything is rebuilt in the "ENM_Swarmer_Glimmerwood" collection; tweak the numbers below.

Axes: the beetle faces -Y, up is +Z, units are studs (1 BU = 1 stud; export scales it).
"""

import math
import random

import bmesh
import bpy
from mathutils import Matrix, Vector

NAME = "ENM_Swarmer_Glimmerwood"
SEED = 7

# --- proportions (studs) -------------------------------------------------------------
BODY = (1.62, 1.9, 1.2)  # width, length, height of the round body
BODY_Z = 0.64  # body centre height (legs below)
SHELL = (1.9, 2.12, 1.42)  # shell ellipsoid (sits over the body, slightly back)
SHELL_OFF = (0.0, 0.12, 0.77)
SHELL_FRONT_Y = -0.6  # the shell (and rim) stops here at the front: the face shows below
SHELL_BOTTOM_Z = 0.53  # ... and here along the sides
RIM = 0.25  # gold rim width
RIM_PROUD = 1.05  # rim scale over the shell (sits on top of it)
LEG_LEN = 0.5
LEG_R = (0.2, 0.16)  # leg radius at hip, at foot
EYE_R = 0.19
OUTLINE = 0.035  # inverted-hull thickness

# --- colours (Step 1) --------------------------------------------------------------------
COLORS = {
    "Body": "#33433C",
    "Shell": "#2F3D37",
    "Gold": "#D9A84E",
    "Eye": "#2B211C",
    "Shine": "#FFFFFF",
    "Ink": "#141917",
}


def hex_rgba(h):
    h = h.lstrip("#")
    srgb = [int(h[i : i + 2], 16) / 255 for i in (0, 2, 4)]
    lin = [c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4 for c in srgb]
    return (*lin, 1.0)


def material(name):
    full = f"{NAME}_{name}"
    m = bpy.data.materials.get(full) or bpy.data.materials.new(full)
    m.use_nodes = True
    bsdf = next(n for n in m.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    bsdf.inputs["Base Color"].default_value = hex_rgba(COLORS[name])
    bsdf.inputs["Roughness"].default_value = 0.2 if name == "Shine" else 0.75
    m.diffuse_color = hex_rgba(COLORS[name])
    if name == "Ink":
        m.use_backface_culling = True
    return m


def reset():
    col = bpy.data.collections.get(NAME)
    if col:
        for ob in list(col.all_objects):
            bpy.data.objects.remove(ob, do_unlink=True)
    else:
        col = bpy.data.collections.new(NAME)
        bpy.context.scene.collection.children.link(col)
    return col


COL = reset()
# Blender's default startup cube would hide the model: hide it (never delete user objects).
_cube = bpy.data.objects.get("Cube")
if _cube and _cube.type == "MESH" and len(_cube.data.vertices) == 8:
    _cube.hide_set(True)
    _cube.hide_render = True
RNG = random.Random(SEED)
MATS = {k: material(k) for k in COLORS}


def obj_from_bm(name, bm, mat, parent=None):
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    for p in me.polygons:
        p.use_smooth = False
    ob = bpy.data.objects.new(name, me)
    COL.objects.link(ob)
    ob.data.materials.append(MATS[mat])
    if parent:
        ob.parent = parent
    return ob


def empty(name, parent=None):
    e = bpy.data.objects.new(name, None)
    e.empty_display_size = 0.3
    COL.objects.link(e)
    if parent:
        e.parent = parent
    return e


def jitter(bm, amount):
    for v in bm.verts:
        v.co += Vector((RNG.uniform(-1, 1), RNG.uniform(-1, 1), RNG.uniform(-1, 1))) * amount


def ellipsoid(size, center, subdiv=2):
    bm = bmesh.new()
    bmesh.ops.create_icosphere(bm, subdivisions=subdiv, radius=0.5)
    bmesh.ops.scale(bm, vec=Vector(size), verts=bm.verts)
    bmesh.ops.translate(bm, vec=Vector(center), verts=bm.verts)
    return bm


def keep(bm, test):
    """Delete faces whose centre fails test(center)."""
    bad = [f for f in bm.faces if not test(f.calc_center_median())]
    bmesh.ops.delete(bm, geom=bad, context="FACES")


def cut(bm, co, no):
    """Clean planar cut: keep the side the normal `no` points to."""
    geom = bm.verts[:] + bm.edges[:] + bm.faces[:]
    bmesh.ops.bisect_plane(bm, geom=geom, plane_co=Vector(co), plane_no=Vector(no), clear_inner=True)


def outline(ob):
    """Inverted hull (template: Solidify, offset +1, flip normals, rim off, ink material)."""
    ob.data.materials.append(MATS["Ink"])
    mod = ob.modifiers.new("Outline", "SOLIDIFY")
    mod.thickness = OUTLINE
    mod.offset = 1.0
    mod.use_flip_normals = True
    mod.use_rim = False
    mod.material_offset = len(ob.data.materials) - 1


def cone(r1, r2, depth, sides=8, caps=True):
    bm = bmesh.new()
    bmesh.ops.create_cone(bm, cap_ends=caps, segments=sides, radius1=r1, radius2=r2, depth=depth)
    return bm


def place(bm, loc, direction, roll=0.0):
    """Point the +Z axis of a primitive along `direction`, base at loc."""
    d = Vector(direction).normalized()
    rot = Vector((0, 0, 1)).rotation_difference(d).to_matrix().to_4x4()
    rot = rot @ Matrix.Rotation(roll, 4, "Z")
    bmesh.ops.transform(bm, matrix=Matrix.Translation(loc) @ rot, verts=bm.verts)
    return bm


# --- groups ------------------------------------------------------------------------------
root = empty(NAME)
torso_grp = empty("Torso_Grp", root)
head_grp = empty("Head_Grp", root)
legs_grp = empty("Legs_Grp", root)
extras_grp = empty("Extras_Grp", root)

# --- torso: round body (its front is the face) ---------------------------------------------
bm = ellipsoid(BODY, (0, 0, BODY_Z))
jitter(bm, 0.025)
# the body's top is hidden inside the shell: drop those faces (tri budget)
keep(bm, lambda c: not (c.z > SHELL_BOTTOM_Z + 0.2 and c.y > SHELL_FRONT_Y + 0.35))
body = obj_from_bm("Body", bm, "Body", torso_grp)
outline(body)

# --- shell: big ellipsoid cap, open at the front (face) and along the bottom ----------------
sx, sy, sz = SHELL
ox, oy, oz = SHELL_OFF


def shell_region(c):
    return c.y > SHELL_FRONT_Y and c.z > SHELL_BOTTOM_Z


bm = ellipsoid(SHELL, SHELL_OFF)
jitter(bm, 0.02)
cut(bm, (0, SHELL_FRONT_Y, 0), (0, 1, 0))
cut(bm, (0, 0, SHELL_BOTTOM_Z), (0, 0, 1))
shell = obj_from_bm("Shell", bm, "Shell", torso_grp)
outline(shell)

# --- gold rim: a band along the shell's open edge (front arch + side band) -----------------
big = (sx * RIM_PROUD, sy * RIM_PROUD, sz * RIM_PROUD)
# front arch: the strip just behind the open front, above the side band
bm = ellipsoid(big, SHELL_OFF)
cut(bm, (0, SHELL_FRONT_Y - 0.01, 0), (0, 1, 0))
cut(bm, (0, SHELL_FRONT_Y + RIM, 0), (0, -1, 0))
cut(bm, (0, 0, SHELL_BOTTOM_Z - 0.01), (0, 0, 1))
# side band: the strip just above the open bottom edge, behind the arch
bm2 = ellipsoid(big, SHELL_OFF)
cut(bm2, (0, 0, SHELL_BOTTOM_Z - 0.01), (0, 0, 1))
cut(bm2, (0, 0, SHELL_BOTTOM_Z + RIM * 0.9), (0, 0, -1))
cut(bm2, (0, SHELL_FRONT_Y + RIM - 0.02, 0), (0, 1, 0))
tmp = bpy.data.meshes.new("tmp")
bm2.to_mesh(tmp)
bm.from_mesh(tmp)
bpy.data.meshes.remove(tmp)
bm2.free()
bmesh.ops.solidify(bm, geom=bm.faces[:], thickness=0.09)
rim = obj_from_bm("Rim", bm, "Gold", torso_grp)
outline(rim)

# --- spikes: crest along the front-top of the shell + a few small ones on the back ----------
crest_y = SHELL_FRONT_Y + 0.42
top_z = oz + sz / 2
crest = [(0.0, 0.46, 0.15), (0.36, 0.32, 0.12), (-0.36, 0.32, 0.12), (0.72, 0.26, 0.1), (-0.72, 0.26, 0.1)]
for i, (x, h, r) in enumerate(crest):
    # put each spike on the shell surface (ellipsoid) and point it along the surface normal
    nx = x / (sx / 2)
    ny = (crest_y - oy) / (sy / 2)
    nz = math.sqrt(max(0.0, 1 - nx * nx - ny * ny))
    p = Vector((x, crest_y, oz + nz * sz / 2))
    n = Vector((nx / (sx / 2), ny / (sy / 2), nz / (sz / 2))).normalized()
    bm = place(cone(r, 0.0, h, 6, caps=False), p + n * (h / 2 - 0.04), n)
    sp = obj_from_bm(f"Spike_Crest{i}", bm, "Shell", extras_grp)
    outline(sp)
back = [(0.6, 0.3, 0.55), (0.75, 0.8, 0.3), (0.35, 0.85, 0.65)]
for i, (ax, ay, az) in enumerate(back):
    for side in (1, -1):
        n = Vector((side * ax, ay, az)).normalized()
        p = Vector((n.x * sx / 2, oy + n.y * sy / 2, oz + n.z * sz / 2))
        bm = place(cone(0.08, 0.0, 0.22, 6, caps=False), p + n * 0.08, n, RNG.uniform(0, 1))
        # small detail on an outlined shell: no outline of its own (template + tri budget)
        obj_from_bm(f"Spike_Back{i}_{'L' if side > 0 else 'R'}", bm, "Shell", extras_grp)

# --- face: eyes with a shine dot, two hooked mandibles --------------------------------------
face_y = -BODY[1] / 2
for side in (1, -1):
    ex, ez = 0.3 * side, BODY_Z + 0.02
    ey = face_y + 0.17
    bm = ellipsoid((EYE_R * 2, EYE_R * 1.3, EYE_R * 2.1), (ex, ey, ez), 1)
    obj_from_bm(f"Eye_{'L' if side > 0 else 'R'}", bm, "Eye", head_grp)
    bm = ellipsoid((0.085, 0.05, 0.085), (ex + 0.05 * side, ey - EYE_R * 0.55, ez + 0.07), 1)
    obj_from_bm(f"EyeShine_{'L' if side > 0 else 'R'}", bm, "Shine", head_grp)
    # mandible: two tapering segments curling inward
    base = Vector((0.17 * side, face_y + 0.14, BODY_Z - 0.3))
    tip_dir = Vector((-0.35 * side, -1.0, -0.25))
    bm = place(cone(0.1, 0.07, 0.24), base + tip_dir.normalized() * 0.12, tip_dir)
    hook_base = base + tip_dir.normalized() * 0.23
    hook_dir = Vector((-0.9 * side, -0.4, -0.35))
    bm2 = place(cone(0.075, 0.02, 0.2), hook_base + hook_dir.normalized() * 0.08, hook_dir)
    bm2.to_mesh(tmp := bpy.data.meshes.new("tmp"))
    bm.from_mesh(tmp)
    bpy.data.meshes.remove(tmp)
    bm2.free()
    md = obj_from_bm(f"Mandible_{'L' if side > 0 else 'R'}", bm, "Body", head_grp)
    outline(md)

# --- legs: 6 chunky tapered stubs, splayed out (front pair forward, back pair backward) -----
legs = [(-0.5, 0.62, -0.3), (0.05, 0.7, 0.0), (0.58, 0.64, 0.25)]  # (y, x, forward lean)
for i, (ly, lx, lean) in enumerate(legs):
    for side in (1, -1):
        hip = Vector((lx * side, ly, BODY_Z - 0.12))
        foot = Vector((lx * side * 1.15, ly + lean * 0.3, 0.0))
        d = foot - hip
        bm = place(cone(LEG_R[0], LEG_R[1], d.length, 6), hip + d / 2, d)
        jitter(bm, 0.012)
        leg = obj_from_bm(f"Leg{i}_{'L' if side > 0 else 'R'}", bm, "Body", legs_grp)
        outline(leg)

# --- ground: lowest point at Z = 0 ------------------------------------------------------
bpy.context.view_layer.update()
low = min((ob.matrix_world @ Vector(c)).z for ob in COL.objects if ob.type == "MESH" for c in ob.bound_box)
root.location.z -= low
_dg = bpy.context.evaluated_depsgraph_get()
tris = 0
for _ob in COL.all_objects:
    if _ob.type == "MESH":
        _me = _ob.evaluated_get(_dg).to_mesh()
        _me.calc_loop_triangles()
        tris += len(_me.loop_triangles)
        _ob.evaluated_get(_dg).to_mesh_clear()
print(f"{NAME}: {len([o for o in COL.objects if o.type == 'MESH'])} meshes, {tris} tris incl. outline (budget 1500)")


# --- studio (template Step 5): grey floor, charcoal backdrop, key/rim/fill, Standard view ----
def studio():
    sc = bpy.context.scene
    name = NAME + "_Studio"
    col = bpy.data.collections.get(name)
    if col:
        for ob in list(col.all_objects):
            bpy.data.objects.remove(ob, do_unlink=True)
    else:
        col = bpy.data.collections.new(name)
        sc.collection.children.link(col)

    def mat(n, hexc):
        m = bpy.data.materials.get(n) or bpy.data.materials.new(n)
        m.use_nodes = True
        b = next(x for x in m.node_tree.nodes if x.type == "BSDF_PRINCIPLED")
        b.inputs["Base Color"].default_value = hex_rgba(hexc)
        b.inputs["Roughness"].default_value = 0.9
        return m

    bm = bmesh.new()
    bmesh.ops.create_grid(bm, x_segments=1, y_segments=1, size=12)
    floor = obj_from_bm_in(col, "Studio_Floor", bm, mat("Studio_Grey", "#7A7D80"))
    bm = bmesh.new()
    bmesh.ops.create_grid(bm, x_segments=1, y_segments=1, size=12)
    bmesh.ops.rotate(bm, verts=bm.verts, cent=(0, 0, 0), matrix=Matrix.Rotation(math.radians(90), 3, "X"))
    bmesh.ops.translate(bm, vec=Vector((0, 6, 6)), verts=bm.verts)
    obj_from_bm_in(col, "Studio_Backdrop", bm, mat("Studio_Charcoal", "#2B2D31"))
    for nm, kind, energy, loc, color in [
        ("Studio_Key", "AREA", 800, (1.5, -3.5, 5.5), (1, 0.97, 0.92)),
        ("Studio_Rim", "AREA", 300, (-2.5, 4.0, 3.5), (0.75, 0.85, 1.0)),
        ("Studio_Fill", "AREA", 250, (-4.0, -2.5, 2.0), (1, 1, 1)),
    ]:
        ld = bpy.data.lights.new(nm, kind)
        ld.energy = energy
        ld.color = color
        ld.size = 3
        lo = bpy.data.objects.new(nm, ld)
        col.objects.link(lo)
        lo.location = loc
        lo.rotation_euler = (Vector((0, 0, 1.0)) - Vector(loc)).to_track_quat("-Z", "Y").to_euler()
    cam_d = bpy.data.cameras.new("Studio_Cam")
    cam_d.lens = 60
    cam = bpy.data.objects.new("Studio_Cam", cam_d)
    col.objects.link(cam)
    cam.location = (0, -9.5, 3.0)  # the reference's front view, slightly above
    cam.rotation_euler = (Vector((0, 0, 0.85)) - cam.location).to_track_quat("-Z", "Y").to_euler()
    sc.camera = cam
    sc.view_settings.view_transform = "Standard"
    # soft ambient so dark body colours still read as their hex codes
    w = sc.world or bpy.data.worlds.new("World")
    sc.world = w
    w.use_nodes = True
    bg = next(n for n in w.node_tree.nodes if n.type == "BACKGROUND")
    bg.inputs[0].default_value = (0.35, 0.37, 0.42, 1)
    bg.inputs[1].default_value = 1.0
    for eng in ("BLENDER_EEVEE_NEXT", "BLENDER_EEVEE"):
        try:
            sc.render.engine = eng
            break
        except TypeError:
            pass
    sc.render.resolution_x, sc.render.resolution_y = 1280, 720
    floor.is_shadow_catcher = False


def obj_from_bm_in(col, name, bm, mat):
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    ob = bpy.data.objects.new(name, me)
    col.objects.link(ob)
    ob.data.materials.append(mat)
    return ob


studio()
