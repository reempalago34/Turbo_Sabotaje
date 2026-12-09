# Builds a stylized Mercedes-AMG GT coupe from scratch in headless Blender
# (bpy), inspired by the user's reference photo: long low nose, Panamericana
# grille, fastback glass canopy, wide haunches, ducktail, orange calipers.
#
# Usage:
#   blender --background --factory-startup --python build_gt.py -- \
#       [--render OUT.png] [--glb OUT.glb] [--samples N] [--res WxH]
#
# Coordinate system: Z up, car length along X, nose at -X. Origin = ground.

import bpy
import math
import sys
from mathutils import Vector

# ---------------------------------------------------------------------------
# proportions (real AMG GT: 4.73 x 1.98 x 1.36 m, wheelbase 2.72, R21 wheels)
# ---------------------------------------------------------------------------
HALF_LEN = 2.365
WHEEL_R = 0.365
FRONT_AX = -1.36
REAR_AX = +1.36
N_SEG = 26
SLICES = 44

# stations: (t, half_width, top_h, bot_h) sampled off the reference photo
STATIONS = [
    (0.00, 0.74, 0.74, 0.20),
    (0.06, 0.87, 0.77, 0.17),
    (0.14, 0.92, 0.86, 0.16),
    (0.21, 0.94, 0.92, 0.15),   # front arch
    (0.31, 0.96, 0.97, 0.14),
    (0.42, 0.96, 0.97, 0.14),   # windshield base
    (0.48, 0.94, 1.14, 0.14),
    (0.56, 0.95, 1.29, 0.14),   # roof peak
    (0.68, 0.98, 1.26, 0.14),
    (0.77, 1.01, 1.15, 0.15),   # fastback slope
    (0.84, 1.03, 1.06, 0.17),   # haunch
    (0.92, 1.01, 1.01, 0.19),   # deck
    (0.96, 0.97, 0.97, 0.22),
    (1.00, 0.88, 0.94, 0.26),   # tail panel
]
TV = 0.10          # greenhouse width shrink toward the roof
ARCH_HALF = 0.78
ARCH_TOP = 0.78
GH_INSET = 0.90     # greenhouse width vs the fenders
ARCH_PULL = 0.20

COS_EXP = 0.24     # flat, wide shoulders (superellipse)
SIN_EXP = 0.70     # fast vertical side walls


def clamp01(v):
    return max(0.0, min(1.0, v))


def station(t):
    t = clamp01(t)
    for i in range(len(STATIONS) - 1):
        t0, w0, r0, b0 = STATIONS[i]
        t1, w1, r1, b1 = STATIONS[i + 1]
        if t0 <= t <= t1:
            f = (t - t0) / max(t1 - t0, 1e-6)
            return (t0w(w0, w1, f), t0r(r0, r1, f), t0b(b0, b1, f))
    return STATIONS[-1][1], STATIONS[-1][2], STATIONS[-1][3]


def t0w(a, b, f):
    return a + (b - a) * f


t0r = t0w
t0b = t0w


def ring_points(x):
    hw, ztop, zbot = station((x + HALF_LEN) / (2.0 * HALF_LEN))
    pts, fs = [], []
    for i in range(N_SEG + 1):
        u = math.pi * i / N_SEG
        cy, sy = math.cos(u), max(math.sin(u), 0.0)  # sin(pi) can round < 0
        f = sy ** SIN_EXP                       # height fraction
        shrink = TV * clamp01((f - 0.62) / 0.38)
        hw_e = hw * (1.0 - shrink)
        y = hw_e * (abs(cy) ** COS_EXP) * (1.0 if cy >= 0 else -1.0)
        z = zbot + (ztop - zbot) * f
        if z < ARCH_TOP:
            for wx in (FRONT_AX, REAR_AX):
                ax = abs(x - wx)
                if ax < ARCH_HALF:
                    k = math.cos(math.pi / 2 * ax / ARCH_HALF) ** 2
                    g = max(0.0, 1.0 - (z - 0.50) / (ARCH_TOP - 0.50))
                    y *= 1.0 - ARCH_PULL * k * g
        if f < 0.10:
            z = zbot   # flat bottom corners: no curled under-lip
        if z < 0.10:
            z = 0.10
        pts.append((x, y, z))
        fs.append(f)
    return pts, fs


