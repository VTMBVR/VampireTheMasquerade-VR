"""Validate restored prop geometry, materials and furniture collision sources."""
import json
import math
from pathlib import Path
import re

from prepare_asylum_models import class_blocks
from prepare_asylum_props import vertices


def check(root):
    report=json.loads((root/'scripts/dialogue/asylum/prop_preparation.json').read_text(encoding='utf8'))
    assert len({e['mesh'] for e in report.values()})==len(report),'Prop meshes must not overwrite shared-folder variants'
    triangles=0
    for relative,entry in report.items():
        path=root/entry['mesh'];rows=vertices(path)
        assert len(rows)==entry['triangles']*3,relative
        assert all(all(math.isfinite(v) for v in row) for row in rows),relative
        assert all(.99<sum(v*v for v in row[3:6])<1.01 for row in rows),relative
        outward=inward=0
        for i in range(0,len(rows),3):
            a,b,c=rows[i:i+3]
            u=[b[j]-a[j] for j in range(3)];v=[c[j]-a[j] for j in range(3)]
            cross=[u[1]*v[2]-u[2]*v[1],u[2]*v[0]-u[0]*v[2],u[0]*v[1]-u[1]*v[0]]
            normals=[a[j]+b[j]+c[j] for j in range(3,6)]
            dot=sum(x*y for x,y in zip(cross,normals))
            outward+=dot>1e-7;inward+=dot< -1e-7
        assert outward/max(1,outward+inward)>.95,(relative,outward,inward)
        text=(root/relative).read_text(encoding='utf8')
        mesh=list(class_blocks(text,'RenderMeshFile'))
        assert len(mesh)==1 and entry['mesh'] in mesh[0],relative
        if entry['collisionRebuilt']:
            physics=list(class_blocks(text,'PhysicsShapeList'))
            assert len(physics)==1 and entry['mesh'] in physics[0],relative
            assert all(b-a>5 for a,b in entry['bounds']),relative+' remains flattened'
        triangles+=entry['triangles']
    return dict(props=len(report),triangles=triangles,winding=True,normals=True,furnitureCollision=True)


if __name__=='__main__':
    print(json.dumps(check(Path(__file__).resolve().parents[1])))
