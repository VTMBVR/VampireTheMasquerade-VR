"""Native hand-driven weapon parts, using the original skin weights/UVs."""
from collections import defaultdict
import copy
from pathlib import Path
import math
import numpy as np
from bloodlines_mesh import reference_smd
from build_jeanette_face import read_smd
from prepare_jeanette_skirt import kv3

KINDS={'thirtyeight':'revolver','colt_anaconda':'revolver','ithaca_m_37':'pump',
       'remington_m_700':'bolt','rem_m_700_bach':'bolt','crossbow':'crossbow',
       'crossbow_flaming':'crossbow','flamethrower':'tank','grenade_frag':'grenade'}
ROLES={
 'glock_17c':{'slide':'slide','mag':'magazine'},'deserteagle':{'slide':'slide','mag':'magazine'},
 'uzi':{'clip':'magazine','reload':'slide'},'steyr_aug':{'Object01':'magazine','Object02':'slide'},
 'ithaca_m_37':{'Box01':'pump'},'supershotgun':{'pump':'pump','reload':'slide','clip':'magazine'},
 'remington_m_700':{'bolt':'bolt'},'rem_m_700_bach':{'bolt':'bolt'},
 'crossbow':{'bolt':'loaded_bolt','Bone13':'cocking'},
 'flamethrower':{'tank':'tank'},'grenade_frag':{'Grip':'spoon','Pin':'pin'},
 'thirtyeight':{'Bone01':'cylinder','Bone02':'cylinder','Bone04':'cylinder','cylinder_release':'ejector','hammer':'hammer'},
 'colt_anaconda':{'Bone01':'cylinder','Bone02':'cylinder','Bone04':'cylinder','yoke':'cylinder','cylinder_release':'ejector','hammer':'hammer'}}


def mechanism_kind(identifier,source):
    # Plus reuses the crossbow inventory ID for a different model.
    if '/weapons/breath/'in source.replace('\\','/').casefold():return 'hinge'
    return KINDS.get(identifier,'magazine')


def role_mapping(identifier,source):
    source=source.replace('\\','/').casefold()
    if mechanism_kind(identifier,source)=='crossbow':
        # The original first-person bow uses different bone names: its 'bolt'
        # bone drives the receiver, while 'arm' actually drives the arrow.
        mapping={'arm':'loaded_bolt','Bone12':'cocking'}if '/view/'in source else ROLES['crossbow']
    else:mapping=ROLES.get(identifier,{})
    return {name.casefold():role for name,role in mapping.items()}


def dominant_bone(bones,vertices,face):
    scores=defaultdict(float)
    for i in face:
        for b,w in vertices[i][1][3]:scores[bones[b][1]]+=w
    return max(scores,key=scores.get)