def build_body(name):
    verts, faces = [], []
    for s in range(SLICES):
        x = -HALF_LEN + (2.0 * HALF_LEN) * s / (SLICES - 1)
        pts, _ = ring_points(x)
        verts.extend(pts)

    for s in range(SLICES - 1):
        for i in range(N_SEG):
            a = s * (N_SEG + 1) + i
            b = a + 1
            c = (s + 1) * (N_SEG + 1) + i
            d = (s + 1) * (N_SEG + 1) + i + 1
            faces.append((a, b, d, c))
    faces.append(tuple(range(0, N_SEG + 1)))
    faces.append(tuple(range((SLICES - 1) * (N_SEG + 1), SLICES * (N_SEG + 1))))

    me = bpy.data.meshes.new(name)
    me.from_pydata(verts, [], faces)
    me.validate()
    me.update()
    for p in me.polygons:
        p.use_smooth = True
    polys = list(me.polygons)
    for cap in (polys[-2], polys[-1]):
        cap.use_smooth = False
    obj = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(obj)
    return obj


def smoothstep(a, b, v):
    t = clamp01((v - a) / max(b - a, 1e-6))
    return t * t * (3.0 - 2.0 * t)


def belt_z(t):
    """Bottom of the glass canopy: beltline 0.97, dipping to 0.90 over the
    A/B/C pillar zones so the pillars read black like the photo."""
    z = 0.97
    z -= 0.04 * (1.0 - smoothstep(0.46, 0.54, t))   # windshield / A-pillar
    z -= 0.05 * (1.0 - smoothstep(0.72, 0.80, t))   # fastback / C-pillar
    return z


def build_canopy(name):
    """Glass dome as its own lofted shell, pushed 1-4 mm outside the body.

    Cross-section: the same superellipse as the body but spanning only from
    the beltline to the roofline, so the beltline is real geometry - no
    material thresholds, no jagged boundaries.
    """
    S = 18
    N = 14
    verts, faces = [], []
    for s in range(S):
        t = 0.40 + 0.47 * s / (S - 1)
        x = -HALF_LEN + t * 2.0 * HALF_LEN
        hw, ztop, zbot = station(t)
        dip = 0.07 * (1.0 - smoothstep(0.44, 0.54, t)) \
            + 0.07 * (1.0 - smoothstep(0.74, 0.84, t))
        z_b_c = 0.97                 # beltline at the center (cowl / deck line)
        z_b_s = z_b_c - dip          # dips down over the A / C pillar zones
        zt = max(ztop, z_b_c + 0.012)
        f_b = (z_b_c - zbot) / max(zt - zbot, 1e-6)
        w = hw * GH_INSET * (1.0 - TV * clamp01((z_b_c - 0.95) / 0.34))
        for i in range(N + 1):
            u = math.pi * i / N
            cy = math.cos(u)
            sy = max(math.sin(u), 0.0)
            side_w = (abs(cy) ** COS_EXP) ** 1.6
            z_bi = z_b_c + (z_b_s - z_b_c) * side_w
            y = w * (abs(cy) ** COS_EXP) * (1.0 if cy >= 0 else -1.0)
            z = z_bi + (zt - z_bi) * (sy ** 0.55)
            y *= 1.012
            z += 0.004
            verts.append((x, y, z))
    for s in range(S - 1):
        for i in range(N):
            a = s * (N + 1) + i
            b = a + 1
            c = (s + 1) * (N + 1) + i
            d = (s + 1) * (N + 1) + i + 1
            faces.append((a, b, d, c))
    faces.append(tuple(range(0, N + 1)))
    faces.append(tuple(range((S - 1) * (N + 1), S * (N + 1))))

    me = bpy.data.meshes.new(name)
    me.from_pydata(verts, [], faces)
    me.validate()
    me.update()
    for p in me.polygons:
        p.use_smooth = True
    polys = list(me.polygons)
    for cap in (polys[-2], polys[-1]):
        cap.use_smooth = False
    obj = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(obj)
    obj.data.materials.append(MATS["glass"])
    return obj


def f_of(ring_at, s, i):
    u = math.pi * i / N_SEG
    return max(math.sin(u), 0.0) ** SIN_EXP


