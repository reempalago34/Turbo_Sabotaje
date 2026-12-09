# Converts a Sketchfab-style GLB car into a game-ready GLB:
#  - detects the 4 wheel clusters (by spatial bucketing) in the rim/tire mesh
#  - splits them into WheelFL/FR/RL/RR empties with children
#  - centres the car on X/Y and drops it to Z=0
#  - scales to a fixed length of 4.50 m
#  - drops decorative roots (Icosphere, ground) and large flat sheets
#  - exports a GLB with the wheel nodes preserved so Godot can spin them
#
#   blender --background --factory-startup --python convert_car.py -- IN.glb OUT.glb

import bpy
import sys
import os
import math
import subprocess
from mathutils import Vector, Matrix

TARGET_LEN = 4.50      # metres (nose to tail)
WHEEL_KEYWORDS = ('rim', 'tire', 'tyre', 'wheel', 'brek', 'brake', 'caliper',
                  'disc', 'rotor', 'llanta', 'neum')
# Showroom clutter that must never reach the game.
#
# Kept deliberately narrow. Names like 'plane', 'floor' and 'ground' look
# like decor but show up as container Empties around real car parts in the
# BMW M4 and the Camry, and sweeping on them deletes half the body. Every
# entry here was checked against all twelve source models first.
DECOR_KEYWORDS = ('icosphere', 'sphere.0', 'skydome', 'backdrop', 'base_plate',
                  'underlighting', 'underlight',
                  # the Viper ships a whole showroom stand: an arched banner,
                  # its metal frame, the cast shadow and a backdrop curtain
                  'arcbanner', 'arcmetall', 'arcblack', 'carshadow', 'curtain')


def argv_after_dashes():
    argv = sys.argv
    if '--' in argv:
        return argv[argv.index('--') + 1:]
    return []


def is_wheel_name(name):
    n = name.lower()
    return any(k in n for k in WHEEL_KEYWORDS)


def is_decor_name(name):
    n = name.lower()
    return any(k in n for k in DECOR_KEYWORDS)


def tris_of(o):
    if o.type != 'MESH':
        return 0
    return sum(len(p.vertices) - 2 for p in o.data.polygons)


def world_verts(o):
    m = o.matrix_world
    return [m @ v.co for v in o.data.vertices]


def world_bbox(obs):
    mn = [1e9] * 3
    mx = [-1e9] * 3
    for o in obs:
        if o.type != 'MESH':
            continue
        m = o.matrix_world
        for v in o.data.vertices:
            w = m @ v.co
            for k in range(3):
                mn[k] = min(mn[k], w[k])
                mx[k] = max(mx[k], w[k])
    return mn, mx


def _wheel_tag(key):
    # key = (is_left, is_front) ; Godot reads the tag straight off the name
    return 'WHEEL_%s%s_' % ('F' if key[1] == 0 else 'R', 'L' if key[0] == 1 else 'R')


def _adopt(ob, key):
    """Tag the mesh name so the wheel survives any glTF export path.
    Empties would be flattened away; a name prefix never is."""
    tag = _wheel_tag(key)
    if not ob.name.startswith(tag):
        ob.name = tag + ob.name


def _bucket_key(v, cx, cy):
    # Blender (Z-up) -> Godot (Y-up): X keeps its sign (Godot +X = Blender +X),
    # and the LogicalRight axis (+Z in Godot) is -Y in Blender, so the NOSE
    # of a glTF car sits at minimum Y.  key = (is_left, is_front).
    left = v.x >= cx
    front = v.y <= cy
    return (1 if left else 0, 0 if front else 1)


