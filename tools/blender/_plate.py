import bpy, math, sys
from mathutils import Vector
argv = sys.argv[sys.argv.index('--')+1:]
paths, out = argv[:-1], argv[-1]
bpy.ops.wm.read_factory_settings(use_empty=True)
gap = 3.4; n = len(paths)
before = set(bpy.data.objects.keys())
for i, p in enumerate(paths):
    bpy.ops.import_scene.gltf(filepath=p)
    new = [bpy.data.objects[k] for k in bpy.data.objects.keys() if k not in before]
    before = set(bpy.data.objects.keys())
    roots = [o for o in new if o.parent is None]
    dx = -gap*(n-1)/2.0 + gap*i
    for r in roots:
        r.location.x += dx
sc = bpy.context.scene
w = bpy.data.worlds.new('W'); w.use_nodes = True
bg = w.node_tree.nodes['Background']
bg.inputs[0].default_value = (0.60, 0.64, 0.70, 1); bg.inputs[1].default_value = 1.1
sc.world = w
sun = bpy.data.objects.new('Sun', bpy.data.lights.new('Sun','SUN'))
sun.data.energy = 3.6; sun.data.angle = math.radians(6)
sun.rotation_euler = (math.radians(48), 0, math.radians(-38))
sc.collection.objects.link(sun)
fill = bpy.data.objects.new('Fill', bpy.data.lights.new('Fill','AREA'))
fill.data.energy = 4000; fill.data.size = 30
fill.location = (0, 11, 10); fill.rotation_euler = (math.radians(42), 0, 0)
sc.collection.objects.link(fill)
cam_data = bpy.data.cameras.new('Cam'); cam_data.lens = 50
cam = bpy.data.objects.new('Cam', cam_data); sc.collection.objects.link(cam); sc.camera = cam
cam.location = Vector((0, -46.0, 15.5))
tgt = Vector((0, 0, 0.55))
cam.rotation_euler = (tgt - cam.location).to_track_quat('-Z','Y').to_euler()
# floor
mesh = bpy.data.meshes.new('Floor')
mesh.from_pydata([(-60,-60,0),(60,-60,0),(60,60,0),(-60,60,0)], [], [(0,1,2,3)])
mat = bpy.data.materials.new('FloorMat'); mat.use_nodes = True
bsdf = mat.node_tree.nodes['Principled BSDF']
bsdf.inputs['Base Color'].default_value = (0.42, 0.44, 0.47, 1)
bsdf.inputs['Roughness'].default_value = 0.85
mesh.materials.append(mat)
floor = bpy.data.objects.new('Floor', mesh); sc.collection.objects.link(floor)
sc.render.engine = 'CYCLES'; sc.cycles.samples = 64; sc.cycles.use_denoising = True
sc.render.resolution_x = 2000; sc.render.resolution_y = 620
sc.view_settings.view_transform = 'AgX'
sc.render.filepath = out
bpy.ops.render.render(write_still=True)
print('OK')
