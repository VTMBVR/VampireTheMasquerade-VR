"""Register physical weapon meshes to fitted poses of the original Alyx gloves."""
import copy,json,math,re
from pathlib import Path
import numpy as np
from build_jeanette_face import read_smd,lua
from grip_surface_math import triangles,signed_distance
from prepare_asylum_models import class_blocks
from prepare_jeanette_skirt import kv3


def rotation(angles):
    p,y,r=np.radians(angles);cp,sp=np.cos(p),np.sin(p);cy,sy=np.cos(y),np.sin(y);cr,sr=np.cos(r),np.sin(r)
    return np.array([[cp*cy,sr*sp*cy-cr*sy,cr*sp*cy+sr*sy],
                     [cp*sy,sr*sp*sy+cr*cy,cr*sp*sy-sr*cy],[-sp,sr*cp,cr*cp]])


def section(mesh,z):
    hits=[]
    for face in mesh:
        for a,b in zip(face,np.roll(face,-1,axis=0)):
            if abs(a[2]-b[2])<1e-10:continue
            t=(z-a[2])/(b[2]-a[2])
            if 0<=t<=1:hits.append(a+(b-a)*t)
    if len(hits)<4:return None
    points=np.array(hits)
    return (points.min(0)+points.max(0))/2,np.ptp(points,axis=0)


def fit_pose(mesh,center,diameter,angles,curves,sphere=False,registration=None):
    r=rotation(angles)@(np.eye(3)if registration is None else registration)
    axis=r.T@np.array([0.,0.,1.])
    def span(row):
        delta=np.array(row['tips']['thumb'])-row['tips']['middle']
        if not sphere:delta-=axis*delta.dot(axis)
        return float(np.linalg.norm(delta))
    pair=next(((a,b)for a,b in zip(curves,curves[1:])if(span(a)-diameter)*(span(b)-diameter)<=0),None)
    if pair:
        a,b=pair;fraction=(span(a)-diameter)/(span(a)-span(b))
        target=(np.array(a['tips']['thumb'])+a['tips']['middle'])*(1-fraction)/2
        target+=(np.array(b['tips']['thumb'])+b['tips']['middle'])*fraction/2
    else:
        closest=min(curves,key=lambda row:abs(span(row)-diameter))
        target=(np.array(closest['tips']['thumb'])+closest['tips']['middle'])/2
    mount=center-r@target
    fingers={};contacts={}
    for name in ('thumb','index','middle','ring','pinky'):
        samples=[(row['curl'],mount+r@np.array(row['tips'][name]))for row in curves]
        distances=[signed_distance(p,mesh)for _,p in samples]
        crossing=next((i for i in range(len(samples)-1)if distances[i]>=0 and distances[i+1]<=0),None)
        if crossing is not None:
            curl_a,p=samples[crossing];curl_b,q=samples[crossing+1];lo,hi=0.,1.
            for _ in range(20):
                fraction=(lo+hi)/2
                if signed_distance(p+(q-p)*fraction,mesh)>=0:lo=fraction
                else:hi=fraction
            fingers[name]=float(curl_a+(curl_b-curl_a)*lo)
            contacts[name]=dict(reached=True,distance=float(signed_distance(p+(q-p)*lo,mesh)))
        else:
            i=min(range(len(samples)),key=lambda j:abs(distances[j]))
            fingers[name]=float(samples[i][0]);contacts[name]=dict(reached=False,distance=float(distances[i]))
    return mount,fingers,contacts,pair is not None