def _mesh_from_vertex_subset(ob, idxs, new_name):
    """Build a new mesh containing only the faces that reference vertices
    in `idxs`, re-indexed.  No bpy.ops, so it is safe in background mode."""
    keep = set(idxs)
    remap = {}
    verts = []
    for i in sorted(keep):
        remap[i] = len(verts)
        verts.append(ob.data.vertices[i].co.copy())
    faces = []
    for p in ob.data.polygons:
        vi = list(p.vertices)
        if all(i in keep for i in vi):
            faces.append(tuple(remap[i] for i in vi))
    if not faces:
        return None
    me = bpy.data.meshes.new(new_name + '_mesh')
    me.from_pydata(verts, [], faces)
    me.update()
    # carry materials over (same slot order)
    for m in ob.data.materials:
        me.materials.append(m)
    if len(ob.data.uv_layers) > 0:
        uv_src = ob.data.uv_layers[0].data
        uv_new = me.uv_layers.new(name='UVMap')
        for pi, p in enumerate(me.polygons):
            for li in p.loop_indices:
                uv_new.data[li].uv = (0.0, 0.0)
    obj = bpy.data.objects.new(new_name, me)
    bpy.context.scene.collection.objects.link(obj)
    obj.matrix_world = ob.matrix_world.copy()
    return obj


def _remove_faces_of(ob, idxs):
    """Delete every face that touches the given vertex indices."""
    keep = set(idxs)
    bpy.ops.object.select_all(action='DESELECT')
    ob.select_set(True)
    bpy.context.view_layer.objects.active = ob
    import bmesh
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    bm.verts.ensure_lookup_table()
    doomed = [f for f in bm.faces if all(v.index in keep for v in f.verts)]
    bmesh.ops.delete(bm, geom=doomed, context='FACES')
    bm.to_mesh(ob.data)
    bm.free()
    ob.data.update()


def _material_wheel_score(ob):
    """How wheel-like a mesh's materials are.

    Mesh names lie (the BMW M3 calls every part Object_N) but material names
    rarely do: tyres are 'tire-low'/'Rubber', rims 'Alu_ext'/'Rim'. Scoring
    materials catches the real wheel parts without dragging in the brake
    discs and hub bolts that also sit at the corners."""
    strong = ('tire', 'tyre', 'ntire', 'rim', 'llanta', 'neumatic')
    weak = ('alu', 'rubber', 'goma', 'brake_disc', 'caliper')
    best = 0
    for slot in ob.material_slots:
        if not slot.material:
            continue
        n = slot.material.name.lower()
        if any(k in n for k in strong):
            best = max(best, 2)
        elif any(k in n for k in weak):
            best = max(best, 1)
    return best


def find_wheels_by_material(body):
    """Wheel corner groups picked by material name (see _material_wheel_score).
    Only used when no mesh carries a wheel name."""
    scored = [(o, _material_wheel_score(o)) for o in body]
    strong = [o for o, s in scored if s == 2]
    if not strong:
        return []
    # keep the weak-scoring parts (brake discs, hubs) that sit with them
    keep = list(strong)
    for o, s in scored:
        if s == 1 and any(_boxes_overlap(o, t) for t in strong):
            keep.append(o)
    return keep


def _boxes_overlap(a, b, pad=0.12):
    va, vb = world_verts(a), world_verts(b)
    if not va or not vb:
        return False
    for k in range(3):
        alo, ahi = min(v[k] for v in va), max(v[k] for v in va)
        blo, bhi = min(v[k] for v in vb), max(v[k] for v in vb)
        if ahi + pad < blo or bhi + pad < alo:
            return False
    return True

