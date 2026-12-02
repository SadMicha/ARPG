"""PRP_GW_*: the Glimmerwood prop kit (06 §3.3: <= 500 tris per prop, one biome palette, no outline).

Re-runnable Blender build. Run inside Blender:
    exec(open(r"<repo>/scripts/models/glimmerwood_kit.py", encoding="utf-8").read())
Builds every prop into the "KIT_Glimmerwood" collection, lined up for review, plus the studio.
Props are authored at their typical in-game size in studs (1 BU = 1 stud), standing on Z = 0,
centred on the origin of their own object; the game scales them to each placement.

Main props replace the code-built ones (tree, mushroom, rock, log, stump, bush, crystal rock);
the scatter pieces (grass, fern, flowers, pebbles, mini mushrooms) fill the empty floors.
"""

import math
import random

import bmesh
import bpy
from mathutils import Matrix, Vector

KIT = "KIT_Glimmerwood"
SEED = 11

COLORS = {
    "Leaf": "#1E8C5A",  # Palette.Glimmerwood.Dominant
    "LeafDark": "#17734A",
    "LeafLight": "#2FA36C",
    "Bark": "#5A4632",
    "BarkDark": "#46372A",
    "Stem": "#E9DFC8",  # mushroom stems, log/stump rings
    "Cap": "#C9A9E8",  # Palette.Glimmerwood.MushroomCap
    "CapDark": "#B08FD6",
    "Gold": "#E8B84A",  # Palette.Glimmerwood.Accent (lantern glow parts)
    "Stone": "#8FA3A8",
    "StoneDark": "#6A7F86",
    "Moss": "#7DB88A",  # Palette.Glimmerwood.Ground
    "MossDark": "#679E75",
    "Crystal": "#DDEBFF",  # Palette.PrismCrystal
}


def hex_lin(h):
    h = h.lstrip("#")
    srgb = [int(h[i : i + 2], 16) / 255 for i in (0, 2, 4)]
    return [c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4 for c in srgb]