def power_pose(extent,angles,curves,joint_curves,enclose=True,registration=None):
    """Put the handle inside the finger loop, with phalange clearance.

    The original Alyx sequences and sampled joint trajectories provide the
    anatomy. A fingertip-only fit instead produces a pinch on thin handles.
    """
    radii=extent[:2]/2
    r=rotation(angles)@(np.eye(3)if registration is None else registration)
    xx,zz=np.meshgrid(np.linspace(radii[0]-.7,radii[0]+.3,41),np.linspace(-.5,1.,61))
    centers=np.stack([xx.ravel(),np.zeros(xx.size),zz.ravel()],axis=1)
    options=[]
    for sequence in ('idle','cylinder_idle','grab'):
        js=sorted((v for v in joint_curves if v['sequence']==sequence),key=lambda v:v['curl'])
        ts=sorted((v for v in curves if v['sequence']==sequence),key=lambda v:v['curl'])
        assert len(js)==len(ts)==21,'Incomplete native hand calibration'
        curls={};clearances={}
        for name in ('index','middle','ring','pinky','thumb'):
            lines=np.array([j['joints'][name]+[t['tips'][name]]for j,t in zip(js,ts)])
            q=np.einsum('ij,cknj->ckni',r,lines[None,:,:,:]-centers[:,None,None,:])[:,:,:,:2]/(radii+.15)
            start=q[:,:,:-1];direction=np.diff(q,axis=2)
            fraction=np.clip(-np.sum(start*direction,axis=3)/np.maximum(1e-12,np.sum(direction*direction,axis=3)),0,1)
            distance=np.linalg.norm(start+direction*fraction[:,:,:,None],axis=3).min(axis=2)
            following=np.roll(q,-1,axis=2)
            winding=np.abs(np.arctan2(q[:,:,:,0]*following[:,:,:,1]-q[:,:,:,1]*following[:,:,:,0],np.sum(q*following,axis=3)).sum(axis=2))
            arca=q[:,:,:-1];arcb=q[:,:,1:]
            arc=np.abs(np.arctan2(arca[:,:,:,0]*arcb[:,:,:,1]-arca[:,:,:,1]*arcb[:,:,:,0],np.sum(arca*arcb,axis=3)).sum(axis=2))
            wrap=winding>np.pi if enclose else arc>np.pi*.55
            valid=(distance>=1.)&(wrap if name!='thumb'else True)
            values=np.array([j['curl']for j in js])[None,:]
            curls[name]=np.where(valid,values,-1).max(axis=1)
            clearances[name]=distance
        values=np.stack([curls[name]for name in ('index','middle','ring','pinky')],axis=1)
        score=values.mean(axis=1)+values.min(axis=1)*.3
        score-=np.abs(centers[:,0]-(radii[0]-.5))*.08+np.abs(centers[:,2]-.3)*.03
        score=np.where((values.min(axis=1)>=.4)&(curls['thumb']>=.4),score,-100)
        i=int(np.argmax(score))
        if score[i]<0:continue
        selected={name:float(v[i])for name,v in curls.items()}
        clearance={name:float(clearances[name][i,round(curl*20)])for name,curl in selected.items()}
        options.append(dict(sequence=sequence,center=centers[i],curls=selected,
                            clearance=clearance,score=float(score[i]),enclosed=enclose))
    if options:return max(options,key=lambda v:v['score'])
    # A thick shaft cannot fit entirely inside a closed finger polygon. It
    # still takes a palm grip: the phalanges wrap around its sides, with the
    # thumb opposed, rather than pinching the shaft with the fingertips.
    return power_pose(extent,angles,curves,joint_curves,False,registration)if enclose else None


def fist_pose(mesh,angles,curves,joint_curves,registration=None):
    """Keep a knuckle guard immediately in front of the closed fist."""
    joints=next(v for v in joint_curves if v['sequence']=='idle'and v['curl']==1.)
    tips=next(v for v in curves if v['sequence']=='idle'and v['curl']==1.)
    points=[]
    for name in ('thumb','index','middle','ring','pinky'):
        chain=np.array(joints['joints'][name]+[tips['tips'][name]])
        for a,b in zip(chain,chain[1:]):
            points.extend(a+(b-a)*t for t in np.linspace(0,1,5))
    points=np.array(points);r=rotation(angles)@(np.eye(3)if registration is None else registration)
    for advance in np.arange(1.,3.01,.025):
        center=np.array([0.,0.,advance]);source=(points-center)@r.T
        distances=[signed_distance(p,mesh)for p in source]
        if min(distances)>=.20:
            return dict(sequence='idle',center=center,
                curls={n:1. for n in ('thumb','index','middle','ring','pinky')},
                clearance=dict(knuckleGuard=float(min(distances))/.20),score=1.,enclosed=True)
    raise ValueError('The closed fist cannot clear the knuckle guard')