def find_wheels_geometrically(body):
    """Fallback wheel detection for models whose meshes are all named
    Object_N (the Porsche 911 GT3 RSR has no wheel names at all).

    A wheel is the only part that is simultaneously: out at a corner in X,
    away from the centre in Y, and reaching down near the ground. Parts are
    picked on those three facts, so seats, mirrors and spoilers -- which sit
    high or near the centreline -- cannot pass as wheels."""
    if not body:
        return []
    boxes = []
    for o in body:
        vs = world_verts(o)
        if not vs:
            continue
        lo = [min(v[k] for v in vs) for k in range(3)]
        hi = [max(v[k] for v in vs) for k in range(3)]
        boxes.append((o, lo, hi))
    if not boxes:
        return []
    car_lo = [min(b[1][k] for b in boxes) for k in range(3)]
    car_hi = [max(b[2][k] for b in boxes) for k in range(3)]
    span_z = car_hi[1] - car_lo[1]
    span_y = car_hi[2] - car_lo[2]
    half_w = (car_hi[0] - car_lo[0]) * 0.5
    cy = (car_lo[1] + car_hi[1]) * 0.5
    cx = (car_lo[0] + car_hi[0]) * 0.5
    if span_z <= 0 or span_y <= 0:
        return []
    wheels = []
    for o, lo, hi in boxes:
        mid_x = (lo[0] + hi[0]) * 0.5 - cx
        mid_y = (lo[1] + hi[1]) * 0.5 - cy
        # out at a corner, and front or rear rather than mid-car
        if abs(mid_x) < half_w * 0.45:
            continue
        if abs(mid_y) < span_z * 0.22:
            continue
        # the part must reach into the bottom fifth of the car
        if lo[2] > car_lo[2] + span_y * 0.25:
            continue
        # A wheel is roughly round once its tyre is thick: a real one measures
        # ~2.2x wider than its rim depth (the Porsche's are 2.81 x 2.79 x 1.26).
        # Keep this loose; the corner + ground tests above already rule out
        # seats, spoilers and mirrors.
        d = [hi[k] - lo[k] for k in range(3)]
        d_nonzero = [x for x in d if x > 1e-9]
        if len(d_nonzero) < 2:
            continue
        if max(d_nonzero) > min(d_nonzero) * 2.6:
            continue
        # and no bigger than a third of the car -- big wheels, not fenders
        if max(d_nonzero) > max(span_z, span_y) * 0.34:
            continue
        wheels.append(o)
    return wheels

def split_wheels():
    """Group every wheel mesh into WheelFL/FR/RL/RR.  A mesh whose
    vertices span more than one quadrant (all 4 rims fused into one mesh)
    is split into four new meshes without using operators."""
    meshes = [o for o in bpy.context.scene.objects
              if o.type == 'MESH' and is_wheel_name(o.name)]
    if not meshes:
        body_all = [o for o in bpy.context.scene.objects
                    if o.type == 'MESH' and tris_of(o) > 100]
        meshes = find_wheels_by_material(body_all)
        if meshes:
            print('  no wheel names; found %d by material: %s'
                  % (len(meshes), ', '.join(o.name for o in meshes[:6])))
        else:
            meshes = find_wheels_geometrically(body_all)
            if meshes:
                print('  no wheel names; found %d by shape: %s'
                      % (len(meshes), ', '.join(o.name for o in meshes[:6])))
        for o in meshes:
            if not o.name.startswith('WHEEL_'):
                o.name = 'WHEEL_AUTO_' + o.name
    if not meshes:
        print('  WARN no wheel meshes found')
        return 0
    # car centre from *paint* meshes is more reliable than from wheels
    body = [o for o in bpy.context.scene.objects
            if o.type == 'MESH' and not is_wheel_name(o.name) and tris_of(o) > 100]
    probe = body if body else meshes
    mv = [v for o in probe for v in world_verts(o)]
    cx = 0.5 * (min(v.x for v in mv) + max(v.x for v in mv))
    cy = 0.5 * (min(v.y for v in mv) + max(v.y for v in mv))
    made = 0
    for o in list(meshes):
        vs = world_verts(o)
        buckets = {}
        for i, v in enumerate(vs):
            buckets.setdefault(_bucket_key(v, cx, cy), []).append(i)
        if len(buckets) <= 1:
            key = list(buckets)[0] if buckets else (1, 1)
            _adopt(o, key)
            made += 1
            continue
        base = o.name
        for key, idxs in sorted(buckets.items()):
            new = _mesh_from_vertex_subset(o, idxs, '%s_w' % base)
            if new is None:
                continue
            _adopt(new, key)
            made += 1
        bpy.data.objects.remove(o, do_unlink=True)
    return made