def recover_crossbow_parts(root,assets,row,geometry,vertices,raw_vertices,raw_triangles,converted,groups,remaps,temporary):
    """Recover omitted/rebound parts from the game's other bow presentations.

    Registration uses receiver UV correspondences, so no hardcoded placement,
    cached export, or substitute projectile mesh is needed.
    """
    missing={role for role in ('loaded_bolt','cocking')if not groups.get(role)}
    if not missing:return
    from bloodlines_assets import text
    from bloodlines_kv import parse,blocks,values
    from prepare_arsenal import import_materials
    candidates=[]
    for definition in dict.fromkeys([row['sourceDefinition'],'vdata/items/item_w_crossbow.txt']):
        if definition not in assets.entries:continue
        values_=values(blocks(parse(text(assets.read(definition))),'WeaponData')[0])
        for key in ('wieldmodel_m','wieldmodel_f','viewmodel'):
            model=values_.get(key,'').lower().replace('\\','/')
            if model in assets.entries and model not in candidates:candidates.append(model)
    def signature(verts,face):return tuple(sorted(tuple(round(x,5)for x in verts[i][1][2])for i in face))
    by_uv=defaultdict(list)
    for raw,target in zip(raw_triangles,converted):by_uv[signature(raw_vertices,raw[1])].append(target)
    attempts=[]
    for number,model in enumerate(candidates):
        if model==geometry['source']:continue
        file=temporary/('crossbow-parts-'+str(number)+'.smd')
        reference_smd(assets,model,file,True);bones,_,source,triangles=read_smd(file)
        mapping=role_mapping(row['id'],model);roles=defaultdict(list);counts=defaultdict(int)
        for material,face in triangles:
            if material.lower()in('null','transparent'):continue
            bone=dominant_bone(bones,source,face);role=mapping.get(bone.casefold(),'body')
            roles[role].append((material,face))
            if role=='body':counts[bone]+=1
        wanted=missing&roles.keys()
        if not wanted or not counts:continue
        try:rotation,scale,offset,registration=uv_registration(source,vertices,max(counts,key=counts.get),bones)
        except ValueError as error:attempts.append(model+': '+str(error));continue
        transformed=[(m,(tuple(np.array(v[0])@rotation*scale+offset),tuple(np.array(v[1])@rotation),v[2],v[3]))for m,v in source]
        used=set();removed=set();added=0;materials=set()
        for role in sorted(wanted):
            for material,face in roles[role]:
                centroid=np.mean([transformed[i][1][0]for i in face],axis=0)
                matches=[t for t in by_uv[signature(source,face)]if tuple(t[1])not in used]
                target=min(matches,key=lambda t:float(np.linalg.norm(np.mean([vertices[i][1][0]for i in t[1]],axis=0)-centroid)))if matches else None
                if target and np.linalg.norm(np.mean([vertices[i][1][0]for i in target[1]],axis=0)-centroid)<.05:
                    used.add(tuple(target[1]));removed.add(tuple(target[1]));groups[role].append(target)
                else:
                    indices=[]
                    for i in face:indices.append(len(vertices));vertices.append(transformed[i])
                    groups[role].append((material,indices));materials.add(material.lower());added+=1
        groups['body']=[t for t in groups['body']if tuple(t[1])not in removed]
        known={r['from'].lower()for r in remaps}
        needed={m for m in materials if m+'.vmat'not in known}
        if needed:
            folder=Path('models/weapons/arsenal')/row['id']/'parts/recovered'
            remaps.extend(import_materials(root,assets,assets.read(model),needed,folder,row['id']))
        geometry.setdefault('recoveredParts',[]).append(dict(source=model,roles=sorted(wanted),addedTriangles=added,registration=registration))
        print('Recovered '+row['id']+' '+', '.join(sorted(wanted))+' from '+model,flush=True)
        missing-=wanted
        if not missing:return
    raise ValueError(row['id']+': missing crossbow parts '+', '.join(sorted(missing))+' in '+geometry['source']+
                     '; no compatible original presentation could restore them. '+ '; '.join(attempts))


def complete_string(vertices, groups):
    """Import the entire connected string rather than one side of its ribbon."""
    if not groups.get('cocking'):
        return
    def keys(face):
        return {tuple(np.round(vertices[i][1][0],5)) for i in face[1]}
    owned=set().union(*(keys(t) for t in groups['cocking']))
    # Some material seams have split indices. Only accept faces sharing
    # an edge and belonging to the same thin strip, including its end caps.
    candidates=groups['body']
    for _ in range(4):
        remaining=[]
        for face in candidates:
            points=keys(face)
            if len(owned & points)>=2 and all(any(np.linalg.norm(np.subtract(v,u))<.22 for u in owned) for v in points):
                groups['cocking'].append(face)
                owned.update(points)
            else:
                remaining.append(face)
        if len(remaining)==len(candidates):
            break
        candidates=remaining
    groups['body']=candidates


def smd(path,vertices,triangles,origin=(0,0,0),interact=False,string_draw=0.):
    header=['version 1','nodes','0 "static_prop" -1']
    if interact:header+=['1 "interact" 0']
    header+=['end','skeleton','time 0','0 0 0 0 0 0 0']
    if interact:header+=['1 0 0 0 0 0 0']
    header+=['end','triangles'];bone=1 if interact else 0
    for mat,indices in triangles:
        header.append(mat.lower())
        for i in indices:
            p,n,uv,_=vertices[i][1]
            p=np.array(p)-origin;weight=1.
            if string_draw:
                weight=max(0.,1.-abs(p[1])/14.5);p[0]+=string_draw*weight
            tail=f' 1 {bone} 1'if not string_draw else f' 2 0 {1-weight:.9g} 1 {weight:.9g}'
            header.append(str(bone)+' '+' '.join(format(float(v),'.9g')for v in [*p,*n,*uv])+tail)
    path.parent.mkdir(parents=True,exist_ok=True);path.write_text('\n'.join(header+['end'])+'\n',encoding='utf8')