# ---------------------------------------------------------------------------
# materials
# ---------------------------------------------------------------------------
def mk_mat(name, color, metallic=0.0, rough=0.5, emit=None, emit_str=0.0):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    bsdf = m.node_tree.nodes["Principled BSDF"]
    bsdf.inputs["Base Color"].default_value = (*color, 1.0)
    bsdf.inputs["Metallic"].default_value = metallic
    bsdf.inputs["Roughness"].default_value = rough
    if emit is not None:
        try:
            bsdf.inputs["Emission Color"].default_value = (*emit, 1.0)
        except KeyError:
            bsdf.inputs["Emission"].default_value = (*emit, 1.0)
        bsdf.inputs["Emission Strength"].default_value = emit_str
    return m


MATS = {}


def get_mats():
    if MATS:
        return MATS
    MATS["paint"] = mk_mat("PaintSilver", (0.72, 0.74, 0.78), 0.8, 0.28)
    MATS["glass"] = mk_mat("GlassDark", (0.020, 0.022, 0.026), 0.0, 0.50)
    MATS["trim"] = mk_mat("TrimBlack", (0.03, 0.03, 0.034), 0.15, 0.55)
    MATS["chrome"] = mk_mat("Chrome", (0.70, 0.72, 0.76), 1.0, 0.22)
    MATS["tail"] = mk_mat("TailRed", (0.35, 0.02, 0.02), 0.0, 0.3,
                          emit=(0.9, 0.03, 0.03), emit_str=1.6)
    MATS["head"] = mk_mat("HeadLamp", (0.72, 0.75, 0.82), 0.3, 0.3,
                          emit=(0.7, 0.78, 0.9), emit_str=0.4)
    MATS["orange"] = mk_mat("CaliperOrange", (0.92, 0.42, 0.04), 0.0, 0.4)
    MATS["inner"] = mk_mat("InnerDark", (0.008, 0.008, 0.008), 0.0, 0.9)
    MATS["rim"] = mk_mat("RimDark", (0.16, 0.16, 0.165), 0.75, 0.45)
    MATS["disc"] = mk_mat("DiscSteel", (0.5, 0.5, 0.52), 1.0, 0.35)
    MATS["road"] = mk_mat("Tarmac", (0.20, 0.20, 0.21), 0.0, 0.95)
    return MATS


def add_box(name, loc, size, rot=(0.0, 0.0, 0.0), mat=None):
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=loc, rotation=rot)
    ob = bpy.context.active_object
    ob.name = name
    ob.scale = size
    if mat:
        ob.data.materials.append(mat)
    bpy.ops.object.transform_apply(scale=True)
    return ob


def add_cyl(name, loc, r, depth, rot=(0.0, 0.0, 0.0), mat=None, verts=24):
    bpy.ops.mesh.primitive_cylinder_add(radius=r, depth=depth, vertices=verts,
                                        location=loc, rotation=rot)
    ob = bpy.context.active_object
    ob.name = name
    for p in ob.data.polygons:
        p.use_smooth = True
    if mat:
        ob.data.materials.append(mat)
    return ob