def drop_flat_showcase_plates():
    """Removes the huge flat cards Sketchfab viewers leave behind.

    The Viper arrived with three: two ground planes 18.8 m square and a
    14 m backdrop, against a car 5.4 m long. Being flat (one axis at zero)
    and many times bigger than the car, they crushed the bounding box to a
    square and made norm_root pick the wrong long axis. The tests are tight
    on purpose -- a real body panel is never both perfectly flat and three
    times the size of the car."""
    meshes = [o for o in bpy.context.scene.objects if o.type == 'MESH']
    if not meshes:
        return 0
    sizes = []
    for o in meshes:
        vs = world_verts(o)
        if not vs:
            continue
        d = [max(v[k] for v in vs) - min(v[k] for v in vs) for k in range(3)]
        sizes.append((o, d, max(d)))
    if not sizes:
        return 0
    # the car is roughly the big-but-not-insane stuff; use the median size
    biggest = sorted(s[2] for s in sizes)
    car_len = biggest[int(len(biggest) * 0.9)]
    doomed = []
    for o, d, mx in sizes:
        if mx < car_len * 1.4:
            continue
        # Flat cards need a near-zero axis. The Viper's backdrop (Object_19,
        # 14 m wide and 3.2 m tall) is not flat at all, so ALSO drop anything
        # this oversized that barely exists: a real car part is never 2.5x
        # the car for a handful of polygons.
        tris = sum(len(p.vertices) - 2 for p in o.data.polygons)
        if min(d) > car_len * 0.01 and tris > 200:
            continue
        doomed.append(o)
    # Read the names first: once an object is removed its StructRNA is dead
    # and touching .name raises ReferenceError (same trap as drop_decor).
    names = [o.name for o in doomed]
    for o in doomed:
        bpy.data.objects.remove(o, do_unlink=True)
    if names:
        print('  dropped %d flat showcase plate(s): %s'
              % (len(names), ', '.join(names)))
    return len(names)

def drop_stray_geometry():
    """Removes parts that float far away from the car body.

    The Viper keeps a showroom stand beside the model: an arched banner at
    x = -5.5 next to a car that spans x = -1.1 .. 1.1. Material names catch
    most of it, but not all, and any survivor stretches the bounding box and
    makes the car come out the wrong width. Find the largest connected
    cluster of geometry and keep only what sits near it."""
    meshes = [o for o in bpy.context.scene.objects if o.type == 'MESH']
    if not meshes:
        return 0
    boxes = []
    for o in meshes:
        vs = world_verts(o)
        if not vs:
            continue
        lo = [min(v[k] for v in vs) for k in range(3)]
        hi = [max(v[k] for v in vs) for k in range(3)]
        tris = sum(len(p.vertices) - 2 for p in o.data.polygons)
        boxes.append((o, lo, hi, tris))
    if not boxes:
        return 0
    # The body is the heaviest single object; anchor everything to it.
    anchor = max(boxes, key=lambda b: b[3])
    alo, ahi = anchor[1], anchor[2]
    span = max(ahi[k] - alo[k] for k in range(3))
    # Bail out on exploded/kit-bashed models (the BMW M4 ships every door and
    # panel laid out apart from the body). There the heaviest object is a door,
    # not a shell, and sweeping against it would delete the rear wheels. Only
    # act when one object really is most of the model.
    all_lo = [min(b[1][k] for b in boxes) for k in range(3)]
    all_hi = [max(b[2][k] for b in boxes) for k in range(3)]
    whole = max(all_hi[k] - all_lo[k] for k in range(3))
    if span < whole * 0.6:
        print('  layout too scattered to judge strays (body is %.0f%% of it); '
              'skipping' % (100.0 * span / whole))
        return 0
    # Parts must reach inside a box around the body. This is deliberately
    # very loose: a tighter margin ate 26 real parts of the widebody M4, rear
    # wheels included, because a widebody's arches sit far out from the core
    # shell. Only furniture parked well beside the car is the target.
    pad = span * 0.75
    doomed, names = [], []
    for o, lo, hi, tris in boxes:
        if o is anchor[0]:
            continue
        apart = any(lo[k] > ahi[k] + pad or hi[k] < alo[k] - pad
                    for k in range(3))
        if apart:
            doomed.append(o)
            names.append(o.name)
    for o in doomed:
        bpy.data.objects.remove(o, do_unlink=True)
    if names:
        print('  dropped %d stray part(s) far from the body: %s'
              % (len(names), ', '.join(names[:6])))
    return len(names)

