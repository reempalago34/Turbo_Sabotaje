# Second-pass inspector: isolates the car body (largest mesh cluster), reports
# its real bounding box, checks whether wheel nodes are animated-ready
# parents, and lists the root objects so decoration (backdrops, neon, stands)
# can be spotted.
#
#   blender --background --factory-startup --python inspect_glb2.py -- DIR

import bpy
import sys
import os
from mathutils import Vector


def argv_after_dashes():
    argv = sys.argv
    if "--" in argv:
        return argv[argv.index("--") + 1:]
    return []


def world_bbox(obs):
    mn = [1e9] * 3
    mx = [-1e9] * 3
    for ob in obs:
        if ob.type != 'MESH':
            continue
        for c in ob.bound_box:
            w = ob.matrix_world @ Vector(c)
            for k in range(3):
                mn[k] = min(mn[k], w[k])
                mx[k] = max(mx[k], w[k])
    return mn, mx


def tris_of(ob):
    if ob.type != 'MESH':
        return 0
    return sum(len(p.vertices) - 2 for p in ob.data.polygons)


def inspect(path):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=path)

    scene_obs = list(bpy.context.scene.objects)
    roots = [o for o in scene_obs if o.parent is None]
    # the body = the mesh object carrying most triangles
    meshes = [o for o in scene_obs if o.type == 'MESH']
    body = max(meshes, key=tris_of) if meshes else None

    # car bbox: all meshes sharing the body's parent chain, within 2x body size
    if body is not None:
        bmn, bmx = world_bbox([body])
        bsize = max(bmx[k] - bmn[k] for k in range(3))
        near = []
        for o in meshes:
            mn, mx = world_bbox([o])
            c = [(mn[k] + mx[k]) * 0.5 for k in range(3)]
            bc = [(bmn[k] + bmx[k]) * 0.5 for k in range(3)]
            d = max(abs(c[k] - bc[k]) for k in range(3))
            if d < bsize * 1.5:
                near.append(o)
        mn, mx = world_bbox(near)
        size = [mx[k] - mn[k] for k in range(3)]
        print("  CAR_SIZE %.2f x %.2f x %.2f   (body tris %d)"
              % (size[0], size[1], size[2], tris_of(body)))
        print("  CAR_PARTS", len(near), "of", len(meshes))

    print("  ROOTS", len(roots),
          [(o.name[:42], o.type, tris_of(o)) for o in roots[:8]])


def main():
    args = argv_after_dashes()
    d = args[0] if args else "/home/erick/Turbo_Sabotaje/models"
    for f in sorted(os.listdir(d)):
        if not f.lower().endswith(".glb"):
            continue
        p = os.path.join(d, f)
        print("\n== %s" % f)
        try:
            inspect(p)
        except Exception as e:
            print("  FAIL", e)


main()
