"""Exports Tank Battle v0.3 hard-surface models + baked BVH ambient occlusion to
Sources/TankBattleApp/Resources/TankAssets.mesh.

Usage:
  /Applications/Blender.app/Contents/MacOS/Blender --background --python Blender/export_models.py

Format ("TNK1", little-endian):
  - magic: 4 bytes ("TNK1")
  - materialCount: u32
  - materialCount * 6 floats: (r, g, b, roughness, metallic, emissive)
  - meshCount: u32
  - meshCount * 2 u32: (vertexCount, indexCount)
  - all vertices: 32 bytes each (px, py, pz, nx, ny, nz as f32, matIdx as u32, ao as f32)
  - all indices: u32
Game axes: +X right, +Y up, +Z forward.
"""

import bpy, math, os, struct, sys
from mathutils import Vector
from mathutils.bvhtree import BVHTree

here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, here)
sys.dont_write_bytecode = True
import tank_models as tm

ORDER = [
    "hull", "turret", "barrel",
    "supertankHull", "supertankTurret",
    "missile", "saucer",
    "pyramid", "bunker", "monolith",
]

# Fibonacci hemisphere rays for crisp contact/cavity ambient occlusion.
RAYS, REACH = 24, 1.35
SPHERE = []
for i in range(RAYS):
    z = 1.0 - (2.0 * i + 1.0) / RAYS
    r = math.sqrt(max(0.0, 1.0 - z * z))
    a = i * math.pi * (3.0 - math.sqrt(5.0))
    SPHERE.append(Vector((r * math.cos(a), r * math.sin(a), z)))


def sky_ao(tree, p, n):
    start = p + n * 0.008
    seen = 0.0
    for s in SPHERE:
        d = n + s * 0.96
        if d.length < 1e-4:
            continue
        d.normalize()
        hit = tree.ray_cast(start, d, REACH)
        if hit[0] is None:
            seen += 1.0
        else:
            seen += (hit[3] / REACH) ** 0.75 * 0.55
    return max(0.18, min(1.0, seen / RAYS))


roots = tm.build_all()
bpy.context.view_layer.update()
deps = bpy.context.evaluated_depsgraph_get()

mat_list = list(tm.MATERIALS.keys())
mat_index = {m: i for i, m in enumerate(mat_list)}

vertices_bin = bytearray()
indices_bin = bytearray()
mesh_counts = []

for name in ORDER:
    root = bpy.data.objects[name]
    pts = []
    tris = []
    corner_records = []
    for part in sorted(root.children, key=lambda o: o.name):
        ev = part.evaluated_get(deps)
        me = ev.to_mesh()
        me.calc_loop_triangles()
        m = part.matrix_world
        nmat = m.to_3x3()
        base = len(pts)
        pts += [m @ v.co for v in me.vertices]
        tris += [tuple(base + i for i in t.vertices) for t in me.loop_triangles]
        slots = [s.material.name for s in part.material_slots]
        for t in me.loop_triangles:
            mname = slots[min(t.material_index, len(slots) - 1)]
            mi = mat_index[mname]
            is_glow = tm.MATERIALS[mname][5] > 0.0
            for l_idx in t.loops:
                vi = me.loops[l_idx].vertex_index
                n = (nmat @ Vector(me.corner_normals[l_idx].vector)).normalized()
                corner_records.append((base + vi, n, mi, is_glow))
        ev.to_mesh_clear()

    # Build BVH including subtle ground plane for tank roadwheel/skirt contact occlusion.
    use_ground = name in ("hull", "supertankHull", "pyramid", "bunker", "monolith")
    if use_ground:
        k = len(pts)
        ground = [Vector((-6, -6, -0.002)), Vector((6, -6, -0.002)), Vector((6, 6, -0.002)), Vector((-6, 6, -0.002))]
        tree = BVHTree.FromPolygons(pts + ground, tris + [(k, k + 1, k + 2), (k, k + 2, k + 3)])
    else:
        tree = BVHTree.FromPolygons(pts, tris)

    dedup = {}
    local_indices = []
    vcount = 0
    for vi, n, mi, is_glow in corner_records:
        key = (vi, round(n.x, 3), round(n.y, 3), round(n.z, 3), mi)
        idx = dedup.get(key)
        if idx is None:
            idx = vcount
            dedup[key] = idx
            vcount += 1
            p = pts[vi]
            ao = 1.0 if is_glow else sky_ao(tree, p, n)
            # Blender (x, y fwd, z up) -> Game (x right, y up, z fwd)
            vertices_bin += struct.pack("<6fIf", p.x, p.z, p.y, n.x, n.z, n.y, mi, ao)
        local_indices.append(idx)

    # Flip winding because swapping Y/Z is a handedness reflection (preserves outward CCW normals!).
    for i in range(0, len(local_indices), 3):
        a, b, c = local_indices[i], local_indices[i + 1], local_indices[i + 2]
        indices_bin += struct.pack("<3I", a, c, b)

    mesh_counts.append((vcount, len(local_indices)))
    print(f"Exported {name:16s}: {vcount:5d} verts, {len(local_indices)//3:5d} tris")

out_path = os.path.join(os.path.dirname(here), "Sources", "TankBattleApp", "Resources", "TankAssets.mesh")
os.makedirs(os.path.dirname(out_path), exist_ok=True)
with open(out_path, "wb") as f:
    f.write(b"TNK1")
    f.write(struct.pack("<I", len(mat_list)))
    for mname in mat_list:
        f.write(struct.pack("<6f", *tm.MATERIALS[mname]))
    f.write(struct.pack("<I", len(mesh_counts)))
    for vc, ic in mesh_counts:
        f.write(struct.pack("<2I", vc, ic))
    f.write(vertices_bin)
    f.write(indices_bin)

print(f"Wrote {out_path} ({os.path.getsize(out_path):,} bytes)")
