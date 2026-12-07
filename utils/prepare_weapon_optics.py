"""A native func_monitor scope surface with a camera and an authored reticle."""
import math
from pathlib import Path
from prepare_jeanette_skirt import kv3


def mount_heights(root):
    """Fit both saddles to the actual unscoped rifle, instead of floating feet."""
    mesh=root/'models/weapons/arsenal/remington_m_700/body.smd'
    if not mesh.is_file():return [-2.82,-1.55]
    from prepare_melee import read_smd
    _,_,vertices,triangles=read_smd(mesh)
    heights=[]
    for x in (1.5,4.):
        hits=[]
        for _,face in triangles:
            a,b,c=[vertices[i][1][0]for i in face]
            determinant=(b[1]-c[1])*(a[0]-c[0])+(c[0]-b[0])*(a[1]-c[1])
            if abs(determinant)<1e-9:continue
            u=((b[1]-c[1])*(x-c[0])+(c[0]-b[0])*(.5-c[1]))/determinant
            v=((c[1]-a[1])*(x-c[0])+(a[0]-c[0])*(.5-c[1]))/determinant
            if u>=-1e-6 and v>=-1e-6 and u+v<=1.000001:hits.append(a[2]*u+b[2]*v+c[2]*(1-u-v))
        if not hits:raise ValueError('Scope mount has no receiver surface below it: '+str(x))
        heights.append(max(hits)-4.-.06)
    return heights


def prepare(root):
    folder=Path('models/weapons/arsenal/optics');(root/folder).mkdir(parents=True,exist_ok=True)
    lines=['version 1','nodes','0 "static_prop" -1','end','skeleton','time 0','0 0 0 0 0 0 0','end','triangles']
    # A conventional circular eyecup hides the square render target's corners.
    # Keep the camera brush simple, convex and editable in Hammer.
    for i in range(48):
        a=i*2*math.pi/48;b=(i+1)*2*math.pi/48
        for x0,x1,r0,r1 in [(-.025,-.025,.62,.92),(-.025,.16,.92,.92),(-.025,.16,.62,.62)]:
            points=[(x0,math.cos(a)*r0,math.sin(a)*r0),(x0,math.cos(b)*r0,math.sin(b)*r0),
                    (x1,math.cos(b)*r1,math.sin(b)*r1),(x1,math.cos(a)*r1,math.sin(a)*r1)]
            for face in [(0,2,1),(0,3,2),(1,2,0),(2,3,0)]:
                lines.append('reticle')
                for n in face:
                    x,y,z=points[n];lines.append(f'0 {x} {y} {z} -1 0 0 0 0 1 0 1')
    # A physical etched reticle does not depend on monitor shader vignette inputs.
    for y0,y1,z0,z1 in [(-.52,-.07,-.006,.006),(.07,.52,-.006,.006),
                        (-.006,.006,-.52,-.07),(-.006,.006,.07,.52),(-.009,.009,-.009,.009)]:
        points=[(-.03,y0,z0),(-.03,y1,z0),(-.03,y1,z1),(-.03,y0,z1)]
        for face in [(0,2,1),(0,3,2),(1,2,0),(2,3,0)]:
            lines.append('reticle')
            for n in face:
                x,y,z=points[n];lines.append(f'0 {x} {y} {z} -1 0 0 0 0 1 0 1')
    (root/folder/'lens.smd').write_text('\n'.join(lines+['end'])+'\n')
    header=(root/'models/weapons/vr_katana/katana.vmdl').read_text().splitlines()[0]
    def doc(name,mesh,remaps):
        path=folder/(name+'.vmdl');(root/path).write_text(header+'\n'+kv3(dict(rootNode=dict(_class='RootNode',children=[
            dict(_class='RenderMeshList',children=[dict(_class='RenderMeshFile',filename=mesh)]),
            dict(_class='MaterialGroupList',children=[dict(_class='DefaultMaterialGroup',remaps=remaps)])],
            model_archetype='generic_prop_model',primary_associated_entity='prop_dynamic',anim_graph_name='')))+'\n')
        return path.as_posix()
    remaps=[{'from':'reticle.vmat','to':(folder/'housing.vmat').as_posix()}]
    lens=doc('lens',(folder/'lens.smd').as_posix(),remaps)
    small=[]
    for line in lines+['end']:
        fields=line.split()
        if len(fields)==12:
            fields[2]=str(float(fields[2])*.72);fields[3]=str(float(fields[3])*.72);line=' '.join(fields)
        small.append(line)
    (root/folder/'lens_small.smd').write_text('\n'.join(small)+'\n')
    lens_small=doc('lens_small',(folder/'lens_small.smd').as_posix(),remaps)
    # The original unscoped hunting rifle receives a visible small optic rather
    # than an unexplained floating image. The same neutral housing can be used
    # on the other rifles without remodelling their original receiver geometry.
    shell=['version 1','nodes','0 "static_prop" -1','end','skeleton','time 0','0 0 0 0 0 0 0','end','triangles']
    for i in range(24):
        a=i*2*math.pi/24;b=(i+1)*2*math.pi/24
        for x0,x1,r0,r1 in [(0,4.5,.76,.76),(-.06,.12,.8,.8),(4.4,4.7,.8,.8),(.78,1.22,.90,.90),(3.28,3.72,.90,.90)]:
            p=[(x0,math.cos(a)*r0,math.sin(a)*r0),(x0,math.cos(b)*r0,math.sin(b)*r0),
               (x1,math.cos(b)*r1,math.sin(b)*r1),(x1,math.cos(a)*r1,math.sin(a)*r1)]
            for face in [(0,1,2),(0,2,3),(2,1,0),(3,2,0)]:
                shell.append('housing')
                for n in face:
                    x,y,z=p[n];shell.append(f'0 {x} {y} {z} 0 {y/.8} {z/.8} 0 0 1 0 1')
    def box(x0,x1,y0,y1,z0,z1):
        p=[(x0,y0,z0),(x1,y0,z0),(x1,y1,z0),(x0,y1,z0),
           (x0,y0,z1),(x1,y0,z1),(x1,y1,z1),(x0,y1,z1)]
        for face in [(0,2,1),(0,3,2),(4,5,6),(4,6,7),(0,1,5),(0,5,4),(1,2,6),(1,6,5),(2,3,7),(2,7,6),(3,0,4),(3,4,7)]:
            shell.append('housing')
            for n in face:
                xx,yy,zz=p[n];shell.append(f'0 {xx} {yy} {zz} 0 0 1 0 0 1 0 1')
    for x,bottom in zip((1.,3.5),mount_heights(root)):
        box(x-.2,x+.2,-.2,.2,bottom,-.72)
        box(x-.35,x+.35,-.35,.35,bottom-.03,bottom+.10)
    (root/folder/'housing.smd').write_text('\n'.join(shell+['end'])+'\n')
    (root/folder/'housing.vmat').write_text('Layer0\n{shader "vr_complex.vfx" TextureColor "[0.055 0.06 0.065 1]" F_SPECULAR 1 g_flMetalness "0.25" g_flRoughnessScaleFactor "0.65"}\n')
    housing=doc('housing',(folder/'housing.smd').as_posix(),[{'from':'housing.vmat','to':(folder/'housing.vmat').as_posix()}])
    return {'lens':lens,'lensSmall':lens_small,'housing':housing}


if __name__=='__main__':print(prepare(Path(__file__).resolve().parents[1]))
