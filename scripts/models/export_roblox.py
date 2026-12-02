"""Rig + Roblox export for a model built by a scripts/models/<name>.py build script.

Run in Blender after the build script (same session):
    MODEL = "ENM_Swarmer_Glimmerwood"; RIG = "Swarmer"
    exec(open(r"<repo>/scripts/models/export_roblox.py").read())

What it does (owner template "ROBLOX-READY EXPORT" + 06 §3.2/§9):
  1. Rig: an armature "<MODEL>_Rig" with the shared archetype skeleton (RIGS below, <= 12 bones).
  2. One skinned export mesh: every part of the collection with modifiers applied (the outline
     hull stays in the same mesh; Roblox meshes are single-sided, so the inverted hull works),
     each part rigidly weighted to its bone.
  3. Colours: a palette atlas (one 8x8 px swatch per material, 06 §9 "palette-atlas UVs")
     instead of a bake, so every flat colour stays exact.
  4. FBX (+ the palette PNG next to it) into assets/models/. Units: 1 Blender unit = 1 stud
     (the template's Studio import keeps Scale Unit = Studs).
The editable build in the collection is left untouched; the rig/export objects are rebuilt.
"""

import os

import bmesh
import bpy
from mathutils import Vector

MODEL = globals().get("MODEL", "ENM_Swarmer_Glimmerwood")
RIG = globals().get("RIG", "Swarmer")
REPO = globals().get("REPO", r"D:\workspace\Roblox\ARPG")
OUT_DIR = os.path.join(REPO, "assets", "models")
SWATCH = 8  # px per palette swatch
COLS = 8  # swatches per row

# Shared archetype skeletons. Each bone: (name, parent, head(x,y,z), tail(x,y,z)).
# Positions are filled per model from its parts (see bones_for), names stay fixed per archetype
# so every biome skin reuses the same animations.
RIGS = {
    "Swarmer": ["Root", "Body", "Head", "Mandible_L", "Mandible_R", "Leg0_L", "Leg0_R", "Leg1_L", "Leg1_R", "Leg2_L", "Leg2_R"],
}


def bone_for_part(name):
    """Which bone a build part follows (rigid weights)."""
    for prefix in ("Leg0_", "Leg1_", "Leg2_", "Mandible_"):
        if name.startswith(prefix):
            return name.split(".")[0]
    if name.startswith(("Eye", "EyeShine")):
        return "Head"
    return "Body"


def to_srgb(c):
    """Material colours are linear; a byte image's pixel buffer is sRGB."""
    c = max(0.0, min(1.0, c))
    return c * 12.92 if c <= 0.0031308 else 1.055 * c ** (1 / 2.4) - 0.055


def world_verts(ob):
    return [ob.matrix_world @ v.co for v in ob.data.vertices]


def bounds(points):
    xs, ys, zs = zip(*[(p.x, p.y, p.z) for p in points])
    return Vector((min(xs), min(ys), min(zs))), Vector((max(xs), max(ys), max(zs)))


col = bpy.data.collections[MODEL]
parts = [o for o in col.all_objects if o.type == "MESH"]
assert parts, f"no meshes in collection {MODEL}"

# --- clean previous rig/export ----------------------------------------------------------
for n in (f"{MODEL}_Rig", f"{MODEL}_Export"):
    old = bpy.data.objects.get(n)
    if old:
        bpy.data.objects.remove(old, do_unlink=True)
    for store in (bpy.data.armatures, bpy.data.meshes):
        for d in [d for d in store if d.name == n or d.name.startswith(n + ".")]:
            if d.users == 0:
                store.remove(d)
exp_col = bpy.data.collections.get(f"{MODEL}_Export") or bpy.data.collections.new(f"{MODEL}_Export")
if exp_col.name not in bpy.context.scene.collection.children:
    bpy.context.scene.collection.children.link(exp_col)

# --- bone positions from the parts ----------------------------------------------------------
part_pts = {}
for o in parts:
    part_pts.setdefault(bone_for_part(o.name), []).extend(world_verts(o))
lo, hi = bounds([p for pts in part_pts.values() for p in pts])
body_lo, body_hi = bounds(part_pts["Body"])
body_c = (body_lo + body_hi) / 2
bone_pos = {
    "Root": (Vector((0, 0, 0)), Vector((0, 0, 0.4))),
    "Body": (Vector((0, body_c.y, body_lo.z + 0.25)), Vector((0, body_c.y, body_c.z + 0.3))),
}
head_lo, head_hi = bounds(part_pts["Head"])
bone_pos["Head"] = (Vector((0, head_hi.y + 0.1, (head_lo.z + head_hi.z) / 2)), Vector((0, head_lo.y - 0.1, (head_lo.z + head_hi.z) / 2)))
for name, pts in part_pts.items():
    if name.startswith("Leg"):
        top = max(pts, key=lambda p: p.z)
        bottom_z = min(p.z for p in pts)
        foot = sum((p for p in pts if p.z < bottom_z + 0.05), Vector()) / max(1, len([p for p in pts if p.z < bottom_z + 0.05]))
        bone_pos[name] = (top, foot)
    elif name.startswith("Mandible"):
        b_lo, b_hi = bounds(pts)
        root = Vector(((b_lo.x + b_hi.x) / 2, b_hi.y, (b_lo.z + b_hi.z) / 2))
        tip = Vector(((b_lo.x + b_hi.x) / 2, b_lo.y, b_lo.z))
        bone_pos[name] = (root, tip)
parent_of = {"Root": None, "Body": "Root", "Head": "Body"}
for n in RIGS[RIG]:
    parent_of.setdefault(n, "Head" if n.startswith("Mandible") else "Body")

