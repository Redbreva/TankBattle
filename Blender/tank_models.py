"""Procedural high-detail hard-surface Blender models for Tank Battle v0.3.

Game coordinates after export: +X right, +Y up, +Z forward.
In Blender during authoring: +X right, +Y forward, +Z up (mapped on export as (x, z, y)).
"""

import math
import bpy
import bmesh
from mathutils import Matrix, Vector

# Materials: name -> (r, g, b, roughness, metallic, emissive)
MATERIALS = {
    "armor_olive":    (0.28, 0.34, 0.23, 0.44, 0.58, 0.0),
    "armor_dark":     (0.16, 0.18, 0.17, 0.42, 0.72, 0.0),
    "armor_super":    (0.22, 0.15, 0.14, 0.36, 0.68, 0.0),
    "armor_stripe":   (0.76, 0.48, 0.16, 0.46, 0.25, 0.0),
    "steel_gun":      (0.19, 0.20, 0.22, 0.32, 0.86, 0.0),
    "track_rubber":   (0.11, 0.10, 0.10, 0.86, 0.15, 0.0),
    "wheel_hub":      (0.26, 0.27, 0.22, 0.52, 0.62, 0.0),
    "optic_amber":    (1.00, 0.62, 0.14, 0.12, 0.10, 2.2),
    "optic_red":      (1.00, 0.18, 0.10, 0.12, 0.10, 2.6),
    "saucer_hull":    (0.72, 0.76, 0.84, 0.22, 0.94, 0.0),
    "saucer_trim":    (0.26, 0.30, 0.38, 0.30, 0.88, 0.0),
    "saucer_glow":    (0.28, 0.88, 1.00, 0.10, 0.05, 3.0),
    "missile_body":   (0.68, 0.22, 0.16, 0.32, 0.72, 0.0),
    "missile_nose":   (0.92, 0.90, 0.86, 0.28, 0.20, 0.0),
    "stone_sand":     (0.50, 0.38, 0.27, 0.86, 0.02, 0.0),
    "stone_cap":      (0.36, 0.28, 0.21, 0.80, 0.04, 0.0),
    "concrete":       (0.43, 0.40, 0.37, 0.82, 0.05, 0.0),
    "concrete_dark":  (0.24, 0.23, 0.22, 0.84, 0.08, 0.0),
    "basalt":         (0.20, 0.19, 0.21, 0.74, 0.12, 0.0),
    "basalt_edge":    (0.29, 0.26, 0.25, 0.68, 0.15, 0.0),
}


def ensure_materials():
    for name, vals in MATERIALS.items():
        mat = bpy.data.materials.get(name)
        if mat is None:
            mat = bpy.data.materials.new(name)
        mat["pbr"] = list(vals)


def clear_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    ensure_materials()


def make_root(name):
    empty = bpy.data.objects.new(name, None)
    bpy.context.scene.collection.objects.link(empty)
    return empty


def finish_mesh(bm, name, parent, mat_name, bevel_width=0.0, bevel_segs=2, smooth=False):
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    if bevel_width > 0.0 and len(bm.edges) > 0:
        bmesh.ops.bevel(
            bm,
            geom=list(bm.edges),
            offset=bevel_width,
            segments=bevel_segs,
            profile=0.5,
            affect='EDGES',
            clamp_overlap=True,
        )
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    if smooth:
        for p in me.polygons:
            p.use_smooth = True
    obj = bpy.data.objects.new(name, me)
    obj.data.materials.append(bpy.data.materials[mat_name])
    bpy.context.scene.collection.objects.link(obj)
    obj.parent = parent
    return obj


def add_box(name, parent, center, size, mat_name, rot=(0.0, 0.0, 0.0), bevel=0.04, segs=1):
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0)
    sx, sy, sz = size
    m = Matrix.Translation(center) @ Matrix.Rotation(rot[2], 4, 'Z') @ Matrix.Rotation(rot[0], 4, 'X') @ Matrix.Rotation(rot[1], 4, 'Y') @ Matrix.Diagonal((sx, sy, sz, 1.0))
    bmesh.ops.transform(bm, matrix=m, verts=bm.verts)
    return finish_mesh(bm, name, parent, mat_name, bevel_width=bevel, bevel_segs=segs)