def uv_registration(source,target,body_name,bones):
    def mapping(vertices,body=None):
        result=defaultdict(list)
        for _,v in vertices:
            if body and bones[max(v[3],key=lambda q:q[1])[0]][1]!=body:continue
            result[tuple(round(float(x),5)for x in v[2])].append(v[0])
        return result
    a,b=mapping(source,body_name),mapping(target)
    pairs=[(a[k][0],b[k][0])for k in a.keys()&b.keys()if len(a[k])==len(b[k])==1]
    if len(pairs)<20:raise ValueError('Insufficient original UV correspondences')
    p,q=map(np.array,zip(*pairs));pp=p-p.mean(0);qq=q-q.mean(0)
    u,_,v=np.linalg.svd(pp.T@qq);rotation=u@v
    if np.linalg.det(rotation)<0:u[:,-1]*=-1;rotation=u@v
    scale=float(np.sum((pp@rotation)*qq)/np.sum(pp*pp))
    shift=q.mean(0)-p.mean(0)@rotation*scale
    error=np.linalg.norm(p@rotation*scale+shift-q,axis=1)
    if np.median(error)>.05:raise ValueError('Original view/wield registration is inaccurate')
    return rotation,scale,shift,{'matches':len(pairs),'medianError':float(np.median(error)),'maximumError':float(max(error)),'scale':scale}


def family(row):
    if row['kind']=='grenade':return 'grenade'
    if row['id']=='chang_claw':return 'fist'
    if row['kind']=='melee':return 'knife'if row['id']in('knife','avamp_blade','chang_claw')else'tool'
    return 'pistol'if row['id']in('thirtyeight','colt_anaconda','glock_17c','deserteagle','mac_10','uzi')else'longgun'


def grip_data(kind,variant=0,center=(0,0,0)):
    pistol=kind=='pistol';small=kind in('pin','round');box=kind in('pistol','magazine','grenade')
    model='models/props/max/handposes/handpose_'+('grabbox'if box else'grabpole')+'.vmdl'
    if small:model='models/props/handposes/handpose_knob.vmdl'
    # Stock Alyx's grab-pole pose, rather than a flat hand whose procedural
    # finger traces can stop on the receiver's convex hull before closing.
    bend={'finger_thumb':1.,'finger_pinky':1.,'finger_ring':.862466,'finger_middle':.828545,'finger_index':.14 if pistol else .981311}
    if small:bend=dict(finger_thumb=.587302,finger_pinky=.48,finger_ring=.37,finger_middle=.382,finger_index=.441)
    offset=[0.,0.,0.];angle=[0.,0.,0.]
    if variant==1:angle[0]=8.;offset[2]=.35
    if variant==2:angle[0]=-8.;offset[2]=-.35
    keys={'sequence':'idle'if small else'cylinder_idle','conform_fingers':False,
        'origin_left':[center[0]-.711142+offset[0],center[1]+.633145,center[2]+offset[2]],
        'origin_right':[center[0]-.711142+offset[0],center[1]-.633145,center[2]+offset[2]],
        'angles_left':[-5.29975+angle[0],19.0938,-1.831319],
        'angles_right':[-5.29975+angle[0],-19.093801,1.831319],
        'max_distance':1.7 if small else(2.6 if pistol else 3.2),**bend,
        'has_extent':False,'has_rotation':False,'rotation_axis0':[0.,0.,3.],
        'rotation_axis1':[0.,0.,-3.],'rotation_min':0.,'rotation_max':0.,'allow_flip':False,
        'pivot_min':0.,'pivot_max':0.,'pose_special_type':'0'}
    return model,keys