def prepare(root):
    root=Path(root)
    source=root/'scripts/weapons/hand_grip_calibration.json'
    calibration=json.loads(source.read_text(encoding='utf8'))
    catalog=json.loads((root/'scripts/weapons/arsenal.json').read_text(encoding='utf8'))
    result=dict(hands=calibration['hands'],models={})
    audit=[]
    # The initial training sword is a separate, older asset in the map.
    from prepare_melee import MODEL as initial_sword
    models=catalog['weapons']+[dict(id='initial_katana',kind='melee',
        mechanics=dict(grip='tool'),gripModels=[initial_sword])]
    for row in models:
        if row['kind']=='gun':continue
        for variant,relative in enumerate(row['gripModels']):
            path=root/relative;text=path.read_text(encoding='utf8')
            render=next(class_blocks(text,'RenderMeshFile'))
            filename=re.search(r'filename\s*=\s*"([^"]+)"',render)[1]
            mesh=triangles(root/filename)
            selected=section(mesh,0.)
            if row['kind']=='grenade':
                z=mesh[:,:,2];candidates=[section(mesh,value)for value in np.linspace(z.min()+.1,z.max()-.1,50)]
                selected=max((v for v in candidates if v is not None),key=lambda v:float(v[1][0]*v[1][1]))
            if selected is None:raise ValueError('No usable handle section: '+row['id'])
            center,extent=selected;diameter=float(max(extent[:2]))
            model={}
            for side in ('right','left'):
                registration=rotation(calibration['hands'][side].get('palmRotation',[0.,0.,0.]))
                seq='grab'if row['kind']=='grenade'else'cylinder_idle'
                data=sorted((v for v in calibration['curves'][side]if v['sequence']==seq),key=lambda v:v['curl'])
                angles=[0.,0.,0. if row['mechanics']['grip']=='fist'else 90.]
                if variant==1:angles[2]-=8.
                elif variant==2:angles[2]+=8.
                power=None
                if row['kind']=='melee':
                    if row['mechanics']['grip']=='fist':
                        power=fist_pose(mesh,angles,calibration['curves'][side],calibration['jointCurves'][side],registration)
                    else:
                        power=power_pose(extent,angles,calibration['curves'][side],calibration['jointCurves'][side],registration=registration)
                        if not power and variant:
                            # Preserve a distinct tilted preset while reducing
                            # its angle enough to keep the shaft in the palm.
                            for tilt in (6.,4.,2.):
                                candidate=[0.,0.,90.+(-tilt if variant==1 else tilt)]
                                power=power_pose(extent,candidate,calibration['curves'][side],calibration['jointCurves'][side],registration=registration)
                                if power:angles=candidate;break
                if power:
                    seq=power['sequence'];curls=power['curls']
                    mount=(np.zeros(3)if row['mechanics']['grip']=='fist'else center)-(rotation(angles)@registration)@power['center']
                    contacts={name:dict(phalangeClearanceRatio=value)for name,value in power['clearance'].items()}
                    bracket=True
                else:mount,curls,contacts,bracket=fit_pose(mesh,center,diameter,angles,data,row['kind']=='grenade',registration)
                model[side]=dict(sequence=seq,curls=curls,mount=mount.tolist(),angles=angles)
                for block in list(class_blocks(text,'Attachment')):
                    if '"vr_controller_held_'+side+'"'in block:
                        replacement=re.sub(r'relative_origin\s*=\s*\[[^\]]+\]',
                            'relative_origin = ['+', '.join(map(str,mount.tolist()))+']',block)
                        replacement=re.sub(r'relative_angles\s*=\s*\[[^\]]+\]',
                            'relative_angles = ['+', '.join(map(str,angles))+']',replacement)
                        text=text.replace(block,replacement)
                audit.append(dict(id=row['id'],variant=variant,side=side,diameter=diameter,
                                  grasp='power'if power else('body'if row['kind']=='grenade'else'open'),
                                  enclosed=bool(power and power['enclosed']),
                                  spanBracket=bracket,contacts=contacts))
            path.write_text(text,encoding='utf8')
            result['models'][relative]=model
            print('GRIP_FIT',row['id'],variant,flush=True)
    (root/'scripts/weapons/grip_fit_audit.json').write_text(json.dumps(audit,indent=2),encoding='utf8')
    (root/'scripts/vscripts/weapon_grip_data.lua').write_text('-- Generated fitted hand poses.\nreturn '+lua(result)+'\n',encoding='utf8')
    return dict(models=len(result['models']),hands=2)


if __name__=='__main__':print(prepare(Path(__file__).resolve().parents[1]))