def add_cyl(name, parent, center, radius, depth, mat_name, axis='X', segs=18, bevel=0.02, smooth=True, r2=None):
    bm = bmesh.new()
    r_top = radius if r2 is None else r2
    bmesh.ops.create_cone(
        bm,
        cap_ends=True,
        cap_tris=False,
        segments=segs,
        radius1=radius,
        radius2=r_top,
        depth=depth,
    )
    rot_m = Matrix.Identity(4)
    if axis == 'X':
        rot_m = Matrix.Rotation(math.pi * 0.5, 4, 'Y')
    elif axis == 'Y':
        rot_m = Matrix.Rotation(math.pi * 0.5, 4, 'X')
    m = Matrix.Translation(center) @ rot_m
    bmesh.ops.transform(bm, matrix=m, verts=bm.verts)
    return finish_mesh(bm, name, parent, mat_name, bevel_width=bevel, bevel_segs=1, smooth=smooth)


def add_sloped_hull(name, parent, half_w, y_back, y_front, z_bot, z_top, nose_back, mat_name, bevel=0.05):
    bm = bmesh.new()
    # Bottom rectangle and narrower sloped top
    b0 = bm.verts.new((-half_w, y_back, z_bot))
    b1 = bm.verts.new(( half_w, y_back, z_bot))
    b2 = bm.verts.new(( half_w, y_front, z_bot))
    b3 = bm.verts.new((-half_w, y_front, z_bot))
    t0 = bm.verts.new((-half_w * 0.96, y_back + 0.15, z_top))
    t1 = bm.verts.new(( half_w * 0.96, y_back + 0.15, z_top))
    t2 = bm.verts.new(( half_w * 0.96, y_front - nose_back, z_top))
    t3 = bm.verts.new((-half_w * 0.96, y_front - nose_back, z_top))
    bm.faces.new((b0, b3, b2, b1))
    bm.faces.new((t0, t1, t2, t3))
    bm.faces.new((b0, b1, t1, t0))
    bm.faces.new((b1, b2, t2, t1))
    bm.faces.new((b2, b3, t3, t2))
    bm.faces.new((b3, b0, t0, t3))
    return finish_mesh(bm, name, parent, mat_name, bevel_width=bevel, bevel_segs=2)


def build_tank_hull(name="hull", super_tank=False):
    root = make_root(name)
    armor = "armor_super" if super_tank else "armor_olive"
    dark = "armor_dark"
    trim = "optic_red" if super_tank else "armor_stripe"
    hw = 1.38 if super_tank else 1.24
    track_x = 1.78 if super_tank else 1.62
    length_scale = 1.12 if super_tank else 1.0

    # Central tub with sloped glacis
    add_sloped_hull("tub", root, hw, -2.75 * length_scale, 2.75 * length_scale, 0.34, 1.22, 1.25, armor, bevel=0.06)
    # Lower front chin plate
    add_box("glacis_lip", root, (0, 2.55 * length_scale, 0.56), (hw * 1.92, 0.32, 0.24), dark, bevel=0.03)
    # Front reactive armor blocks across glacis
    for ix in (-0.78, 0.0, 0.78):
        add_box(f"era_{ix:.1f}", root, (ix, 1.98 * length_scale, 0.98), (0.68, 0.56, 0.16), dark, rot=(-0.55, 0, 0), bevel=0.025)
    # Raised engine deck with exhaust louvers
    add_box("engine_deck", root, (0, -1.78 * length_scale, 1.30), (hw * 1.82, 1.72 * length_scale, 0.24), armor, bevel=0.04)
    for k in range(5):
        yk = (-1.18 - k * 0.28) * length_scale
        add_box(f"louver_{k}", root, (0, yk, 1.43), (hw * 1.25, 0.12, 0.05), dark, bevel=0.01)
    # Rear exhaust shrouds
    for s in (-1, 1):
        add_box(f"exhaust_{s}", root, (s * (hw - 0.36), -2.70 * length_scale, 1.14), (0.48, 0.22, 0.28), dark, bevel=0.02)
        if super_tank:
            add_box(f"vent_glow_{s}", root, (s * (hw - 0.36), -2.81 * length_scale, 1.14), (0.34, 0.04, 0.16), "optic_red", bevel=0.0)
        # Headlights
        add_box(f"headlight_{s}", root, (s * (hw - 0.22), 2.52 * length_scale, 1.16), (0.18, 0.14, 0.14), "optic_amber", bevel=0.01)

    # Track belts, roadwheels, sprocket, idler, and armored side skirts
    for s in (-1, 1):
        tx = s * track_x
        add_box(f"track_top_{s}", root, (tx, 0.0, 0.92), (0.76, 5.15 * length_scale, 0.14), "track_rubber", bevel=0.02)
        add_box(f"track_bot_{s}", root, (tx, 0.0, 0.09), (0.76, 4.35 * length_scale, 0.14), "track_rubber", bevel=0.02)
        # Roadwheels
        for w_i in range(6):
            wy = (-1.75 + w_i * 0.70) * length_scale
            add_cyl(f"wheel_{s}_{w_i}", root, (tx, wy, 0.42), 0.33, 0.72, "track_rubber", axis='X', segs=16, bevel=0.015)
            add_cyl(f"hub_{s}_{w_i}", root, (tx + s * 0.37, wy, 0.42), 0.18, 0.08, "wheel_hub", axis='X', segs=12, bevel=0.01)
        # Raised drive sprocket & front idler
        add_cyl(f"sprocket_{s}", root, (tx, -2.32 * length_scale, 0.62), 0.34, 0.76, "wheel_hub", axis='X', segs=14, bevel=0.015)
        add_cyl(f"idler_{s}", root, (tx, 2.34 * length_scale, 0.64), 0.32, 0.76, "wheel_hub", axis='X', segs=14, bevel=0.015)
        # Segmented armored side skirt plates
        for p_i in range(4):
            py = (-1.65 + p_i * 1.12) * length_scale
            add_box(f"skirt_{s}_{p_i}", root, (tx + s * 0.34, py, 0.88), (0.16, 1.02 * length_scale, 0.44), armor, bevel=0.025)
        # Accent identification stripe along skirt
        add_box(f"stripe_{s}", root, (tx + s * 0.43, 0.55 * length_scale, 0.88), (0.03, 1.45, 0.14), trim, bevel=0.0)
        # Angled front fender
        add_box(f"fender_{s}", root, (tx, 2.58 * length_scale, 0.96), (0.82, 0.58, 0.10), dark, rot=(-0.38, 0, 0), bevel=0.02)

    return root