def insertion_axis(vertices,triangles):
    """Find the shaft direction below the feed lips, rather than using world Z."""
    points=np.array([vertices[i][1][0]for _,face in triangles for i in face])
    top=points[:,2].max();height=float(np.ptp(points[:,2]))
    def section(z):
        hits=[]
        for _,face in triangles:
            p=[np.array(vertices[i][1][0])for i in face]
            for a,b in zip(p,p[1:]+p[:1]):
                if abs(b[2]-a[2])<1e-9:continue
                f=(z-a[2])/(b[2]-a[2])
                if 0<=f<=1:hits.append(a+(b-a)*f)
        xy=sorted({(round(float(p[0]),6),round(float(p[1]),6))for p in hits})
        if len(xy)<3:raise ValueError('Magazine has no closed neck cross-section')
        def cross(a,b,c):return(b[0]-a[0])*(c[1]-a[1])-(b[1]-a[1])*(c[0]-a[0])
        halves=[]
        for values in(xy,xy[::-1]):
            hull=[]
            for p in values:
                while len(hull)>1 and cross(hull[-2],hull[-1],p)<=0:hull.pop()
                hull.append(p)
            halves+=hull[:-1]
        area=x=y=0.
        for a,b in zip(halves,halves[1:]+halves[:1]):
            k=a[0]*b[1]-b[0]*a[1];area+=k;x+=(a[0]+b[0])*k;y+=(a[1]+b[1])*k
        if abs(area)<1e-9:raise ValueError('Magazine neck section is degenerate')
        return np.array([x/(3*area),y/(3*area),z])
    direction=section(top-height*.35)-section(top-height*.12)
    return direction/np.linalg.norm(direction)


def mounted_faces(vertices, body, group):
    """Reject staged animation geometry far outside the neutral model.

    Some viewmodels use the same bone for a visible part and a hidden copy.
    A hull over both disjoint islands would put part_grip in empty space.
    """
    points = np.array([v[1][0] for v in vertices])
    shell = points[[i for _, face in body for i in face]]
    low, high = shell.min(0), shell.max(0)
    margin = max(1., np.linalg.norm(high - low) * .15)
    result = []
    for material, face in group:
        tri = points[list(face)]
        if np.all(tri.max(0) >= low - margin) and np.all(tri.min(0) <= high + margin):
            result.append((material, face))
    if not result or len(result) < len(group) / 2:
        raise ValueError('Check registration of animated mesh against the body')
    return result


def component_groups(vertices,faces):
    """Connected surfaces, including duplicate vertices at UV seams."""
    def key(i):return tuple(round(x,4)for x in vertices[i][1][0])
    neighbors=defaultdict(set)
    for i,(_,tri)in enumerate(faces):
        for v in tri:neighbors[key(v)].add(i)
    remaining=set(range(len(faces)))
    while remaining:
        stack=[remaining.pop()];component=[]
        while stack:
            i=stack.pop();component.append(i)
            for v in faces[i][1]:
                adjacent=neighbors[key(v)] & remaining
                remaining.difference_update(adjacent);stack.extend(adjacent)
        yield sorted(component)


def braddock_control(assets,temporary,vertices,groups):
    # Transfer the viewmodel's animated pcube01 island to the wield mesh
    # by UV triangle. This preserves the other surfaces at the same height.
    def uv(vs,face):
        return tuple(sorted(tuple(round(x,5)for x in vs[i][1][2])for i in face))
    dest=temporary/'braddock_view.smd'
    reference_smd(assets,'models/weapons/submachine_mac10/view/v_submachine_mac10.mdl',dest,True)
    bones,_,source,faces=read_smd(dest)
    keys=[uv(source,t)for _,t in faces if dominant_bone(bones,source,t).casefold()=='pcube01']
    wanted=set(keys);body=groups['body']
    moving=[f for f in body if uv(vertices,f[1])in wanted]
    if not moving or len(moving)!=len(keys)or len(list(component_groups(vertices,moving)))!=1:
        raise ValueError('Braddock view/wield control registration is incomplete')
    groups['slide']=moving
    groups['body']=[f for f in body if uv(vertices,f[1])not in wanted]


