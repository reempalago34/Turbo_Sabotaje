import bpy, math, sys
from mathutils import Vector
src = sys.argv[sys.argv.index('--')+1]
out = sys.argv[sys.argv.index('--')+2]
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=src)
sc = bpy.context.scene
sc.render.engine = 'CYCLES'; sc.cycles.samples = 32; sc.cycles.use_denoising = True
sc.render.resolution_x = 900; sc.render.resolution_y = 500
sc.view_settings.view_transform = 'AgX'
w = bpy.data.worlds.new('W'); w.use_nodes = True
bg = w.node_tree.nodes['Background']
bg.inputs[0].default_value = (0.45,0.50,0.58,1.0); bg.inputs[1].default_value = 0.55
sc.world = w
sun = bpy.data.objects.new('Sun', bpy.data.lights.new('Sun','SUN'))
sun.data.energy = 2.5; sun.data.angle = math.radians(14)
sun.rotation_euler = (math.radians(52),0,math.radians(-45))
sc.collection.objects.link(sun)
fill = bpy.data.objects.new('Fill', bpy.data.lights.new('Fill','AREA'))
fill.data.energy = 700; fill.data.size = 8
fill.location = (5,-6,4); fill.rotation_euler = (math.radians(55),0,math.radians(40))
sc.collection.objects.link(fill)
g = bpy.data.meshes.new('Floor')
g.from_pydata([(-20,-20,0),(20,-20,0),(20,20,0),(-20,20,0)],[],[(0,1,2,3)])
g.update()
gm = bpy.data.materials.new('F'); gm.use_nodes=True
gm.node_tree.nodes['Principled BSDF'].inputs['Base Color'].default_value=(0.18,0.18,0.19,1)
gm.node_tree.nodes['Principled BSDF'].inputs['Roughness'].default_value=0.8
g.materials.append(gm)
sc.collection.objects.link(bpy.data.objects.new('Floor', g))
cam = bpy.data.objects.new('Cam', bpy.data.cameras.new('Cam'))
cam.data.lens = 45
cam.location = Vector((-5.4, -6.2, 2.1))
tgt = Vector((0,0,0.65))
cam.rotation_euler = (tgt-cam.location).to_track_quat('-Z','Y').to_euler()
sc.collection.objects.link(cam); sc.camera = cam
sc.render.filepath = out
bpy.ops.render.render(write_still=True)
print('OK')
