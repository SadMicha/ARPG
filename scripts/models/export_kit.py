"""Roblox export for a prop kit built by scripts/models/<biome>_kit.py (06 §3.3, §4, §9).

Run in Blender after the kit build (same session):
    KIT = "KIT_Glimmerwood"; REPO = r"<repo>"
    exec(open(r"<repo>/scripts/models/export_kit.py", encoding="utf-8").read())

Every prop stays its own mesh (one MeshPart each in Roblox, found by name). All of them share one
palette texture (one 8x8 swatch per colour, UVs collapsed onto the swatches), so the whole biome
is one image. No rig, no outline (props have none). FBX in studs + the palette PNG go to
assets/models/<KIT>.fbx. The editable kit collection is left untouched.
"""

import os

import bmesh
import bpy

KIT = globals().get("KIT", "KIT_Glimmerwood")
REPO = globals().get("REPO", r"D:\workspace\Roblox\ARPG")
OUT_DIR = os.path.join(REPO, "assets", "models")
SWATCH = 8
COLS = 8


def to_srgb(c):
    c = max(0.0, min(1.0, c))
    return c * 12.92 if c <= 0.0031308 else 1.055 * c ** (1 / 2.4) - 0.055


col = bpy.data.collections[KIT]
props = sorted((o for o in col.objects if o.type == "MESH"), key=lambda o: o.location.x)

# --- palette -------------------------------------------------------------------------------
mats = []
for o in props:
    for m in o.data.materials:
        if m and m not in mats:
            mats.append(m)
rows = (len(mats) + COLS - 1) // COLS
W, H = COLS * SWATCH, rows * SWATCH
name = f"{KIT}_Palette"
if bpy.data.images.get(name):
    bpy.data.images.remove(bpy.data.images[name])
img = bpy.data.images.new(name, W, H, alpha=False)
px = [0.0] * (W * H * 4)
uv_of = {}
for i, m in enumerate(mats):
    b = next((n for n in m.node_tree.nodes if n.type == "BSDF_PRINCIPLED"), None)
    c = b.inputs["Base Color"].default_value if b else m.diffuse_color
    cx, cy = (i % COLS) * SWATCH, (i // COLS) * SWATCH
    for y in range(cy, cy + SWATCH):
        for x in range(cx, cx + SWATCH):
            k = (y * W + x) * 4
            px[k : k + 4] = [to_srgb(c[0]), to_srgb(c[1]), to_srgb(c[2]), 1.0]
    uv_of[m.name] = ((cx + SWATCH / 2) / W, (cy + SWATCH / 2) / H)
img.pixels = px
os.makedirs(OUT_DIR, exist_ok=True)
img.filepath_raw = os.path.join(OUT_DIR, f"{name}.png")
img.file_format = "PNG"
img.save()

pal = bpy.data.materials.get(name) or bpy.data.materials.new(name)
pal.use_nodes = True
nt = pal.node_tree
bsdf = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")
tex = next((n for n in nt.nodes if n.type == "TEX_IMAGE"), None) or nt.nodes.new("ShaderNodeTexImage")
tex.image = img
tex.interpolation = "Closest"
nt.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])
bsdf.inputs["Roughness"].default_value = 0.8

# --- export copies ---------------------------------------------------------------------------
exp_name = f"{KIT}_Export"
exp_col = bpy.data.collections.get(exp_name)
if exp_col:
    for o in list(exp_col.objects):
        me = o.data
        bpy.data.objects.remove(o, do_unlink=True)
        if me and me.users == 0:
            bpy.data.meshes.remove(me)
else:
    exp_col = bpy.data.collections.new(exp_name)
    bpy.context.scene.collection.children.link(exp_col)

copies = []
for o in props:
    bm = bmesh.new()
    bm.from_mesh(o.data)
    uv = bm.loops.layers.uv.verify()
    for f in bm.faces:
        m = o.data.materials[f.material_index]
        u, v = uv_of[m.name]
        for loop in f.loops:
            loop[uv].uv = (u, v)
        f.material_index = 0
        f.smooth = False
    me = bpy.data.meshes.new(o.name)
    bm.to_mesh(me)
    bm.free()
    me.materials.append(pal)
    c = bpy.data.objects.new(o.name + "_exp", me)
    c.location = o.location
    exp_col.objects.link(c)
    copies.append(c)

for o in bpy.context.selected_objects:
    o.select_set(False)
for c in copies:
    c.select_set(True)
bpy.context.view_layer.objects.active = copies[0]
fbx = os.path.join(OUT_DIR, f"{KIT}.fbx")
bpy.ops.export_scene.fbx(
    filepath=fbx,
    use_selection=True,
    object_types={"MESH"},
    apply_scale_options="FBX_SCALE_UNITS",
    axis_forward="-Z",
    axis_up="Y",
    bake_anim=False,
    path_mode="COPY",
    embed_textures=True,
    mesh_smooth_type="FACE",
)
exp_col.hide_viewport = True
print(f"{KIT}: {len(copies)} props, palette {W}x{H} ({len(mats)} colours) -> {fbx} ({os.path.getsize(fbx)} bytes)")
