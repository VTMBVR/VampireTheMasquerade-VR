"""Import the original katana as a physics prop with a handle-only hand pose."""
import argparse
from pathlib import Path
import re
import struct
import tempfile

from bloodlines_assets import Assets, write_json
from bloodlines_mesh import reference_smd
from build_jeanette_face import read_smd
from prepare_dialogue_art import texture
from prepare_jeanette_skirt import kv3

MODEL = 'models/weapons/vr_katana/katana.vmdl'
TABLE = 'models/weapons/vr_katana/display_table.vmdl'


def prepare_bench(root):
    """Wide, solid work surface at the existing map entity's 18-inch origin."""
    root=Path(root);folder=Path(TABLE).parent
    lines=['version 1','nodes','0 "static_prop" -1','end','skeleton','time 0','0 0 0 0 0 0 0','end','triangles']
    def box(lo,hi):
        p=[(x,y,z)for x in(lo[0],hi[0])for y in(lo[1],hi[1])for z in(lo[2],hi[2])]
        for face,normal in [((0,1,3,2),(-1,0,0)),((4,6,7,5),(1,0,0)),
                            ((0,4,5,1),(0,-1,0)),((2,3,7,6),(0,1,0)),
                            ((0,2,6,4),(0,0,-1)),((1,5,7,3),(0,0,1))]:
            for tri in((0,1,2),(0,2,3)):
                lines.append('bench')
                for j in tri:
                    v=p[face[j]];lines.append('0 '+' '.join(map(str,(*v,*normal,v[0]/32,v[1]/32)))+' 1 0 1')
    box((-64,-32,16),(64,32,18))
    for x in(-59,56):
        for y in(-27,24):box((x,y,-18),(x+3,y+3,16))
    # Low edges catch loose rounds, leaving the player's front edge open.
    box((-64,-32,18),(-62,32,20));box((62,-32,18),(64,32,20));box((-62,-32,18),(62,-30,20))
    mesh=folder/'display_table.smd';(root/mesh).write_text('\n'.join(lines+['end'])+'\n',encoding='utf8')
    material=folder/'display_table.vmat'
    (root/material).write_text('Layer0\n{shader "vr_complex.vfx" TextureColor "[0.12 0.15 0.17 1]" g_flRoughnessScaleFactor "0.85"}\n',encoding='utf8')
    header=(root/MODEL).read_text(encoding='utf8').splitlines()[0]
    doc=dict(rootNode=dict(_class='RootNode',model_archetype='static_prop_model',primary_associated_entity='prop_static',anim_graph_name='',children=[
        dict(_class='RenderMeshList',children=[dict(_class='RenderMeshFile',filename=mesh.as_posix())]),
        dict(_class='MaterialGroupList',children=[dict(_class='DefaultMaterialGroup',remaps=[{'from':'bench.vmat','to':material.as_posix()}])]),
        dict(_class='PhysicsShapeList',children=[dict(_class='PhysicsMeshFile',name='bench_collision',filename=mesh.as_posix(),parent_bone='static_prop',surface_prop='prop.wood_furniture',import_scale=1.,recenter_on_parent_bone=False)])]))
    (root/TABLE).write_text(header+'\n'+kv3(doc)+'\n',encoding='utf8')
    return TABLE


