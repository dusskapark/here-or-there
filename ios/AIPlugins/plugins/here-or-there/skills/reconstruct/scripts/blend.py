"""Build an editable, layered Blender source from the sanitized native GLB."""
import os,sys,json,struct,threading,time
from pathlib import Path
def watch(parent):
    while True:
        time.sleep(1)
        if os.getppid()!=parent: os._exit(1)
threading.Thread(target=watch,args=(os.getppid(),),daemon=True).start()
import bpy
import numpy as np
bpy.ops.wm.read_factory_settings(use_empty=True)
scene=bpy.context.scene
scene.unit_settings.system="METRIC"
blob=Path("model.glb").read_bytes()
n=struct.unpack_from("<I",blob,12)[0]
doc=json.loads(blob[20:20+n])
data=memoryview(blob)[28+n:]
groups={}
for node in doc["nodes"]:
    name=node["name"]
    layer=node["extras"]["layer"]
    if layer not in groups:
        group=bpy.data.collections.new(layer)
        scene.collection.children.link(group)
        groups[layer]=group
    primitive=doc["meshes"][node["mesh"]]["primitives"][0]
    def array(key):
        a=doc['accessors'][key]
        v=doc['bufferViews'][a['bufferView']]
        return v['byteOffset'],a['count']
    offset,count=array(primitive['attributes']['POSITION'])
    raw=np.frombuffer(data,dtype='<f4',count=count*10,offset=offset).reshape(-1,10)
    vertices=np.stack([raw[:,0],-raw[:,2],raw[:,1]],axis=1)
    offset,count=array(primitive['indices'])
    faces=np.frombuffer(data,dtype='<u4',count=count,offset=offset).reshape(-1,3)
    mesh=bpy.data.meshes.new(name)
    mesh.from_pydata(vertices.tolist(),[],faces.tolist())
    mesh.update()
    colors=mesh.color_attributes.new(name='Finish',type='FLOAT_COLOR',domain='POINT')
    colors.data.foreach_set("color",raw[:,6:10].copy().ravel())
    mat=bpy.data.materials.new(name+" finish")
    mat.use_nodes=True
    mat.diffuse_color=tuple(map(float,raw[:,6:10].mean(axis=0)))
    tree=mat.node_tree
    shader=tree.nodes.get("Principled BSDF")
    vc=tree.nodes.new("ShaderNodeVertexColor")
    vc.layer_name='Finish'
    tree.links.new(vc.outputs["Color"],shader.inputs["Base Color"])
    tree.links.new(vc.outputs["Alpha"],shader.inputs["Alpha"])
    shader.inputs['Roughness'].default_value=.63
    mesh.materials.append(mat)
    obj=bpy.data.objects.new(name,mesh)
    groups[layer].objects.link(obj)
    obj["layer"]=layer
    if layer in ('upper','loft','loftProps'): obj.hide_render=True
for group in groups.values():
    if group.name in ("upper","loft","loftProps"):group.hide_viewport=True
world=bpy.data.worlds.new("Diffuse daylight")
scene.world=world
world.use_nodes=True
world.node_tree.nodes.get("Background").inputs['Color'].default_value=(.86,.91,1,1)
lamp=bpy.data.lights.new("Sun","SUN")
lamp.energy=2
lamp.angle=.18
sun=bpy.data.objects.new("Sun",lamp)
sun.rotation_euler=(.48,-.38,.16)
scene.collection.objects.link(sun)
from mathutils import Vector
points=np.array([v for o in scene.objects if o.type=='MESH' for v in o.bound_box])
center=Vector(((points.min(axis=0)+points.max(axis=0))/2).tolist())
camera=bpy.data.cameras.new("Overview")
camera.type='ORTHO'
camera.ortho_scale=float(np.linalg.norm(np.ptp(points,axis=0)))*1.06
cam=bpy.data.objects.new("Overview",camera)
scene.collection.objects.link(cam)
cam.location=center+Vector((.65,-1,1.4))*camera.ortho_scale
cam.rotation_euler=(center-cam.location).to_track_quat('-Z','Y').to_euler()
scene.camera=cam
scene.render.engine='CYCLES'
scene.cycles.samples=12
scene.render.resolution_x=1280
scene.render.resolution_y=1152
scene.render.resolution_percentage=100
bpy.ops.wm.save_as_mainfile(filepath=str(Path('Home.blend').resolve()),compress=True)