def build_tank_turret(name="turret", super_tank=False):
    root = make_root(name)
    armor = "armor_super" if super_tank else "armor_olive"
    dark = "armor_dark"
    optic = "optic_red" if super_tank else "optic_amber"
    tw = 1.46 if super_tank else 1.24

    # Turret ring collar
    add_cyl("ring", root, (0, -0.15, 1.32), 1.05, 0.24, dark, axis='Z', segs=20, bevel=0.02)
    # Main turret core + aggressive sloped cheeks
    add_sloped_hull("core", root, tw, -1.65, 1.38, 1.36, 2.10, 0.48, armor, bevel=0.06)
    for s in (-1, 1):
        add_box(f"cheek_{s}", root, (s * (tw * 0.72), 1.18, 1.70), (0.68, 0.72, 0.54), armor, rot=(0, 0, s * -0.44), bevel=0.04)
        # Smoke grenade launcher pods
        add_cyl(f"smoke_{s}", root, (s * (tw + 0.08), 0.72, 1.78), 0.13, 0.48, dark, axis='Y', segs=10, bevel=0.01)
        # Bustle armor rack rails
        add_box(f"rack_{s}", root, (s * 0.98, -1.85, 1.76), (0.08, 0.65, 0.34), dark, bevel=0.01)
    add_box("rack_back", root, (0, -2.14, 1.76), (2.02, 0.08, 0.34), dark, bevel=0.01)

    # Gun mantlet block
    add_box("mantlet", root, (0, 1.44, 1.74), (0.98, 0.52, 0.48), dark, bevel=0.04)
    # Commander cupola + hatch + glowing periscope
    add_cyl("cupola", root, (-0.45, -0.35, 2.22), 0.40, 0.24, dark, axis='Z', segs=16, bevel=0.02)
    add_cyl("hatch", root, (0.48, -0.42, 2.16), 0.34, 0.12, armor, axis='Z', segs=14, bevel=0.02)
    # Gunner thermal sight housing + glowing optic lens
    add_box("sight_box", root, (0.62, 0.85, 2.18), (0.42, 0.52, 0.28), dark, bevel=0.025)
    add_box("sight_lens", root, (0.62, 1.12, 2.18), (0.28, 0.05, 0.16), optic, bevel=0.0)
    if super_tank:
        add_box("sight_lens_l", root, (-0.62, 1.12, 2.18), (0.28, 0.05, 0.16), "optic_red", bevel=0.0)
        add_box("radar_pod", root, (0, -0.95, 2.34), (0.72, 0.52, 0.34), dark, bevel=0.03)
    # Rear whip antenna
    add_cyl("antenna_base", root, (-0.98, -1.35, 2.22), 0.09, 0.22, dark, axis='Z', segs=10, bevel=0.01)
    add_cyl("antenna", root, (-0.98, -1.35, 3.25), 0.025, 1.95, "steel_gun", axis='Z', segs=8, bevel=0.0)
    return root