def dragon_control(vertices,groups):
    # The patch binds most triangles to the root. Move the complete front
    # islands together, including both halves of the original Box01 mesh.
    faces=groups['body'];moving=set()
    for part in component_groups(vertices,faces):
        if min(vertices[v][1][0][0]for i in part for v in faces[i][1])>6.45:
            moving.update(part)
    if not moving or len(moving)==len(faces):
        raise ValueError("Dragon's Breath has no independent front assembly")
    groups['hinge']=[f for i,f in enumerate(faces)if i in moving]
    groups['body']=[f for i,f in enumerate(faces)if i not in moving]


# The two circular loops in the imported Dragon's Breath mesh share a
# nineteen-degree bind roll. Keep the rest frame intact and transform the
# animated frames back to mesh space after rotating in the level plane.
DRAGON_BIND_ROLL = 19.2


def hinge_angles(pitch, bind_roll):
    """SMD XYZ Euler components of Rx(-roll) Ry(pitch) Rx(roll)."""
    c,s=math.cos(bind_roll),math.sin(bind_roll)
    ct,st=math.cos(pitch),math.sin(pitch)
    return (math.atan2(c*s*(ct-1),c*c*ct+s*s),
            math.asin(c*st),math.atan2(-s*st,ct))


def part_model(root,folder,role,vertices,triangles,remaps,shift,rotation,grip_kind):
    indices=sorted({i for _,t in triangles for i in t});p=np.array([vertices[i][1][0]for i in indices])
    pivot=(p.min(0)+p.max(0))*.5
    gripPoint=[0.,0.,0.]
    if role=='hinge':
        pivot=np.array([9.35,.12,1.10])
        gripPoint=[4.8,-.16,-.07]
    axis=None
    if role in('magazine','tank'):
        axis=insertion_axis(vertices,triangles);shift=(axis*np.linalg.norm(shift)).tolist()
    draw=0.
    if role=='cocking':
        pivot=p[int(np.argmin(p[:,0]))].copy();draw=float(p[:,0].max()-p[:,0].min())
        pivot[0]+=draw;shift=[-draw,0.,0.]
    mesh=folder/(role+'.smd');smd(root/mesh,vertices,triangles,pivot,True,draw)
    anim=folder/(role+'_interact.smd')
    lines=['version 1','nodes','0 "static_prop" -1','1 "interact" 0','end','skeleton']
    frames=[(f,max(0.,(f-10)/20.),min(1.,f/10.))if role=='bolt'else(f,f/30.,f/30.)for f in range(31)]
    for time,move,turn in frames:
        values=[*[v*move for v in shift],*[math.radians(a)*turn for a in rotation]]
        if role=='hinge':
            values[3:]=hinge_angles(values[4],math.radians(DRAGON_BIND_ROLL))
        lines += ['time '+str(time),'0 0 0 0 0 0 0','1 '+' '.join(format(v,'.9g')for v in values)]
    (root/anim).write_text('\n'.join(lines+['end'])+'\n',encoding='utf8')
    pose,grip=grip_data(grip_kind);grip['parent_bone']='interact'
    header=(root/'models/weapons/vr_katana/katana.vmdl').read_text().splitlines()[0]
    # Keep the stationary parent: promoting interact to the root makes the
    # compiler extract its translation as locomotion instead of moving the part.
    attachments=[dict(_class='Attachment',name=name,parent_bone='interact',
                      relative_origin=gripPoint,relative_angles=[0.,0.,0.])for name in ('part_grip','hand_attachment')]
    if role=='hinge':
        attachments.extend(dict(_class='Attachment',name=name,parent_bone='interact',
                                relative_origin=pos,relative_angles=[0.,0.,0.])for name,pos in
                           [('part_socket',[-2.5,0.,1.45]),('part_axis',[-1.5,0.,1.45])])
    children=[dict(_class='BoneMarkupList',bone_cull_type='None',children=[]),
        dict(_class='RenderMeshList',children=[dict(_class='RenderMeshFile',filename=mesh.as_posix())]),
        dict(_class='MaterialGroupList',children=[dict(_class='DefaultMaterialGroup',remaps=remaps)]),
        dict(_class='AnimationList',children=[dict(_class='AnimFile',name='interact',source_filename=anim.as_posix(),
            framerate=30.,looping=False,fade_in_time=0.,fade_out_time=0.)]),
        dict(_class='AttachmentList',children=attachments),
        dict(_class='PhysicsShapeList',children=[dict(_class='PhysicsHullFile',name=role,parent_bone='interact',filename=mesh.as_posix(),
            surface_prop='metal',import_mode='SingleHull',maxHullVertices=32)]),
        dict(_class='GameDataList',children=[dict(_class='GenericGameData',game_class='prop_data',game_keys={'base':'Item.Small','health':-1.}),
            dict(_class='GenericGameData',game_class='handpose_data',game_keys={'handpose_model':pose,'handpose_bone':'interact','allow_procedural_handpose':False,'global_pose_template':False}),
            dict(_class='GenericGameData',game_class='hand_pose_pair',game_keys=grip)])]
    path=folder/(role+'.vmdl');(root/path).write_text(header+'\n'+kv3(dict(rootNode=dict(_class='RootNode',children=children,
        model_archetype='generic_prop_model',primary_associated_entity='prop_animinteractable',anim_graph_name='')))+'\n',encoding='utf8')
    loose_mesh=folder/(role+'_loose.smd');smd(root/loose_mesh,vertices,triangles,pivot)
    low,high=p.min(0)-pivot,p.max(0)-pivot
    upper=p[p[:,2]>=p[:,2].max()-.35].mean(0)-pivot
    lower=p[p[:,2]<=p[:,2].min()+.35].mean(0)-pivot
    if role=='loaded_bolt':
        upper=p[p[:,0]>=p[:,0].max()-.15].mean(0)-pivot
        lower=p[p[:,0]<=p[:,0].min()+.15].mean(0)-pivot
    if axis is not None:
        # A curved magazine's heel is not its insertion axis. These logical
        # direction anchors agree with both the motion path and receiver port.
        lower=upper+axis*np.linalg.norm(lower-upper)
    loose_children=copy.deepcopy(children);loose_children=[c for c in loose_children if c['_class']!='AnimationList']
    next(c for c in loose_children if c['_class']=='RenderMeshList')['children'][0]['filename']=loose_mesh.as_posix()
    for c in loose_children:
        if c['_class']=='AttachmentList':
            c['children']=[dict(_class='Attachment',name=n,parent_bone='static_prop',relative_origin=pos,relative_angles=[0.,0.,0.])
                for n,pos in [('hand_attachment',[0.,0.,0.]),('ammo_tip',upper.tolist()),('ammo_base',lower.tolist())]]
        elif c['_class']=='PhysicsShapeList':c['children'][0].update(parent_bone='static_prop',filename=loose_mesh.as_posix())
        elif c['_class']=='GameDataList':
            # Physics-held props consume model pose pairs directly; an
            # interactable's separate pose entity would compete with that pose.
            c['children']=[item for item in c['children']if item['game_class']!='handpose_data']
            for item in c['children']:
                if item['game_class']=='hand_pose_pair':item['game_keys']['parent_bone']=''
    loose=folder/(role+'_loose.vmdl');(root/loose).write_text(header+'\n'+kv3(dict(rootNode=dict(_class='RootNode',children=loose_children,
        model_archetype='physics_prop_model',primary_associated_entity='prop_physics',anim_graph_name='')))+'\n',encoding='utf8')
    return {'role':role,'model':path.as_posix(),'looseModel':loose.as_posix(),'pivot':pivot.tolist(),'travel':list(shift),'rotation':list(rotation),
        'tip':upper.tolist(),'base':lower.tolist(),'minimum':low.tolist(),'maximum':high.tolist(),
        'visualOnly':role in('spoon','loaded_bolt','hammer'),'return':role not in('cylinder','magazine','tank','pin','bolt','pump','cocking','hinge'),
        'triangles':len(triangles),'handpose':pose}


