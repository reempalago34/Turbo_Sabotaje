# Inspects every GLB in a directory and prints a report: triangle count,
# bounding box (metres), material count, and the node tree (to spot whether
# the wheels are separate named nodes, which the game needs to spin them).
#
#   blender --background --factory-startup --python inspect_glb.py -- DIR

import bpy
import sys
import os


def argv_after_dashes():
    argv = sys.argv
    if "--" in argv:
        return argv[argv.index("--") + 1:]
    return []


def inspect(path):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    try:
        bpy.ops.import_scene.gltf(filepath=path)
    except Exception as e:
        print("  IMPORT_FAIL", e)
        return

    tris = 0
    verts = 0
    meshes = 0
    mn = [1e9] * 3
    mx = [-1e9] * 3
    mats = set()
    names = []
    for ob in bpy.context.scene.objects:
        names.append(ob.name)
        if ob.type != 'MESH':
            continue
        meshes += 1
        me = ob.data
        verts += len(me.vertices)
        tris += sum(len(p.vertices) - 2 for p in me.polygons)
        for m in me.materials:
            if m:
                mats.add(m.name.split('.')[0])
        for corner in ob.bound_box:
            w = ob.matrix_world @ __import__("mathutils").Vector(corner)
            for k in range(3):
                mn[k] = min(mn[k], w[k])
                mx[k] = max(mx[k], w[k])

    size = [mx[k] - mn[k] for k in range(3)]
    print("OBJECTS", len(names), "MESHES", meshes)
    print("TRIANGLES", tris, "VERTS", verts)
    print("SIZE_XYZ %.2f %.2f %.2f" % (size[0], size[1], size[2]))
    print("MATERIALS %d %s" % (len(mats), sorted(mats)[:14]))
    wheel_like = [n for n in names
                  if any(k in n.lower() for k in
                         ("wheel", "rim", "tyre", "tire", "rueda", "llanta"))]
    print("WHEEL_NODES %d %s" % (len(wheel_like), wheel_like[:12]))
    print("ALL_NODES", names[:40])


def main():
    args = argv_after_dashes()
    d = args[0] if args else "/home/erick/Turbo_Sabotaje/models"
    files = sorted(f for f in os.listdir(d) if f.lower().endswith(".glb"))
    for f in files:
        p = os.path.join(d, f)
        print("\n================ %s (%.1f MB)" % (f, os.path.getsize(p) / 1e6))
        inspect(p)


main()