def build_barrel(name="barrel"):
    root = make_root(name)
    # Origin at pivot/mantlet facing +Y (maps to +Z in game)
    add_cyl("collar", root, (0, 0.28, 0), 0.26, 0.55, "armor_dark", axis='Y', segs=18, bevel=0.02)
    add_cyl("tube_rear", root, (0, 1.15, 0), 0.15, 1.45, "steel_gun", axis='Y', segs=18, bevel=0.01)
    add_cyl("evacuator", root, (0, 1.92, 0), 0.22, 0.68, "armor_dark", axis='Y', segs=18, bevel=0.025)
    add_cyl("tube_front", root, (0, 2.86, 0), 0.13, 1.40, "steel_gun", axis='Y', segs=18, bevel=0.01)
    # Twin-baffle muzzle brake
    add_box("muzzle", root, (0, 3.60, 0), (0.42, 0.44, 0.28), "armor_dark", bevel=0.03)
    add_cyl("muzzle_bore", root, (0, 3.81, 0), 0.11, 0.06, "track_rubber", axis='Y', segs=14, bevel=0.0)
    return root


def build_missile(name="missile"):
    root = make_root(name)
    add_cyl("fuselage", root, (0, -0.35, 0), 0.48, 3.6, "missile_body", axis='Y', segs=18, bevel=0.02)
    add_cyl("nose", root, (0, 2.25, 0), 0.48, 1.65, "missile_nose", axis='Y', segs=18, bevel=0.0, r2=0.04)
    add_cyl("collar", root, (0, 1.42, 0), 0.51, 0.18, "armor_dark", axis='Y', segs=18, bevel=0.01)
    # Swept delta fins (cruciform)
    add_box("fin_l", root, (-1.18, -1.25, 0), (1.55, 1.65, 0.12), "armor_dark", rot=(0, 0, 0.35), bevel=0.02)
    add_box("fin_r", root, ( 1.18, -1.25, 0), (1.55, 1.65, 0.12), "armor_dark", rot=(0, 0, -0.35), bevel=0.02)
    add_box("fin_t", root, (0, -1.35, 0.92), (0.12, 1.35, 1.05), "armor_dark", rot=(-0.32, 0, 0), bevel=0.02)
    add_box("fin_b", root, (0, -1.35, -0.92), (0.12, 1.35, 1.05), "armor_dark", rot=(0.32, 0, 0), bevel=0.02)
    # Glowing engine nozzle
    add_cyl("nozzle", root, (0, -2.25, 0), 0.38, 0.35, "steel_gun", axis='Y', segs=16, bevel=0.01)
    add_cyl("flame", root, (0, -2.55, 0), 0.28, 0.45, "optic_amber", axis='Y', segs=14, bevel=0.0, r2=0.05)
    return root


def build_saucer(name="saucer"):
    root = make_root(name)
    # Layered brushed-titanium disc hull
    add_cyl("upper_disc", root, (0, 0, 0.36), 4.25, 0.72, "saucer_hull", axis='Z', segs=28, bevel=0.05, r2=2.25)
    add_cyl("lower_disc", root, (0, 0, -0.36), 2.15, 0.72, "saucer_trim", axis='Z', segs=28, bevel=0.05, r2=4.25)
    add_cyl("rim_ring", root, (0, 0, 0.0), 4.38, 0.28, "saucer_trim", axis='Z', segs=28, bevel=0.02)
    # Glowing cyan dome & underside reactor
    add_cyl("dome", root, (0, 0, 0.96), 1.65, 0.65, "saucer_glow", axis='Z', segs=24, bevel=0.08, r2=0.95)
    add_cyl("emitter", root, (0, 0, -0.82), 1.15, 0.26, "saucer_glow", axis='Z', segs=20, bevel=0.03)
    # Perimeter thruster pods
    for i in range(8):
        a = i * math.pi * 0.25
        add_box(f"vent_{i}", root, (math.cos(a) * 3.85, math.sin(a) * 3.85, 0.0), (0.62, 0.42, 0.22), "saucer_glow", rot=(0, 0, a), bevel=0.0)
    return root