def drop_decor():
    """Removes showroom clutter: the Sketchfab icosphere, ground planes,
    backdrops and light rigs.

    Parentage is deliberately ignored. Sketchfab parents the decoy geometry
    to `Sketchfab_model` along with the car, so an only-top-level sweep left
    a 2 m sphere sitting inside the model, inflating every size check."""
    removed = 0
    for o in list(bpy.context.scene.objects):
        try:
            name = o.name
        except ReferenceError:
            continue          # already swept as a child of an earlier match
        if not is_decor_name(name):
            continue
        # Collect the subtree by name first: removing a parent invalidates
        # the Python wrappers of its children, so touching children_recursive
        # afterwards raises ReferenceError.
        doomed = [name]
        try:
            doomed += [c.name for c in o.children_recursive]
        except ReferenceError:
            pass
        for child_name in reversed(doomed):
            child = bpy.data.objects.get(child_name)
            if child is not None:
                bpy.data.objects.remove(child, do_unlink=True)
        removed += 1
    return removed


MAX_DRAW_NODES = 120     # mesh nodes per car; each one is a draw call in Godot
TRI_BUDGET = 45000      # per car; a field of twelve stays under 540k tris
DECIMATE_MIN = 0.06     # never collapse a part below this, whatever the budget


def _tri_count(ob):
    return sum(len(p.vertices) - 2 for p in ob.data.polygons)


def decimate_bodies(budget=TRI_BUDGET):
    """Coarsens the non-wheel meshes until the car fits the triangle budget.

    Sketchfab showroom models run to 200k triangles each (engine bay,
    seat belts, a full interior), which is five times the whole procedural
    car and unusable with twelve of them on track. Wheels are excluded:
    they are small, always on screen, and decimating a rim destroys the
    spokes that make the car read as a car."""
    wheels = [o for o in bpy.context.scene.objects
              if o.type == 'MESH' and is_wheel_name(o.name)]
    bodies = [o for o in bpy.context.scene.objects
              if o.type == 'MESH' and not is_wheel_name(o.name)]
    total = sum(_tri_count(o) for o in bpy.context.scene.objects
                if o.type == 'MESH')
    if total <= budget:
        print('  kept full detail: %d tris (budget %d)' % (total, budget))
        return total
    body_tris = sum(_tri_count(o) for o in bodies)
    wheel_tris = total - body_tris
    room = max(budget - wheel_tris, 1)
    ratio = max(min(room / max(body_tris, 1), 1.0), DECIMATE_MIN)
    for ob in bodies:
        ob.select_set(False)
    for ob in bodies:
        if _tri_count(ob) < 400:
            continue          # tiny greebles: decimating costs more than it saves
        mod = ob.modifiers.new('GameDecimate', 'DECIMATE')
        mod.decimate_type = 'COLLAPSE'
        mod.ratio = ratio
        mod.use_collapse_triangulate = True
    bpy.context.view_layer.update()
    for ob in bodies:
        for mod in list(ob.modifiers):
            bpy.ops.object.select_all(action='DESELECT')
            ob.select_set(True)
            bpy.context.view_layer.objects.active = ob
            bpy.ops.object.modifier_apply(modifier=mod.name)
    after = sum(_tri_count(o) for o in bpy.context.scene.objects
                if o.type == 'MESH')
    print('  %.2f collapse: %d -> %d tris' % (ratio, total, after))
    return after

