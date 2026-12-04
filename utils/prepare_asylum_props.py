"""Restore Asylum props affected by the old packed-vertex SMD exporter."""
import argparse
import json
from pathlib import Path
import re

from bloodlines_assets import Assets, write_json
from bloodlines_mesh import reference_smd
from prepare_asylum_models import class_blocks
from prepare_jeanette_skirt import kv3

MODELS = (
    'furniture/bartable/bartable', 'furniture/bookend/bookend',
    'furniture/chair_executive/chair_executive', 'furniture/chair_newage/chair',
    'furniture/coffeetable1/chanttbl', 'furniture/divider/divider',
    'furniture/mask/mask', 'furniture/microphone/microphone',
    'furniture/mirrormetal/mirrormetal',
    'furniture/paintings/jeanettethereseroom/painting05',
    'furniture/papasan/papasan', 'structural/doorknoba/drknobantique',
    'structural/doorknoba/drknobantiquel', 'structural/vesuvius/bar',
    'theater/stage_light',
)
# Their previous nearly flat meshes also produced invalid furniture collision.
COLLISION = {'chair_executive', 'chair', 'chanttbl', 'divider', 'papasan'}


def vertices(path):
    text=path.read_text(encoding='utf8').split('triangles',1)[1]
    return [list(map(float,line.split()[1:9])) for line in text.splitlines()
            if re.match(r'^\s*\d+\s+[-\d]',line)]


def prepare(root, assets):
    report={};resources=[]
    for name in MODELS:
        relative='models/scenery/'+name
        model=root/(relative+'.vmdl')
        text=model.read_text(encoding='utf-8-sig')
        folder=Path(relative).parent
        shared=sum((Path('models/scenery')/n).parent==folder for n in MODELS)>1
        mesh=folder/(Path(relative).name+'_asylum_reference.smd' if shared else 'asylum_reference.smd')
        source=relative+'.mdl'
        result=reference_smd(assets,source,root/mesh,default_body=True)
        points=vertices(root/mesh)
        assert points and all(.99<sum(n*n for n in p[3:6])<1.01 for p in points),source
        bounds=[[min(p[i] for p in points),max(p[i] for p in points)] for i in range(3)]
        remaps={m.lower() for m in re.findall(r'from\s*=\s*"([^"]+)"',text)}
        used={line.strip().lower() for line in (root/mesh).read_text(encoding='utf8').split('triangles',1)[1].splitlines()
              if line.strip() and line.strip()!='end' and not re.match(r'^\s*\d+\s',line)}
        assert all(material+'.vmat' in remaps for material in used),source+' material mismatch: '+str(used-remaps)
        blocks=list(class_blocks(text,'RenderMeshFile'))
        assert len(blocks)==1,source+' needs an explicit render mesh selection'
        replacement=re.sub(r'filename\s*=\s*"[^"]+"','filename="'+mesh.as_posix()+'"',blocks[0])
        text=text.replace(blocks[0],replacement)
        if Path(relative).name in COLLISION:
            old=next(class_blocks(text,'PhysicsShapeList'),None)
            physics=kv3(dict(_class='PhysicsShapeList',children=[dict(_class='PhysicsMeshFile',
                name='furniture_collision',parent_bone='static_prop',surface_prop='prop.wood_furniture',
                collision_prop='default',recenter_on_parent_bone=False,offset_origin=[0.,0.,0.],
                offset_angles=[0.,0.,0.],filename=mesh.as_posix(),import_scale=1.,
                maxMeshVertices=0,qemError=0.,import_filter=dict(exclude_by_default=False,exception_list=[]))]))
            if old:text=text.replace(old,physics)
            else:
                at=text.index('[',text.index('children'))+1
                text=text[:at]+physics+',\n'+text[at:]
        model.write_text(text,encoding='utf8')
        report[relative+'.vmdl']=dict(source=source,mesh=mesh.as_posix(),bounds=bounds,
            triangles=result['triangles'],materials=result['materials'],sourceHash=assets.reads[source]['sha256'],
            collisionRebuilt=Path(relative).name in COLLISION)
        resources.append(relative+'.vmdl')
    directory=root/'scripts/dialogue/asylum'
    write_json(directory/'prop_preparation.json',report)
    write_json(directory/'prop_resources.json',resources)
    return report


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--bloodlines-root',type=Path,required=True)
    args=parser.parse_args()
    result=prepare(Path(__file__).resolve().parents[1],Assets(args.bloodlines_root))
    print(json.dumps({'restoredProps':len(result),'triangles':sum(e['triangles'] for e in result.values())}))