def build_pyramid(name="pyramid"):
    root = make_root(name)
    # Stepped plinth + sharp sandstone pyramid + weathered capstone
    add_box("plinth", root, (0, 0, 0.05), (2.14, 2.14, 0.10), "stone_cap", bevel=0.015)
    bm = bmesh.new()
    b0 = bm.verts.new((-0.98, -0.98, 0.10))
    b1 = bm.verts.new(( 0.98, -0.98, 0.10))
    b2 = bm.verts.new(( 0.98,  0.98, 0.10))
    b3 = bm.verts.new((-0.98,  0.98, 0.10))
    top = bm.verts.new((0, 0, 0.98))
    bm.faces.new((b0, b3, b2, b1))
    bm.faces.new((b0, b1, top))
    bm.faces.new((b1, b2, top))
    bm.faces.new((b2, b3, top))
    bm.faces.new((b3, b0, top))
    finish_mesh(bm, "body", root, "stone_sand", bevel_width=0.02, bevel_segs=1)
    add_cyl("cap", root, (0, 0, 0.94), 0.14, 0.12, "stone_cap", axis='Z', segs=4, bevel=0.01, smooth=False, r2=0.02)
    return root


def build_bunker(name="bunker"):
    root = make_root(name)
    add_box("base", root, (0, 0, 0.08), (1.96, 1.96, 0.16), "concrete_dark", bevel=0.02)
    add_box("core", root, (0, 0, 0.50), (1.68, 1.68, 0.72), "concrete", bevel=0.03)
    add_box("roof", root, (0, 0, 0.92), (1.88, 1.88, 0.16), "concrete_dark", bevel=0.03)
    # Corner buttresses
    for sx in (-1, 1):
        for sy in (-1, 1):
            add_box(f"but_{sx}_{sy}", root, (sx * 0.80, sy * 0.80, 0.48), (0.34, 0.34, 0.78), "concrete_dark", bevel=0.02)
    # Recessed dark firing slits on all 4 sides
    add_box("slit_f", root, (0, 0.84, 0.62), (0.98, 0.08, 0.14), "track_rubber", bevel=0.0)
    add_box("slit_b", root, (0, -0.84, 0.62), (0.98, 0.08, 0.14), "track_rubber", bevel=0.0)
    add_box("slit_l", root, (-0.84, 0, 0.62), (0.08, 0.98, 0.14), "track_rubber", bevel=0.0)
    add_box("slit_r", root, (0.84, 0, 0.62), (0.08, 0.98, 0.14), "track_rubber", bevel=0.0)
    add_cyl("hatch", root, (0.28, -0.18, 1.02), 0.28, 0.08, "armor_dark", axis='Z', segs=12, bevel=0.01)
    return root


def build_monolith(name="monolith"):
    root = make_root(name)
    add_box("plinth", root, (0, 0, 0.06), (1.68, 1.24, 0.12), "basalt_edge", bevel=0.02)
    add_box("slab1", root, (0, 0, 0.42), (1.46, 1.02, 0.66), "basalt", bevel=0.04)
    add_box("slab2", root, (-0.06, 0.02, 0.78), (1.18, 0.82, 0.22), "basalt_edge", bevel=0.03)
    add_box("crown", root, (0.04, -0.02, 0.94), (0.86, 0.62, 0.14), "basalt", bevel=0.03)
    # Columnar basalt side rib
    add_box("rib_l", root, (-0.72, -0.16, 0.34), (0.32, 0.56, 0.58), "basalt_edge", bevel=0.02)
    add_box("rib_r", root, ( 0.70, 0.14, 0.28), (0.30, 0.52, 0.48), "basalt_edge", bevel=0.02)
    return root


def build_all():
    clear_scene()
    return [
        build_tank_hull("hull", super_tank=False),
        build_tank_turret("turret", super_tank=False),
        build_barrel("barrel"),
        build_tank_hull("supertankHull", super_tank=True),
        build_tank_turret("supertankTurret", super_tank=True),
        build_missile("missile"),
        build_saucer("saucer"),
        build_pyramid("pyramid"),
        build_bunker("bunker"),
        build_monolith("monolith"),
    ]