# ---------------------------------------------------------------------------
# details
# ---------------------------------------------------------------------------
def add_details():
    m = get_mats()
    # --- front -------------------------------------------------------
    add_box("Grille", (-2.32, 0, 0.47), (0.10, 1.05, 0.36), rot=(0, 0.08, 0),
            mat=m["trim"])
    for k in (-0.32, -0.16, 0.0, 0.16, 0.32):
        add_box("GrilleBar_%d" % int(abs(k) * 100), (-2.36, k, 0.47),
                (0.035, 0.03, 0.30), rot=(0, 0.08, 0), mat=m["chrome"])
    add_box("LowerIntake", (-2.32, 0, 0.205), (0.09, 1.10, 0.09),
            mat=m["trim"])
    add_box("Splitter", (-2.33, 0, 0.15), (0.14, 1.38, 0.03),
            mat=m["trim"])
    for side, tag in ((1.0, "L"), (-1.0, "R")):
        add_box("HeadLamp_" + tag, (-1.94, side * 0.52, 0.77),
                (0.26, 0.36, 0.03), rot=(0, 0, side * -0.20), mat=m["head"])
        add_box("SideIntake_" + tag, (-2.31, side * 0.45, 0.30),
                (0.07, 0.26, 0.22), mat=m["trim"])
    # --- sides -------------------------------------------------------
    for side, tag in ((1.0, "L"), (-1.0, "R")):
        add_box("FenderVent_" + tag, (-0.66, side * 0.90, 0.58),
                (0.36, 0.05, 0.14), rot=(0, 0, side * 0.06), mat=m["trim"])
        add_box("VentBlade_" + tag, (-0.64, side * 0.94, 0.61),
                (0.30, 0.025, 0.035), rot=(0, 0, side * 0.06),
                mat=m["chrome"])
        add_box("Rocker_" + tag, (0.0, side * 0.87, 0.175),
                (2.55, 0.09, 0.10), mat=m["trim"])
        add_box("Mirror_" + tag, (-0.16, side * 0.84, 0.86),
                (0.13, 0.10, 0.07), mat=m["trim"])
        add_box("DoorHandle_" + tag, (0.10, side * 0.955, 0.90),
                (0.14, 0.02, 0.03), mat=m["trim"])
    # --- rear --------------------------------------------------------
    add_box("Ducktail", (2.10, 0, 1.015), (0.28, 1.50, 0.04), rot=(0, 0.08, 0),
            mat=m["paint"])
    for side, tag in ((0.48, "L"), (-0.48, "R")):
        add_box("TailStrip_" + tag, (2.33, side, 0.885), (0.05, 0.55, 0.06),
                rot=(0, 0.1, 0), mat=m["tail"])
    add_box("Diffuser", (2.28, 0, 0.22), (0.13, 1.25, 0.15), mat=m["trim"])
    add_box("Exhaust_L", (2.34, -0.58, 0.30), (0.09, 0.08, 0.08),
            mat=m["chrome"])
    add_box("Exhaust_R", (2.34, 0.58, 0.30), (0.09, 0.08, 0.08),
            mat=m["chrome"])
    # interior blocker: must stay UNDER the roofline everywhere it spans
    add_box("CabinInner", (0.55, 0, 0.68), (1.72, 1.20, 0.60), mat=m["inner"])


def add_wheel(name, loc, r, width, side):
    """Wheel assembly grouped under an Empty named <name>.

    Visual layout toward the outer face (signed by `side`): brake disc sits
    inboard, the orange caliper peeks between the spokes, spokes carry the
    rim face ring and the chrome hub cap on top.
    """
    m = get_mats()
    s = 1.0 if side > 0 else -1.0
    hub = bpy.data.objects.new(name, None)
    hub.location = loc
    bpy.context.scene.collection.objects.link(hub)

    tire = add_cyl(name + "_Tire", (0, 0, 0), r, width,
                   rot=(math.pi / 2, 0, 0), mat=m["trim"], verts=28)
    tire.parent = hub
    add_cyl(name + "_Barrel", (0, 0, 0), r * 0.80, width * 0.55,
            rot=(math.pi / 2, 0, 0), mat=m["inner"], verts=24).parent = hub
    y_face = s * (width * 0.5 - 0.010)
    add_cyl(name + "_Lip", (0, s * (width * 0.5 + 0.004), 0), r * 0.805, 0.018,
            rot=(math.pi / 2, 0, 0), mat=m["rim"], verts=28).parent = hub
    add_cyl(name + "_Disc", (0.02, y_face - s * 0.055, 0), r * 0.56, 0.02,
            rot=(math.pi / 2, 0, 0), mat=m["disc"], verts=20).parent = hub
    cal = add_box(name + "_Caliper", (-0.10, y_face + s * 0.012, 0.11),
                  (0.14, 0.05, 0.22), mat=m["orange"])
    cal.parent = hub
    spoke_len = r * 0.80
    for k in range(7):
        a = math.tau * k / 7.0 + 0.20
        d = Vector((math.cos(a), 0.0, math.sin(a)))
        sp = add_box(name + "_Spoke%d" % k,
                     (d.x * r * 0.42, y_face + s * 0.018, d.z * r * 0.42),
                     (spoke_len, 0.04, 0.09),
                     rot=(0.0, -a, 0.0), mat=m["rim"])
        sp.parent = hub
    add_cyl(name + "_Hub", (0, y_face + s * 0.045, 0), r * 0.15, 0.02,
            rot=(math.pi / 2, 0, 0), mat=m["chrome"], verts=16).parent = hub
    return hub