def cartridge(root,name,length,radius,shotgun=False):
    """A separate hand-sized cartridge, not the original inventory ammo box."""
    folder=Path('models/weapons/arsenal/shared')/name;vertices=[];triangles=[];segments=16
    sections=[(-length*.45,radius),(-length*.4,radius*.95),(length*.25,radius*.95),
              (length*.32,radius*.88),(length*.55,.02 if not shotgun else radius*.88)]
    for z,r in sections:
        for i in range(segments):
            a=i*2*math.pi/segments
            vertices.append(('brass',((r*math.cos(a),r*math.sin(a),z),(math.cos(a),math.sin(a),0.),(i/segments,z/length),((0,1.),))))
    for j in range(len(sections)-1):
        material='shell'if shotgun and j>0 else('copper'if j>2 else'brass')
        for i in range(segments):
            a=j*segments+i;b=j*segments+(i+1)%segments;c=b+segments;d=a+segments
            triangles += [(material,[a,b,c]),(material,[a,c,d])]
    # Close both ends; the cartridge must have a real convex collision hull.
    for end,reverse in [(0,True),(len(sections)-1,False)]:
        idx=len(vertices);vertices.append(('brass',((0.,0.,sections[end][0]),(0.,0.,-1. if reverse else 1.),(.5,.5),((0,1.),))))
        for i in range(segments):
            face=[idx,end*segments+i,end*segments+(i+1)%segments]
            triangles.append(('brass',face[::-1]if reverse else face))
    (root/folder).mkdir(parents=True,exist_ok=True);remaps=[]
    for mat,color in [('brass','0.63 0.43 0.15 1'),('copper','0.52 0.24 0.12 1'),('shell','0.55 0.035 0.025 1')]:
        path=folder/(mat+'.vmat');(root/path).write_text('Layer0\n{\n shader "vr_complex.vfx"\n TextureColor "['+color+']"\n F_SPECULAR 1\n g_flMetalness "0.55"\n g_flRoughnessScaleFactor "0.48"\n}\n')
        remaps.append({'from':mat+'.vmat','to':path.as_posix()})
    part=part_model(root,folder,'cartridge',vertices,triangles,remaps,[0.,0.,0.],[0.,0.,0.],'round')
    return part['looseModel']