def fix_normals():
    """Forces every body mesh to face outwards.

    Sketchfab rips routinely ship meshes whose normals point inwards
    (rims often come back 50/50), which renders as black holes wherever
    the camera does not cull the back faces. `recalc_face_normals` makes
    the mesh consistently outward; `shade_smooth` plus an angle limit
    keeps the hard panel edges crisp instead of rounding the whole car."""
    fixed = 0
    for ob in bpy.context.scene.objects:
        if ob.type != 'MESH' or len(ob.data.polygons) == 0:
            continue
        bpy.ops.object.select_all(action='DESELECT')
        ob.select_set(True)
        bpy.context.view_layer.objects.active = ob
        bpy.ops.object.mode_set(mode='EDIT')
        bpy.ops.mesh.select_all(action='SELECT')
        bpy.ops.mesh.normals_make_consistent(inside=False)
        bpy.ops.object.mode_set(mode='OBJECT')
        # smooth shading with a crease angle keeps body curves smooth while
        # door lines, grille slots and wing edges stay sharp
        bpy.ops.object.shade_smooth()
        try:
            bpy.ops.object.shade_smooth_by_angle(angle=math.radians(38))
        except Exception:
            pass  # older Blender: plain smooth is still fine
        fixed += 1
    print('  normals fixed on %d meshes' % fixed)

def merge_by_material(limit=MAX_DRAW_NODES):
    """Joins meshes that share a material, to cut draw calls.

    Sketchfab rips often arrive exploded into hundreds of tiny objects: the
    Corvette ships 781 mesh nodes (660 of them wheel fragments), against 30
    for a well behaved model. Every node is a draw call in Godot, so eight
    cars on track would issue ~6000 calls per frame and tank the GLES3
    renderer. Merging per material -- and per wheel corner, so the rims stay
    separately animated -- brings that back to a sane number without
    touching the geometry at all."""
    meshes = [o for o in bpy.context.scene.objects if o.type == 'MESH'
              and len(o.data.polygons) > 0]
    if len(meshes) <= limit:
        print('  kept %d separate meshes (limit %d)' % (len(meshes), limit))
        return len(meshes)
    groups = {}
    for o in meshes:
        corner = _wheel_tag_of(o.name)
        for slot in o.material_slots:
            mat = slot.material.name if slot.material else ''
            groups.setdefault((corner, mat), []).append(o)
            break          # one object = one material in these exports
    out = 0
    for (corner, _mat), members in groups.items():
        if len(members) == 1:
            out += 1
            continue
        target = max(members, key=lambda m: len(m.data.polygons))
        bpy.ops.object.select_all(action='DESELECT')
        for m in members:
            m.select_set(True)
        bpy.context.view_layer.objects.active = target
        if len(members) > 1:
            try:
                bpy.ops.object.join()
            except RuntimeError:
                out += len(members)
                continue
        if corner is not None and not target.name.startswith('WHEEL_'):
            target.name = 'WHEEL_%s_%s' % (corner, target.name)
        out += 1
    # drop the empties left behind by the join
    for o in list(bpy.context.scene.objects):
        if o.type == 'EMPTY' and not o.children:
            bpy.data.objects.remove(o, do_unlink=True)
    print('  merged to %d meshes' % out)
    return out


def _wheel_tag_of(name):
    for tag in ('FL', 'FR', 'RL', 'RR'):
        if name.startswith('WHEEL_%s_' % tag):
            return tag
    return None