def prepare(root, assets):
    initial_reads=set(assets.reads)
    folder = Path(MODEL).parent
    (root/folder/'materials').mkdir(parents=True, exist_ok=True)
    original = 'models/weapons/katana/world/g_katana.mdl'
    with tempfile.TemporaryDirectory(prefix='vtmbvr-katana-') as temporary:
        native = Path(temporary)/'native.smd'
        info = reference_smd(assets, original, native)
        _, _, vertices, triangles = read_smd(native)
    # Native Z=-17 is the middle of the wrapped handle. Keep the blade upright
    # along local +Z, and put the prop origin at the grip rather than its blade.
    mesh = folder/'reference.smd'
    lines = ['version 1', 'nodes', '0 "static_prop" -1', 'end',
             'skeleton', 'time 0', '0 0 0 0 0 0 0', 'end', 'triangles']
    for material, indices in triangles:
        lines.append(material)
        for i in indices:
            position, normal, uv, _ = vertices[i][1]
            values = [position[0], position[1], position[2]+17, *normal, *uv]
            lines.append('0 '+' '.join(format(v, '.9g') for v in values)+' 1 0 1')
    lines.append('end')
    (root/mesh).write_text('\n'.join(lines)+'\n', encoding='utf8')
    raw = assets.read(original)
    count, offset = struct.unpack_from('<2i', raw, 300)
    directories = []
    for i in range(count):
        at = struct.unpack_from('<i', raw, offset+i*4)[0]
        directories.append(raw[at:raw.index(b'\0', at)].decode().replace('\\', '/').strip('/'))
    remaps = []
    for material in sorted({m for m, _ in triangles}):
        key = material.lower()
        source = next(('materials/'+d+'/'+key+'.vmt').lower() for d in directories
                      if ('materials/'+d+'/'+key+'.vmt').lower() in assets.entries)
        vmt = assets.read(source).decode('cp1252')
        stem = re.search(r'"?\$basetexture"?\s+"([^"]+)"', vmt, re.I)[1]
        image = texture(assets, stem.lower().replace('\\', '/'))
        color = folder/'materials'/(key+'_color.png')
        image.save(root/color)
        target = folder/'materials'/(key+'.vmat')
        metal = 'blade' in key or 'fitting' in key or 'tsubla' in key
        (root/target).write_text('Layer0\n{\n\tshader "vr_complex.vfx"\n'
            '\tTextureColor "'+color.as_posix()+'"\n\tF_SPECULAR 1\n'
            '\tg_flMetalness "'+('0.8' if metal else '0')+'"\n'
            '\tg_flRoughnessScaleFactor "'+('0.55' if metal else '0.9')+'"\n}\n', encoding='utf8')
        remaps.append(dict(from_=key+'.vmat', to=target.as_posix()))
    attachments = [dict(_class='Attachment', name=name, parent_bone='static_prop',
                        relative_origin=point, relative_angles=[0., 0., 0.])
                   for name, point in [('hand_attachment', [0., 0., 0.]),
                       ('blade_base', [-.35, .15, 8.6]), ('blade_tip', [-.35, .15, 40.2])]]
    attachments += [dict(_class='Attachment',name='vr_controller_held_'+side,parent_bone='static_prop',
                         relative_origin=[0.,0.,0.],relative_angles=[0.,0.,90.])for side in('left','right')]
    game = [dict(_class='GenericGameData', game_class='prop_data',
                 game_keys={'base':'Item.Small', 'health':-1., 'spawn_motion_disabled':False}),
            dict(_class='GenericGameData', game_class='handpose_data', game_keys={
                'handpose_bone':'', 'handpose_model':'models/props/max/handposes/handpose_grabpole.vmdl',
                'allow_procedural_handpose':False, 'global_pose_template':False}),
            dict(_class='GenericGameData', game_class='hand_pose_pair', game_keys={
                'sequence':'idle', 'conform_fingers':True,
                'origin_left':[1.67617,-.356001,0.], 'angles_left':[-33.4747,113.155,-122.313],
                'origin_right':[1.67617,.356001,0.], 'angles_right':[-33.4747,-113.155,122.313],
                'max_distance':4., 'finger_thumb':.74, 'finger_pinky':.58,
                'finger_ring':.58, 'finger_middle':.55, 'finger_index':.53,
                'has_extent':False, 'has_rotation':True,
                'rotation_axis0':[0.,0.,6.], 'rotation_axis1':[0.,0.,-6.],
                'pivot_min':0., 'pivot_max':0., 'pose_special_type':'0', 'allow_flip':False,
                'rotation_min':50., 'rotation_max':50.})]
    shapes = [dict(_class='PhysicsShapeCapsule', parent_bone='static_prop', surface_prop='wood',
                   radius=.65, point0=[0.,0.,-5.8], point1=[0.,0.,5.8]),
              dict(_class='PhysicsShapeBox', parent_bone='static_prop', surface_prop='metal',
                   origin=[0.,0.,7.3], angles=[0.,0.,0.], dimensions=[3.1,3.8,.35]),
              dict(_class='PhysicsShapeBox', parent_bone='static_prop', surface_prop='metal',
                   origin=[-.35,.15,24.4], angles=[0.,0.,0.], dimensions=[1.2,.22,31.7])]
    doc = dict(rootNode=dict(_class='RootNode', children=[
        dict(_class='RenderMeshList', children=[dict(_class='RenderMeshFile', filename=mesh.as_posix(), import_scale=1.)]),
        dict(_class='MaterialGroupList', children=[dict(_class='DefaultMaterialGroup',
             remaps=[{'from':m['from_'], 'to':m['to']} for m in remaps])]),
        dict(_class='AttachmentList', children=attachments),
        dict(_class='PhysicsShapeList', children=shapes), dict(_class='GameDataList', children=game)],
        model_archetype='physics_prop_model', primary_associated_entity='prop_physics', anim_graph_name=''))
    header=(root/'models/character/npc/common/sabbat_henchman/sabbat_henchman.vmdl').read_text(encoding='utf8').splitlines()[0]
    (root/MODEL).write_text(header+'\n'+kv3(doc)+'\n', encoding='utf8')
    prepare_bench(root)
    write_json(root/folder/'import.json',dict(source=original, geometry=info, grip=[0,0,0],
               bladeBase=attachments[1]['relative_origin'], bladeTip=attachments[2]['relative_origin'],
               sources={k:v for k,v in assets.reads.items() if k not in initial_reads or k==original}))
    return MODEL


if __name__ == '__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--bloodlines-root',type=Path,required=True)
    args=parser.parse_args()
    print(prepare(Path(__file__).resolve().parents[1],Assets(args.bloodlines_root)))