def material(name):
    full = f"GWK_{name}"
    m = bpy.data.materials.get(full) or bpy.data.materials.new(full)
    m.use_nodes = True
    b = next(n for n in m.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    b.inputs["Base Color"].default_value = (*hex_lin(COLORS[name]), 1)
    b.inputs["Roughness"].default_value = 0.8
    m.diffuse_color = (*hex_lin(COLORS[name]), 1)
    return m


MATS = {k: material(k) for k in COLORS}
MAT_INDEX = {k: i for i, k in enumerate(COLORS)}


def reset():
    col = bpy.data.collections.get(KIT)
    if col:
        for ob in list(col.all_objects):
            bpy.data.objects.remove(ob, do_unlink=True)
    else:
        col = bpy.data.collections.new(KIT)
        bpy.context.scene.collection.children.link(col)
    return col


COL = reset()
RNG = random.Random(SEED)


# --- primitives into a shared bmesh ---------------------------------------------------------
class Prop:
    def __init__(self, name):
        self.name = name
        self.bm = bmesh.new()

    def add(self, src, mat):
        """Merge bmesh `src` into this prop with material `mat` (free src)."""
        me = bpy.data.meshes.new("tmp")
        src.to_mesh(me)
        src.free()
        first = len(self.bm.faces)
        self.bm.from_mesh(me)
        bpy.data.meshes.remove(me)
        self.bm.faces.ensure_lookup_table()
        for f in self.bm.faces[first:]:
            f.material_index = MAT_INDEX[mat]
        return self.bm.faces[first:]

    def paint(self, faces, mat, test):
        for f in faces:
            if test(f):
                f.material_index = MAT_INDEX[mat]

    def finish(self, x_offset):
        me = bpy.data.meshes.new(self.name)
        self.bm.to_mesh(me)
        self.bm.free()
        for k in COLORS:
            me.materials.append(MATS[k])
        for p in me.polygons:
            p.use_smooth = False
        ob = bpy.data.objects.new(self.name, me)
        COL.objects.link(ob)
        ob.location.x = x_offset
        me.calc_loop_triangles()
        return ob, len(me.loop_triangles)


def ico(size, center, subdiv=1, jitter=0.0):
    bm = bmesh.new()
    bmesh.ops.create_icosphere(bm, subdivisions=subdiv, radius=0.5)
    for v in bm.verts:
        v.co = Vector((v.co.x * size[0], v.co.y * size[1], v.co.z * size[2]))
        if jitter:
            v.co += Vector((RNG.uniform(-1, 1), RNG.uniform(-1, 1), RNG.uniform(-1, 1))) * jitter
        v.co += Vector(center)
    return bm


def cone(r1, r2, depth, sides=8, caps=True):
    bm = bmesh.new()
    bmesh.ops.create_cone(bm, cap_ends=caps, segments=sides, radius1=r1, radius2=r2, depth=depth)
    return bm


def place(bm, base, direction, roll=0.0):
    """Primitive's +Z axis along `direction`, its base (z = -depth/2) at `base`."""
    d = Vector(direction).normalized()
    zs = [v.co.z for v in bm.verts]
    half = (max(zs) - min(zs)) / 2
    rot = Vector((0, 0, 1)).rotation_difference(d).to_matrix().to_4x4() @ Matrix.Rotation(roll, 4, "Z")
    bmesh.ops.transform(bm, matrix=Matrix.Translation(Vector(base) + d * half) @ rot, verts=bm.verts)
    return bm


def jitter(bm, amount):
    for v in bm.verts:
        v.co += Vector((RNG.uniform(-1, 1), RNG.uniform(-1, 1), RNG.uniform(-1, 0.3))) * amount
    return bm


def up(f, k=0.55):
    return f.normal.z > k


# --- props ----------------------------------------------------------------------------------
def tree_round(name, h=14.0, lantern=False):
    p = Prop(name)
    trunk_h = h * 0.5
    p.add(place(jitter(cone(1.0, 0.62, trunk_h, 8), 0.06), (0, 0, 0), (0.05, 0.03, 1)), "Bark")
    for i in range(4):  # flared roots
        a = i / 4 * math.tau + 0.4
        p.add(place(cone(0.5, 0.05, 1.8, 5, caps=False), (math.cos(a) * 0.55, math.sin(a) * 0.55, 0.55), (math.cos(a), math.sin(a), -0.35)), "BarkDark")
    blobs = [((7.0, 7.0, 4.8), (0.0, 0.0, trunk_h + 1.2), "Leaf"), ((5.6, 5.4, 4.2), (0.8, -0.5, trunk_h + 3.6), "LeafLight"), ((4.6, 4.6, 3.6), (-0.9, 0.6, trunk_h + 5.2), "Leaf"), ((4.2, 4.0, 3.2), (-1.6, -1.2, trunk_h + 1.6), "LeafDark")]
    for size, c, mat in blobs[: 3 if lantern else 4]:  # the lanterns fill the 4th blob's spot (tri budget)
        faces = p.add(ico(size, c, 2, 0.32), mat)
        p.paint(faces, "LeafDark", lambda f: f.normal.z < -0.45)  # shaded undersides
    if lantern:
        # glowing seed-pod lanterns hanging under the canopy (the "glowing forest" read, 04 §2)
        for i in range(4):
            a = i / 4 * math.tau + 0.6
            r = 2.4 + (i % 2) * 0.6
            x, y = math.cos(a) * r, math.sin(a) * r
            z = trunk_h - 0.6 - (i % 2) * 0.5
            p.add(ico((1.05, 1.05, 1.4), (x, y, z), 0), "Gold")
            p.add(place(cone(0.42, 0.2, 0.25, 6), (x, y, z + 0.6), (0, 0, 1)), "BarkDark")
            p.add(place(cone(0.05, 0.05, trunk_h + 1.2 - (z + 0.8), 4, caps=False), (x, y, z + 0.8), (0, 0, 1)), "BarkDark")
    return p


def tree_tall(name, h=16.0):
    p = Prop(name)
    p.add(place(cone(0.75, 0.45, h * 0.35, 7), (0, 0, 0), (0, 0, 1)), "Bark")
    tiers = [(3.6, 5.5, 0.22, "LeafDark"), (3.0, 5.0, 0.42, "Leaf"), (2.3, 4.4, 0.6, "LeafLight"), (1.4, 3.6, 0.76, "Leaf")]
    for r, depth, at, mat in tiers:
        faces = p.add(jitter(place(cone(r, 0.0, depth, 7, caps=True), (0, 0, h * at), (0, 0, 1), RNG.uniform(0, 1)), 0.12), mat)
        p.paint(faces, "LeafDark", lambda f: f.normal.z < -0.5)
    return p


def mushroom(name, h=5.0, cap_w=4.2):
    """Lantern mushroom: cream stem, lilac cap with cream spots, a gold gill ring under the cap."""
    p = Prop(name)
    stem_h = h * 0.72
    p.add(place(jitter(cone(0.55, 0.42, stem_h, 8), 0.04), (0, 0, 0), (0.06, 0, 1)), "Stem")
    cap = ico((cap_w, cap_w, cap_w * 0.62), (0.2, 0, stem_h + cap_w * 0.12), 2, 0.05)
    # flatten the bottom of the cap into a skirt
    for v in cap.verts:
        floor = stem_h + cap_w * 0.02
        if v.co.z < floor:
            v.co.z = floor
    p.add(cap, "Cap")
    p.add(place(cone(cap_w * 0.4, cap_w * 0.4, 0.18, 10), (0.2, 0, stem_h - 0.12), (0, 0, 1)), "Gold")
    for i in range(5):
        a = i * 1.9
        r = cap_w * (0.18 + 0.12 * (i % 2))
        x, y = 0.2 + math.cos(a) * r, math.sin(a) * r
        z = stem_h + cap_w * 0.12 + math.sqrt(max(0.0, 1 - (r / (cap_w / 2)) ** 2)) * cap_w * 0.3
        p.add(place(cone(cap_w * 0.07, cap_w * 0.05, 0.12, 6), (x, y, z - 0.05), (math.cos(a) * 0.4, math.sin(a) * 0.4, 1)), "Stem")
    return p


def mini_mushrooms(name):
    p = Prop(name)
    for i, (x, y, h, w) in enumerate([(0, 0, 1.1, 0.9), (0.7, 0.35, 0.75, 0.6), (-0.5, 0.55, 0.55, 0.45)]):
        p.add(place(cone(0.14, 0.11, h, 6), (x, y, 0), (0.05 * (i - 1), 0, 1)), "Stem")
        cap = ico((w, w, w * 0.55), (x, y, h), 1)
        for v in cap.verts:
            v.co.z = max(v.co.z, h - w * 0.05)
        p.add(cap, "Cap" if i != 1 else "Gold")
    return p


def rock(name, size=(4.0, 3.4, 2.6), seed=0):
    p = Prop(name)
    RNG.seed(SEED + seed)
    core = ico(size, (0, 0, size[2] * 0.42), 2, 0.22)
    for v in core.verts:  # flatten the underside so it sits on the ground
        v.co.z = max(v.co.z, 0.0)
    faces = p.add(core, "Stone")
    p.paint(faces, "StoneDark", lambda f: f.normal.z < -0.1 or f.normal.x > 0.6)
    p.paint(faces, "Moss", lambda f: f.normal.z > 0.72)
    side = ico((size[0] * 0.5, size[1] * 0.45, size[2] * 0.55), (size[0] * 0.38, -size[1] * 0.2, size[2] * 0.22), 1, 0.15)
    p.add(side, "StoneDark")
    return p


def log(name, length=7.0, d=1.8):
    p = Prop(name)
    body = place(jitter(cone(d / 2, d / 2 * 0.9, length, 8), 0.05), (-length / 2, 0, d / 2), (1, 0, 0))
    faces = p.add(body, "Bark")
    p.paint(faces, "Stem", lambda f: abs(f.normal.x) > 0.85)  # cut ends show the pale wood
    p.paint(faces, "Moss", lambda f: f.normal.z > 0.8)
    for i, (x, w) in enumerate([(-0.8, 0.8), (-0.2, 0.55), (0.5, 0.65)]):
        z = d - 0.05
        p.add(place(cone(0.1, 0.08, 0.35, 5), (x, 0.15, z), (0, 0, 1)), "Stem")
        cap = ico((w, w, w * 0.5), (x, 0.15, z + 0.35), 1)
        p.add(cap, "Cap")
    return p


def stump(name, d=3.0, h=1.8):
    p = Prop(name)
    faces = p.add(jitter(place(cone(d / 2, d / 2 * 0.85, h, 9), (0, 0, 0), (0, 0, 1)), 0.05), "Bark")
    p.paint(faces, "Stem", lambda f: f.normal.z > 0.9)
    for i in range(4):
        a = i / 4 * math.tau + 0.3
        p.add(place(cone(0.45, 0.04, 1.6, 5, caps=False), (math.cos(a) * d * 0.38, math.sin(a) * d * 0.38, 0.45), (math.cos(a), math.sin(a), -0.4)), "BarkDark")
    p.add(place(cone(0.08, 0.06, 0.4, 5), (d * 0.3, 0.2, h), (0, 0, 1)), "Stem")
    p.add(ico((0.7, 0.7, 0.35), (d * 0.3, 0.2, h + 0.42), 1), "Gold")
    return p


def bush(name, size=3.4):
    p = Prop(name)
    for (sx, sy, sz), c, mat in [((size, size * 0.9, size * 0.7), (0, 0, size * 0.34), "Leaf"), ((size * 0.75, size * 0.7, size * 0.6), (size * 0.35, size * 0.2, size * 0.45), "LeafLight"), ((size * 0.7, size * 0.65, size * 0.5), (-size * 0.35, -size * 0.15, size * 0.28), "LeafDark")]:
        faces = p.add(ico((sx, sy, sz), c, 2, 0.1), mat)
        p.paint(faces, "LeafDark", lambda f: f.normal.z < -0.4)
    for i in range(5):
        a = i * 1.3
        p.add(ico((0.28, 0.28, 0.2), (math.cos(a) * size * 0.32, math.sin(a) * size * 0.3, size * 0.62 - (i % 2) * 0.15), 0), "Gold" if i % 2 else "Cap")
    return p


def fern(name, n=7, length=1.6):
    p = Prop(name)
    for i in range(n):
        a = i / n * math.tau + RNG.uniform(-0.2, 0.2)
        lean = RNG.uniform(0.45, 0.75)
        d = Vector((math.cos(a) * lean, math.sin(a) * lean, 1 - lean * 0.5)).normalized()
        bm = bmesh.new()
        w = 0.32
        verts = [bm.verts.new(c) for c in ((0, 0, 0), (w, length * 0.45, 0.05), (0, length, 0), (-w, length * 0.45, 0.05))]
        bm.faces.new(verts)
        bm.faces.new(list(reversed([bm.verts.new(v.co + Vector((0, 0, -0.02))) for v in verts])))
        rot = Vector((0, 1, 0)).rotation_difference(d).to_matrix().to_4x4()
        bmesh.ops.transform(bm, matrix=rot, verts=bm.verts)
        p.add(bm, "LeafLight" if i % 2 else "Leaf")
    return p


def grass(name, n=6, h=0.9):
    p = Prop(name)
    for i in range(n):
        a = i / n * math.tau + RNG.uniform(0, 0.6)
        r = RNG.uniform(0.05, 0.3)
        base = Vector((math.cos(a) * r, math.sin(a) * r, 0))
        tip = base + Vector((math.cos(a) * 0.3, math.sin(a) * 0.3, h * RNG.uniform(0.7, 1.1)))
        bm = bmesh.new()
        side = Vector((-math.sin(a), math.cos(a), 0)) * 0.09
        v = [bm.verts.new(c) for c in (base - side, base + side, tip)]
        bm.faces.new(v)
        bm.faces.new([bm.verts.new(x.co) for x in reversed(v)])
        p.add(bm, "MossDark" if i % 3 == 0 else "LeafLight")
    return p


def flowers(name):
    p = Prop(name)
    for i in range(4):
        a = i * 1.7
        x, y = math.cos(a) * 0.35, math.sin(a) * 0.35
        h = RNG.uniform(0.6, 1.0)
        p.add(place(cone(0.04, 0.03, h, 4, caps=False), (x, y, 0), (0.1 * math.cos(a), 0.1 * math.sin(a), 1)), "Leaf")
        p.add(ico((0.32, 0.32, 0.16), (x + 0.1 * math.cos(a) * h, y + 0.1 * math.sin(a) * h, h), 0), "Gold" if i % 2 else "Cap")
    return p


def pebbles(name):
    p = Prop(name)
    for (x, y, s) in ((0, 0, 0.7), (0.6, 0.3, 0.45), (-0.4, 0.5, 0.35)):
        faces = p.add(ico((s, s * 0.85, s * 0.6), (x, y, s * 0.22), 0, 0.06), "Stone")
        p.paint(faces, "StoneDark", lambda f: f.normal.z < 0.2)
    return p


def crystal_rock(name, s=5.0):
    p = Prop(name)
    RNG.seed(SEED + 99)
    base = ico((s, s * 0.9, 2.2), (0, 0, 0.9), 2, 0.18)
    for v in base.verts:
        v.co.z = max(v.co.z, 0.0)
    faces = p.add(base, "StoneDark")
    p.paint(faces, "Stone", lambda f: f.normal.z > 0.6)
    for i, (x, y, h, lean) in enumerate(((-1.1, 0.3, 2.6, -0.25), (0.1, -0.2, 3.4, 0.05), (1.2, 0.5, 2.3, 0.3))):
        c = place(cone(0.55, 0.0, h, 6), (x, y, 1.2), (lean, 0.1 * (i - 1), 1), i * 0.7)
        p.add(c, "Crystal")
    return p


BUILD = [
    lambda: tree_round("PRP_GW_TreeRound"),
    lambda: tree_round("PRP_GW_TreeLantern", 13.0, lantern=True),
    lambda: tree_tall("PRP_GW_TreeTall"),
    lambda: mushroom("PRP_GW_Mushroom"),
    lambda: mini_mushrooms("PRP_GW_MiniMushrooms"),
    lambda: rock("PRP_GW_Rock1", (4.0, 3.4, 2.6), 1),
    lambda: rock("PRP_GW_Rock2", (5.2, 3.0, 1.6), 2),
    lambda: rock("PRP_GW_Rock3", (2.8, 2.6, 3.4), 3),
    lambda: log("PRP_GW_Log"),
    lambda: stump("PRP_GW_Stump"),
    lambda: bush("PRP_GW_Bush"),
    lambda: crystal_rock("PRP_GW_CrystalRock"),
    lambda: fern("PRP_GW_Fern"),
    lambda: grass("PRP_GW_Grass"),
    lambda: flowers("PRP_GW_Flowers"),
    lambda: pebbles("PRP_GW_Pebbles"),
]

x = 0.0
report = []
prev_w = 0.0
for make in BUILD:
    prop = make()
    ob, tris = prop.finish(0)
    bpy.context.view_layer.update()
    xs = [(ob.matrix_world @ Vector(c)).x for c in ob.bound_box]
    w = max(xs) - min(xs)
    x += prev_w / 2 + w / 2 + 1.5
    ob.location.x = x - (max(xs) + min(xs)) / 2
    prev_w = w
    report.append(f"{ob.name}: {tris} tris")
print("\n".join(report))
print("over 500:", [r for r in report if int(r.split(": ")[1].split()[0]) > 500])
