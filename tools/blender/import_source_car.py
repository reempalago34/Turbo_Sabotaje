import bpy, math, os, sys
from mathutils import Vector, Matrix

args = sys.argv[sys.argv.index('--') + 1:]
src, dst, mode = args
if src.lower().endswith('.blend'):
    bpy.ops.wm.open_mainfile(filepath=src)
elif src.lower().endswith('.obj'):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.wm.obj_import(filepath=src, forward_axis='NEGATIVE_Z', up_axis='Y')
else:
    raise RuntimeError('Unsupported source: ' + src)

for o in list(bpy.context.scene.objects):
    if o.type != 'MESH':
        if o.type == 'EMPTY':
            bpy.data.objects.remove(o, do_unlink=True)
        continue
    name = o.name.lower()
    remove = False
    if mode == 'mustang13':
        remove = name.startswith('light') or any(k in name for k in ('studio light', 'alights', 'background drape', 'plane', 'door panel gap', 'bonnet gaps'))
    elif mode == 'audir8':
        # The source blend includes a small studio rig made from generic
        # primitives. The planes export as large white cards and the cylinders
        # become long spikes in the game. Match whole object names here so the
        # real roof object ("Audi Dachplane") and the car's actual panels stay.
        remove = (name in {
            'plane', 'plane.001', 'plane.002', 'plane.003', 'plane.004',
            'cube', 'cube.001', 'cylinder', 'cylinder.001',
        } or any(k in name for k in ('guide', 'audi schwarz')))
    elif mode == 'mustanggt':
        remove = False
    if remove:
        bpy.data.objects.remove(o, do_unlink=True)

obs = [o for o in bpy.context.scene.objects if o.type == 'MESH' and len(o.data.polygons)]
if not obs:
    raise RuntimeError('No vehicle meshes')

# The Mustang GT OBJ is one mesh object with more than a hundred materials.
# Split it by material first so the game converter does not mistake the full
# car mesh for one wheel just because wheel materials are among its slots.
if mode == 'mustanggt' and len(obs) == 1:
    bpy.ops.object.select_all(action='DESELECT')
    source = obs[0]
    source.select_set(True)
    bpy.context.view_layer.objects.active = source
    bpy.ops.object.mode_set(mode='EDIT')
    bpy.ops.mesh.select_all(action='SELECT')
    bpy.ops.mesh.separate(type='MATERIAL')
    bpy.ops.object.mode_set(mode='OBJECT')
    obs = [o for o in bpy.context.scene.objects if o.type == 'MESH' and len(o.data.polygons)]

# Rotate Z-up blend sources with their long axis on X into the converter's
# expected longitudinal Y axis. Retain their original materials and geometry.
if mode in ('mustang13', 'audir8'):
    bounds = []
    for axis in range(3):
        vals = [(o.matrix_world @ v.co)[axis] for o in obs for v in o.data.vertices]
        bounds.append((min(vals), max(vals)))
    dims = [hi-lo for lo,hi in bounds]
    long_axis = max((0,1), key=lambda i:dims[i])
    if long_axis == 0:
        front_keys = ('grill', 'front bumper', 'fronlicht', 'frontlight')
        candidates = [o for o in obs if any(k in o.name.lower() for k in front_keys)]
        if not candidates:
            candidates = sorted(obs, key=lambda o: sum(len(p.vertices) for p in o.data.polygons), reverse=True)[:1]
        mid_x = (bounds[0][0] + bounds[0][1]) * .5
        front_x = sum(o.matrix_world.translation.x for o in candidates) / len(candidates)
        angle = -math.pi/2 if front_x > mid_x else math.pi/2
        center = Vector(((bounds[0][0]+bounds[0][1])*.5, (bounds[1][0]+bounds[1][1])*.5, (bounds[2][0]+bounds[2][1])*.5))
        rot = Matrix.Rotation(angle, 4, 'Z')
        for o in obs:
            o.matrix_world = Matrix.Translation(center) @ rot @ Matrix.Translation(-center) @ o.matrix_world
    if mode == 'audir8':
        # Convertible roof is a separate material; original model is Z-up.
        pass
elif mode == 'mustanggt':
    # OBJ source uses Y-up with its longitudinal axis on Z. Convert its
    # coordinate frame to Blender's Z-up, longitudinal Y frame.
    rot = Matrix.Rotation(-math.pi/2, 4, 'X')
    for o in obs:
        o.matrix_world = rot @ o.matrix_world

# Translate legacy diffuse/specular values into glTF PBR materials so a 2.79-era
# Blender/OBJ source does not export as untextured white in Godot.
for mat in bpy.data.materials:
    original = mat.diffuse_color[:]
    old_metal = getattr(mat, 'metallic', 0.0)
    old_rough = getattr(mat, 'roughness', 0.5)
    if not mat.use_nodes:
        mat.use_nodes = True
    principled = next((n for n in mat.node_tree.nodes if n.type == 'BSDF_PRINCIPLED'), None)
    if principled is None:
        principled = mat.node_tree.nodes.new('ShaderNodeBsdfPrincipled')
        output = next((n for n in mat.node_tree.nodes if n.type == 'OUTPUT_MATERIAL'), None)
        if output is None:
            output = mat.node_tree.nodes.new('ShaderNodeOutputMaterial')
        mat.node_tree.links.new(principled.outputs['BSDF'], output.inputs['Surface'])
    principled.inputs['Base Color'].default_value = original
    principled.inputs['Metallic'].default_value = old_metal
    principled.inputs['Roughness'].default_value = old_rough

print('SOURCE', mode, 'meshes', len(obs), 'triangles', sum(sum(len(p.vertices)-2 for p in o.data.polygons) for o in obs))
bpy.ops.export_scene.gltf(filepath=dst, export_format='GLB', export_apply=False, export_yup=True)