def add_lights_cam():
    sc = bpy.context.scene
    w = bpy.data.worlds.new("W")
    w.use_nodes = True
    bg = w.node_tree.nodes["Background"]
    bg.inputs[0].default_value = (0.50, 0.56, 0.66, 1.0)
    bg.inputs[1].default_value = 0.5
    sc.world = w

    sun = bpy.data.objects.new("Sun", bpy.data.lights.new("Sun", 'SUN'))
    sun.data.energy = 2.2
    sun.data.angle = math.radians(20)
    sun.rotation_euler = (math.radians(50), 0.0, math.radians(140))
    bpy.context.scene.collection.objects.link(sun)

    g = bpy.data.meshes.new("Ground")
    g.from_pydata([(-25, -25, 0), (25, -25, 0), (25, 25, 0), (-25, 25, 0)],
                  [], [(0, 1, 2, 3)])
    g.update()
    go = bpy.data.objects.new("Ground", g)
    bpy.context.scene.collection.objects.link(go)
    go.data.materials.append(get_mats()["road"])

    side = "--side" in sys.argv
    cam = bpy.data.objects.new("Cam", bpy.data.cameras.new("Cam"))
    if side:
        cam.data.lens = 55
        cam.location = Vector((0.10, -8.4, 1.05))
        tgt = Vector((0.0, 0.0, 0.62))
    else:
        cam.data.lens = 42
        cam.location = Vector((-6.9, -4.9, 1.18))
        tgt = Vector((0.25, 0.05, 0.62))
    cam.rotation_euler = (tgt - cam.location).to_track_quat('-Z', 'Y').to_euler()
    bpy.context.scene.collection.objects.link(cam)
    sc.camera = cam


# ---------------------------------------------------------------------------
# main
# ---------------------------------------------------------------------------
def argv_value(flag, default=None):
    argv = sys.argv
    if flag in argv:
        i = argv.index(flag)
        if i + 1 < len(argv):
            return argv[i + 1]
    return default


def main():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    get_mats()

    body = build_body("GTBody")
    body.data.materials.append(MATS["paint"])
    bpy.context.view_layer.objects.active = body
    sub = body.modifiers.new("Subsurf", 'SUBSURF')
    sub.levels = 1
    sub.render_levels = 2
    bpy.ops.object.shade_auto_smooth(angle=math.radians(38))
    canopy = build_canopy("GTCanaopy")
    bpy.context.view_layer.objects.active = canopy
    csub = canopy.modifiers.new("Subsurf", 'SUBSURF')
    csub.levels = 1
    csub.render_levels = 2
    bpy.ops.object.shade_auto_smooth(angle=math.radians(38))

    add_details()
    add_wheel("WheelFL", (FRONT_AX, 0.85, WHEEL_R), WHEEL_R, 0.24, +1)
    add_wheel("WheelFR", (FRONT_AX, -0.85, WHEEL_R), WHEEL_R, 0.24, -1)
    add_wheel("WheelRL", (REAR_AX, 0.85, WHEEL_R), WHEEL_R, 0.30, +1)
    add_wheel("WheelRR", (REAR_AX, -0.85, WHEEL_R), WHEEL_R, 0.30, -1)
    add_lights_cam()

    sc = bpy.context.scene
    if "--workbench" in sys.argv:
        sc.render.engine = 'BLENDER_WORKBENCH'
        sc.display.shading.light = 'FLAT'
        sc.display.shading.color_type = 'MATERIAL'
    else:
        sc.render.engine = 'CYCLES'
    sc.cycles.samples = int(argv_value("--samples", "24"))
    res = argv_value("--res", "640x360")
    rw, rh = res.split("x")
    sc.render.resolution_x = int(rw)
    sc.render.resolution_y = int(rh)
    try:
        sc.view_settings.view_transform = 'AgX'
    except Exception:
        pass

    tris = 0
    for ob in bpy.context.scene.objects:
        if ob.type == 'MESH':
            tris += sum(len(p.vertices) - 2 for p in ob.data.polygons)
    print("SCENE_TRIS", tris)

    out_png = argv_value("--render")
    out_glb = argv_value("--glb")
    out_blend = argv_value("--blend")
    if out_blend:
        bpy.ops.wm.save_as_mainfile(filepath=out_blend)
        print("BLEND_DONE", out_blend)
    if out_png:
        sc.render.filepath = out_png
        bpy.ops.render.render(write_still=True)
        print("RENDER_DONE", out_png)
    if out_glb:
        bpy.ops.export_scene.gltf(filepath=out_glb, export_format='GLB',
                                  export_apply=True)
        print("GLB_DONE", out_glb)


main()