def norm_root(obs, target_len=TARGET_LEN):
    """Bake the scale/offset straight into the vertex data instead of using
    a parent Empty, because the glTF exporter can flatten an Empty root and
    silently drop its scale."""
    mn, mx = world_bbox(obs)
    size = [mx[k] - mn[k] for k in range(3)]
    # The long axis is the biggest of ALL THREE. Comparing only X and Y (the
    # old code) picks a short axis whenever a stray backdrop leaves X and Y
    # similar, which laid the Viper on its side.
    length_axis = max(range(3), key=lambda k: size[k])
    s = target_len / max(size[length_axis], 1e-9)
    cx = (mn[0] + mx[0]) * 0.5
    cy = (mn[1] + mx[1]) * 0.5
    offset = Vector((-cx * s, -cy * s, -mn[2] * s))
    scale = Matrix.Diagonal((s, s, s, 1.0))
    # ancestors (imported empties) keep their own scale, so bake per object
    for ob in bpy.context.scene.objects:
        if ob.type != 'MESH':
            continue
        # Capture the world matrix BEFORE unparenting: clearing `parent`
        # instantly re-evaluates matrix_world, which would apply the scale on
        # top of the parent's own transform and scale the car twice.
        world = ob.matrix_world.copy()
        new_mw = Matrix.Translation(offset) @ scale @ world
        ob.parent = None
        ob.matrix_world = new_mw
    for ob in bpy.context.scene.objects:
        if ob.type == 'EMPTY' and ob.parent is None and ob.name != 'CarRoot':
            bpy.data.objects.remove(ob, do_unlink=True)
    bpy.context.view_layer.update()
    # apply object transforms so the exported vertices carry the real size
    for ob in bpy.context.scene.objects:
        if ob.type == 'MESH' and (ob.location.length > 1e-9 or
                                  abs(ob.scale.x - 1.0) > 1e-9):
            ob.data.transform(ob.matrix_world)
            ob.matrix_world = Matrix.Identity(4)
    return s, [x * s for x in size], length_axis

def shrink_textures(path):
    """Runs shrink_textures.py with the system Python (Blender's own has no
    PIL). Returns True on success; a failure only means a heavier file."""
    script = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                          'shrink_textures.py')
    try:
        out = subprocess.run([sys.executable.replace('blender', 'python3')
                              if False else 'python3', script, path],
                             capture_output=True, text=True, timeout=600)
        if out.returncode == 0:
            print('STEP 6:', out.stdout.strip())
            return True
        print('STEP 6: skipped (', out.stderr.strip()[-160:], ')')
    except Exception as exc:
        print('STEP 6: skipped (', exc, ')')
    return False


def main():
    args = argv_after_dashes()
    if len(args) < 2:
        print('USAGE: -- IN.glb OUT.glb')
        return
    src, dst = args[0], args[1]
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=src)
    print('STEP 1: imported', src)

    n = drop_decor()
    print('STEP 2: dropped', n, 'decor roots')
    drop_flat_showcase_plates()
    drop_stray_geometry()
    print('STEP 3: splitting wheels')
    try:
        sc = split_wheels()
        print('  split', sc, 'wheel meshes')
    except Exception as e:
        print('  WHEEL_SPLIT_FAIL', e)

    print('STEP 4: decimating to the tri budget')
    decimate_bodies()
    print('STEP 4b: merging meshes per material')
    merge_by_material()
    print('STEP 4c: fixing normals')
    fix_normals()

    obs = [o for o in bpy.context.scene.objects if o.type == 'MESH']
    s, size, axis = norm_root(obs)
    print('STEP 5: normalised scale=%.5f size=%.2f x %.2f x %.2f (long axis=%d)'
          % (s, size[0], size[1], size[2], axis))

    # export_apply=True would flatten the Wheel* empties away, so keep the
    # node hierarchy: the game looks wheels up by name.
    bpy.ops.export_scene.gltf(filepath=dst, export_format='GLB',
                              export_apply=False,
                              export_yup=True)
    print('STEP 6: wrote', dst)
    # STEP 6: shrink the texture atlas. Sketchfab exports ship 2K-4K maps
    # that cost 5-7 MB per car and 100+ MB of VRAM once a field of twelve
    # is on screen; 512 px is indistinguishable at gameplay distance.
    #
    # Blender's bundled Python has no PIL, so the shrink runs through the
    # system interpreter, which does. A failure here is not fatal: the car
    # still works, it is just heavier.
    shrink_textures(dst)
    for o in bpy.context.scene.objects:
        if o.name.startswith('Wheel'):
            print('  WHEEL_NODE', o.name, 'children=', len(o.children))


main()