"""Compact inventory silhouettes built from the armory's existing model sources."""
from pathlib import Path
import json
import numpy as np
from build_jeanette_face import read_smd
from prepare_jeanette_skirt import kv3
from weapon_parts import smd


def intervals(triangles, z):
    """Intersect the side projection with a horizontal scanline."""
    lo, hi = triangles[:, :, 1].min(1), triangles[:, :, 1].max(1)
    edges = triangles[(lo <= z) & (z < hi)]
    if not len(edges):
        return []
    a, b = edges, np.roll(edges, 1, axis=1)
    live = (a[:, :, 1] > z) != (b[:, :, 1] > z)
    with np.errstate(divide='ignore', invalid='ignore'):
        x = a[:, :, 0] + (z-a[:, :, 1])*(b[:, :, 0]-a[:, :, 0])/(b[:, :, 1]-a[:, :, 1])
    points = sorted(zip(np.where(live, x, np.inf).min(1), np.where(live, x, -np.inf).max(1)))
    result = []
    for left, right in points:
        if not left < right:
            continue
        if result and left < result[-1][1] + .026:
            result[-1][1] = max(right, result[-1][1])
        else:
            result.append([left, right])
    return result


def shape(root, row):
    folder = Path(row['model']).parent
    meshes = [(folder/'body.smd', (0, 0, 0))]
    meshes.extend((Path(p['model']).with_suffix('.smd'), p['pivot']) for p in row['mechanics']['parts'])
    geometry = []
    for mesh, offset in meshes:
        _, _, vertices, faces = read_smd(root/mesh)
        positions = np.array([v[1][0] for v in vertices]) + offset
        geometry.append(positions[[f[1] for f in faces]])
    data = np.concatenate(geometry)[:, :, [0, 2]]
    low, high = data.min((0, 1)), data.max((0, 1))
    data -= (low+high)/2
    data *= min(3.75/(high-low)[0], 1.94/(high-low)[1])
    # The native panel reserves its lower area for Valve's two counters.
    data[:, :, 1] += .53
    vertices, faces = [], []
    bottom, top = data[:, :, 1].min(), data[:, :, 1].max()
    count = max(24, round((top-bottom)*52))
    step = (top-bottom)/count
    for i in range(count):
        y = bottom+i*step
        for a,b in intervals(data, y+step*.5):
            if b-a < .006:
                continue
            first = len(vertices)
            for ix, iz, u, v in [(a,y,0,0),(b,y,1,0),(b,y+step+.0005,1,1),(a,y+step+.0005,0,1)]:
                vertices.append(('symbol', ((.54,-ix,iz),(1.,0.,0.),(u,v),())))
            faces.extend([('symbol',(first,first+2,first+1)),('symbol',(first,first+3,first+2))])
    if len(faces)<18:
        raise ValueError(row['id'])
    return vertices, faces


def prepare(root):
    root=Path(root)
    folder=Path('models/weapons/arsenal/inventory')
    (root/folder).mkdir(parents=True,exist_ok=True)
    material=folder/'symbol.vmat'
    (root/material).write_text('''Layer0
{
    shader "vr_complex.vfx"
    F_RENDER_BACKFACES 1
    F_SELF_ILLUM 1
    TextureColor "[0.96 0.98 1.0 1.0]"
    TextureSelfIllumMask "[1.0 1.0 1.0 1.0]"
    g_flSelfIllumScale "1.0"
    g_flSelfIllumBrightness "0.0"
    g_flSelfIllumAlbedoFactor "1.0"
    g_vSelfIllumTint "[0.90 0.96 1.00 0.00]"
}
''',encoding='utf8')
    header=(root/'models/weapons/vr_katana/katana.vmdl').read_text(encoding='utf8').splitlines()[0]
    rows=json.loads((root/'scripts/weapons/arsenal.json').read_text(encoding='utf8'))['weapons']
    results={}
    for row in rows:
        if not row.get('nativeModel'):
            continue
        vertices,faces=shape(root,row)
        mesh=folder/(row['id']+'.smd')
        smd(root/mesh,vertices,faces)
        children=[
            dict(_class='RenderMeshList',children=[dict(_class='RenderMeshFile',filename=mesh.as_posix())]),
            dict(_class='MaterialGroupList',children=[dict(_class='DefaultMaterialGroup',
                 remaps=[{'from':'symbol.vmat','to':material.as_posix()}])])]
        doc=dict(rootNode=dict(_class='RootNode',children=children,model_archetype='',primary_associated_entity='',anim_graph_name=''))
        (root/mesh.with_suffix('.vmdl')).write_text(header+'\n'+kv3(doc)+'\n',encoding='utf8')
        results[row['id']]=len(faces)
    return results


if __name__=='__main__':
    print(prepare(Path(__file__).resolve().parents[1]))
