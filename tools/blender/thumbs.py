# Renders a 3/4 front thumbnail of every GLB in a folder, auto-normalising the
# model first (scale to a 4.5 m car, drop stray decor such as the 2 m icosphere
# or flat ground planes). Also prints the normalisation factor found.
#
#   blender --background --factory-startup --python thumbs.py -- DIR OUTDIR

import bpy
import sys
import os
import math
from mathutils import Vector

DECOR_NAMES = ("icosphere", "ground", "plane", "floor", "backdrop", "skydome",
               "circle", "cylind", "shadow", "base_plate", "stand")


def argv_after_dashes():
    argv = sys.argv
    if "--" in argv:
        return argv[argv.index("--") + 1:]
    return []


def tris_of(ob):
    if ob.type != 'MESH':
        return 0
    return sum(len(p.vertices) - 2 for p in ob.data.polygons)


def obj_bbox(ob):
    m = ob.matrix_world
    mn = [1e9] * 3
    mx = [-1e9] * 3
    for v in ob.data.vertices:
        w = m @ v.co
        for k in range(3):
            mn[k] = min(mn[k], w[k])
            mx[k] = max(mx[k], w[k])
    return mn, mx


def car_objects():
    """Meshes belonging to the car: anchored on the tri-heaviest mesh, decor
    removed by name, then everything intersecting an expanded anchor box."""
    meshes = [o for o in bpy.context.scene.objects if o.type == 'MESH']
    meshes = [o for o in meshes
              if not any(k in o.name.lower() for k in DECOR_NAMES)]
    if not meshes:
        return []
    body = max(meshes, key=tris_of)
    bmn, bmx = obj_bbox(body)
    dim = max(bmx[k] - bmn[k] for k in range(3))
    pad = dim * 0.9
    # drop big flat sheets: grounds, shadow blobs, backdrops
    keep = []
    for o in meshes:
        mn, mx = obj_bbox(o)
        sx, sy, sz = (mx[0] - mn[0], mx[1] - mn[1], mx[2] - mn[2])
        flat = sz < 0.02 * max(sx, sy) and max(sx, sy) > 1.6 * dim
        if not flat:
            keep.append(o)
    meshes = keep
    pick = []
    for o in meshes:
        mn, mx = obj_bbox(o)
        ok = all(mn[k] <= bmx[k] + pad and mx[k] >= bmn[k] - pad
                 for k in range(3))
        if ok:
            pick.append(o)
    return pick


def normalise(obs, target_len=4.50):
    """Uniformly scale + centre the car so its longest horizontal axis is
    `target_len`, with the wheels on z=0."""
    mn = [1e9] * 3
    mx = [-1e9] * 3
    for o in obs:
        omn, omx = obj_bbox(o)
        for k in range(3):
            mn[k] = min(mn[k], omn[k])
            mx[k] = max(mx[k], omx[k])
    size = [mx[k] - mn[k] for k in range(3)]
    # glTF import leaves the car length along Y in Blender's Z-up space
    longest = max(size[0], size[1])
    s = target_len / max(longest, 1e-9)
    # an empty acts as the normalisation root
    root = bpy.data.objects.new("NormRoot", None)
    bpy.context.scene.collection.objects.link(root)
    root.scale = (s, s, s)
    cx = (mn[0] + mx[0]) * 0.5
    cz = (mn[2] + mx[2]) * 0.5
    root.location = (-cx * s, -mn[1] * s, -mn[2] * s)
    for o in obs:
        if o.parent is None:
            o.parent = root
            o.matrix_parent_inverse = root.matrix_world.inverted()
    return s, [x * s for x in size]


def setup_render(w=520, h=320, samples=24):
    sc = bpy.context.scene
    sc.render.engine = 'CYCLES'
    sc.cycles.samples = samples
    sc.cycles.use_denoising = True
    sc.render.resolution_x = w
    sc.render.resolution_y = h
    sc.render.film_transparent = False
    try:
        sc.view_settings.view_transform = 'AgX'
    except Exception:
        pass

    w_ = bpy.data.worlds.new("W")
    w_.use_nodes = True
    bg = w_.node_tree.nodes["Background"]
    bg.inputs[0].default_value = (0.42, 0.47, 0.55, 1.0)
    bg.inputs[1].default_value = 0.6
    sc.world = w_

    sun = bpy.data.objects.new("Sun", bpy.data.lights.new("Sun", 'SUN'))
    sun.data.energy = 3.0
    sun.data.angle = math.radians(12)
    sun.rotation_euler = (math.radians(52), 0.0, math.radians(-40))
    sc.collection.objects.link(sun)

    fill = bpy.data.objects.new("Fill", bpy.data.lights.new("Fill", 'AREA'))
    fill.data.energy = 900
    fill.data.size = 8
    fill.location = (5.5, -5.5, 4.0)
    fill.rotation_euler = (math.radians(58), 0, math.radians(45))
    sc.collection.objects.link(fill)

    g = bpy.data.meshes.new("Floor")
    g.from_pydata([(-20, -20, 0), (20, -20, 0), (20, 20, 0), (-20, 20, 0)],
                  [], [(0, 1, 2, 3)])
    g.update()
    go = bpy.data.objects.new("Floor", g)
    go.data.materials.append(_grey())
    sc.collection.objects.link(go)

    cam = bpy.data.objects.new("Cam", bpy.data.cameras.new("Cam"))
    cam.data.lens = 52
    # 3/4 front: the cars face -Y after glTF import on most exporters, so the
    # camera sits front-left of the model's -Y side
    cam.location = Vector((-4.6, -5.6, 2.05))
    tgt = Vector((0.0, 0.0, 0.60))
    cam.rotation_euler = (tgt - cam.location).to_track_quat('-Z', 'Y').to_euler()
    sc.collection.objects.link(cam)
    sc.camera = cam


GREY = {}


def _grey():
    if "g" in GREY:
        return GREY["g"]
    m = bpy.data.materials.new("FloorMat")
    m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = (0.20, 0.20, 0.21, 1.0)
    b.inputs["Roughness"].default_value = 0.75
    GREY["g"] = m
    return m


def main():
    args = argv_after_dashes()
    src = args[0] if args else "/home/erick/Turbo_Sabotaje/models"
    out = args[1] if len(args) > 1 else "/tmp/thumbs"
    os.makedirs(out, exist_ok=True)
    for f in sorted(os.listdir(src)):
        if not f.lower().endswith(".glb"):
            continue
        bpy.ops.wm.read_factory_settings(use_empty=True)
        GREY.clear()   # read_factory_settings() invalidates cached datablocks
        try:
            bpy.ops.import_scene.gltf(filepath=os.path.join(src, f))
        except Exception as e:
            print("IMPORT_FAIL", f, e)
            continue
        obs = car_objects()
        if not obs:
            print("NO_CAR_OBJECTS", f)
            continue
        before = sum(tris_of(o) for o in obs)
        s, size = normalise(obs)
        print("NORM %-58s scale=%.4f  size=%.2fx%.2fx%.2f tris=%d"
              % (f, s, size[0], size[1], size[2], before))
        setup_render()
        png = os.path.join(out, os.path.splitext(f)[0][:46] + ".png")
        bpy.context.scene.render.filepath = png
        bpy.ops.render.render(write_still=True)
        print("THUMB", png)


main()