def prepare(root,assets,row,geometry,remaps,temporary):
    folder=Path(row['model']).parent if 'model'in row else Path('models/weapons/arsenal')/row['id']
    mesh=folder/'reference.smd';_,_,verts,triangles=read_smd(root/mesh)
    source=geometry['source'];rawpath=temporary/(row['id']+'_wield.smd')
    reference_smd(assets,source,rawpath,True);bones,_,rawverts,rawtri=read_smd(rawpath)
    rawtri=[t for t in rawtri if t[0].lower()not in('null','transparent')]
    if row['kind']=='melee':
        row['mechanics']={'kind':'melee','grip':family(row),'parts':[]};return mesh,remaps
    registration=None
    if row['id']in('thirtyeight','colt_anaconda'):
        from bloodlines_assets import text
        from bloodlines_kv import parse,blocks,values
        from prepare_arsenal import import_materials
        definition=values(blocks(parse(text(assets.read(row['sourceDefinition']))),'WeaponData')[0])
        source=definition['viewmodel'].lower();rawpath=temporary/(row['id']+'_view.smd')
        reference_smd(assets,source,rawpath,True);bones,_,rawverts,rawtri=read_smd(rawpath)
        rot,scale,offset,registration=uv_registration(rawverts,verts,'Dummy01',bones)
        verts=[(m,(tuple(np.array(v[0])@rot*scale+offset),tuple(np.array(v[1])@rot),v[2],v[3]))for m,v in rawverts]
        omitted={'Dummy06','loader'}if row['id']=='thirtyeight'else{'Dummy11'}
        rawtri=[t for t in rawtri if max((bones[b][1]for i in t[1]for b,w in rawverts[i][1][3]),key=lambda name:sum(w for i in t[1]for b,w in rawverts[i][1][3]if bones[b][1]==name))not in omitted]
        triangles=rawtri
        remaps=import_materials(root,assets,assets.read(source),{m.lower()for m,_ in triangles},folder,row['id'])
        smd(root/mesh,verts,triangles)
    assert len(triangles)==len(rawtri),row['id']
    groups=defaultdict(list);mapping=role_mapping(row['id'],geometry['source'])
    for raw,converted in zip(rawtri,triangles):
        bone=dominant_bone(bones,rawverts,raw[1]);role=mapping.get(bone.casefold(),'body')
        if row['id']=='mac_10'and 'clip'in raw[0].lower():role='magazine'
        if bone.lower()in('flash','shelleject','muzzleflash'):role='hidden'
        groups[role].append(converted)
    kind=mechanism_kind(row['id'],geometry['source']);parts=[]
    if row['id']=='mac_10':braddock_control(assets,temporary,verts,groups)
    if kind=='hinge':dragon_control(verts,groups)
    if kind=='crossbow':
        recover_crossbow_parts(root,assets,row,geometry,verts,rawverts,rawtri,triangles,groups,remaps,temporary)
        complete_string(verts,groups)
    for role,group in groups.items():
        if role in('body','hidden'):continue
        if role == 'cylinder':
            group = mounted_faces(verts, groups['body'], group)
        travel={'magazine':[0.,0.,-5.],'tank':[0.,0.,-6.],'slide':[-1.8,0.,0.],'hinge':[0.,0.,0.],
            'bolt':[-3.,0.,0.],'pump':[-3.,0.,0.],'cylinder':[0.,1.8,-.3],
            'ejector':[-.7,0.,0.],'pin':[0.,-3.,0.],'spoon':[0.,0.,0.],
            'loaded_bolt':[0.,0.,0.],'hammer':[0.,0.,0.],'cocking':[-3.,0.,0.]}[role]
        rotation=[0.,0.,0.]
        if role=='cylinder':rotation=[25.,0.,0.]
        if role=='hinge':rotation=[0.,36.,0.]
        if role=='bolt':rotation=[-60.,0.,0.]
        if role=='hammer':rotation=[0.,-25.,0.]
        if role=='pin':
            pts=np.array([verts[i][1][0]for _,t in group for i in t]);direction=pts.mean(0)-np.array([(a+b)/2 for a,b in zip(geometry['minimum'],geometry['maximum'])])
            direction=direction/max(.01,float(np.linalg.norm(direction)));travel=(direction*3).tolist()
        gp='pin'if role in('pin','ejector')else('magazine'if role in('magazine','tank')else'tool')
        parts.append(part_model(root,folder/'parts',role,verts,group,remaps,travel,rotation,gp))
        if role=='hinge':parts[-1]['bindRoll']=DRAGON_BIND_ROLL
    # Some original wield models merge the charging handle into the receiver.
    # A small real subset of the receiver is separated as a charging surface.
    if kind in('magazine','crossbow')and not any(p['role']in('slide','bolt','pump','cocking')for p in parts):
        candidate=groups['body'];positions=np.array([verts[i][1][0]for _,t in candidate for i in t])
        high=float(positions[:,2].max()-.65);near=[t for t in candidate if np.mean([verts[i][1][0][2]for i in t[1]])>=high]
        if not near:raise ValueError('No charging surface: '+row['id'])
        # Limit to the rear/middle of the receiver, preserving muzzle/front sight.
        mid=float(np.median([np.mean([verts[i][1][0][0]for i in t[1]])for t in near]))
        near=[t for t in near if np.mean([verts[i][1][0][0]for i in t[1]])<=mid]
        keys={tuple(t[1])for t in near};groups['body']=[t for t in candidate if tuple(t[1])not in keys]
        parts.append(part_model(root,folder/'parts','slide'if kind=='magazine'else'cocking',verts,near,remaps,[-1.5,0.,0.],[0.,0.,0.],'tool'))
    body=folder/'body.smd';smd(root/body,verts,groups['body'])
    geometry['mechanicalSource']=source;geometry['registration']=registration
    row['mechanics']={'kind':kind,'grip':family(row),'parts':parts}
    # The Lassiter exposes a separate animated control on its "reload"
    # bone. The generic pistol's end pose would consume the entire drag.
    if kind=='magazine' and (row['id']=='mac_10' or (mapping.get('reload')=='slide' and 'pump' not in mapping.values())):
        row['mechanics']['independentHandle']=True
    return body,remaps