# --- armature -----------------------------------------------------------------------------
arm_data = bpy.data.armatures.new(f"{MODEL}_Rig")
rig = bpy.data.objects.new(f"{MODEL}_Rig", arm_data)
exp_col.objects.link(rig)
bpy.context.view_layer.objects.active = rig
for o in bpy.context.selected_objects:
    o.select_set(False)
rig.select_set(True)
bpy.ops.object.mode_set(mode="EDIT")
eb = arm_data.edit_bones
for n in RIGS[RIG]:
    h, t = bone_pos[n]
    b = eb.new(n)
    b.head, b.tail = h, t
    if (b.tail - b.head).length < 0.05:
        b.tail = b.head + Vector((0, 0, 0.2))
for n in RIGS[RIG]:
    if parent_of[n]:
        eb[n].parent = eb[parent_of[n]]
bpy.ops.object.mode_set(mode="OBJECT")

# --- palette atlas ------------------------------------------------------------------------
mats = []
for o in parts:
    for m in o.data.materials:
        if m and m not in mats:
            mats.append(m)
rows = (len(mats) + COLS - 1) // COLS
W, H = COLS * SWATCH, max(1, rows) * SWATCH
img_name = f"{MODEL}_Palette"
img = bpy.data.images.get(img_name)
if img:
    bpy.data.images.remove(img)
img = bpy.data.images.new(img_name, W, H, alpha=False)
px = [0.0] * (W * H * 4)
uv_of = {}
for i, m in enumerate(mats):
    bsdf = next((n for n in m.node_tree.nodes if n.type == "BSDF_PRINCIPLED"), None)
    c = list(bsdf.inputs["Base Color"].default_value) if bsdf else list(m.diffuse_color)
    cx, cy = (i % COLS) * SWATCH, (i // COLS) * SWATCH
    for y in range(cy, cy + SWATCH):
        for x in range(cx, cx + SWATCH):
            k = (y * W + x) * 4
            px[k : k + 4] = [to_srgb(c[0]), to_srgb(c[1]), to_srgb(c[2]), 1.0]
    uv_of[m.name] = ((cx + SWATCH / 2) / W, (cy + SWATCH / 2) / H)
img.pixels = px
img.filepath_raw = os.path.join(OUT_DIR, f"{MODEL}_Palette.png")
img.file_format = "PNG"
os.makedirs(OUT_DIR, exist_ok=True)
img.save()

pal = bpy.data.materials.get(f"{MODEL}_Palette") or bpy.data.materials.new(f"{MODEL}_Palette")
pal.use_nodes = True
nt = pal.node_tree
bsdf = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")
tex = next((n for n in nt.nodes if n.type == "TEX_IMAGE"), None) or nt.nodes.new("ShaderNodeTexImage")
tex.image = img
tex.interpolation = "Closest"
nt.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])
bsdf.inputs["Roughness"].default_value = 0.75
pal.use_backface_culling = True  # preview like Roblox: single-sided, so the outline hull works

# --- one skinned mesh ---------------------------------------------------------------------
dg = bpy.context.evaluated_depsgraph_get()
bm = bmesh.new()
uv_layer = bm.loops.layers.uv.new("UVMap")
deform = bm.verts.layers.deform.verify()
group_index = {n: i for i, n in enumerate(RIGS[RIG])}
for o in parts:
    ev = o.evaluated_get(dg)
    me = bpy.data.meshes.new_from_object(ev)
    me.transform(o.matrix_world)
    part_bm = bmesh.new()
    part_bm.from_mesh(me)
    part_uv = part_bm.loops.layers.uv.verify()
    for f in part_bm.faces:
        m = me.materials[f.material_index] if me.materials else None
        u, v = uv_of[m.name] if m else (0.5, 0.5)
        for loop in f.loops:
            loop[part_uv].uv = (u, v)
    gi = group_index[bone_for_part(o.name)]
    vmap = {}
    for v in part_bm.verts:
        nv = bm.verts.new(v.co)
        nv[deform][gi] = 1.0
        vmap[v] = nv
    for f in part_bm.faces:
        nf = bm.faces.new([vmap[v] for v in f.verts])
        nf.smooth = False
        for l_src, l_dst in zip(f.loops, nf.loops):
            l_dst[uv_layer].uv = l_src[part_uv].uv
    part_bm.free()
    bpy.data.meshes.remove(me)
emesh = bpy.data.meshes.new(f"{MODEL}_Export")
bm.to_mesh(emesh)
bm.free()
emesh.materials.append(pal)
exp = bpy.data.objects.new(f"{MODEL}_Export", emesh)
exp_col.objects.link(exp)
for n in RIGS[RIG]:
    exp.vertex_groups.new(name=n)
exp.parent = rig
mod = exp.modifiers.new("Armature", "ARMATURE")
mod.object = rig
emesh.calc_loop_triangles()
tris = len(emesh.loop_triangles)

# --- FBX ----------------------------------------------------------------------------------
for o in bpy.context.selected_objects:
    o.select_set(False)
rig.select_set(True)
exp.select_set(True)
bpy.context.view_layer.objects.active = rig
fbx = os.path.join(OUT_DIR, f"{MODEL}.fbx")
bpy.ops.export_scene.fbx(
    filepath=fbx,
    use_selection=True,
    object_types={"ARMATURE", "MESH"},
    apply_scale_options="FBX_SCALE_UNITS",
    axis_forward="-Z",
    axis_up="Y",
    add_leaf_bones=False,
    bake_anim=False,
    path_mode="COPY",
    embed_textures=True,
    mesh_smooth_type="FACE",
)
print(f"{MODEL}: rig {len(RIGS[RIG])} bones, export mesh {tris} tris, size {hi - lo}, palette {W}x{H} ({len(mats)} colours)")
print("FBX:", fbx, os.path.getsize(fbx), "bytes")
