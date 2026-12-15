"""Import the playable Bloodlines arsenal and original sounds for the VR armory.

Base availability is checked against original vendors/maps and the contemporary
GameBanshee equipment guide. Restored patch items are labelled separately.
Character fists and discipline forms are abilities, not physical armory items.
"""
import argparse
import json
import math
from pathlib import Path
import re
import struct
import tempfile

import numpy as np
from bloodlines_assets import Assets, text, write_json
from bloodlines_kv import blocks, parse, values
from bloodlines_mesh import reference_smd
from build_jeanette_face import lua, read_smd
from prepare_dialogue_art import texture
from prepare_jeanette_skirt import kv3

BASE = ['knife', 'baseball_bat', 'baton', 'tire_iron', 'fireaxe', 'sledgehammer',
        'bush_hook', 'katana', 'occultblade', 'severed_arm', 'torch',
        'thirtyeight', 'colt_anaconda', 'glock_17c', 'deserteagle', 'mac_10', 'uzi',
        'ithaca_m_37', 'supershotgun', 'steyr_aug', 'remington_m_700', 'crossbow', 'flamethrower']
PATCH = ['avamp_blade', 'chang_claw', 'sheriff_sword', 'crossbow_flaming', 'rem_m_700_bach', 'grenade_frag']
FOLDER = Path('models/weapons/arsenal')
MANIFEST = 'scripts/weapons/arsenal.json'
TWO_HAND = {'bush_hook', 'fireaxe', 'sledgehammer', 'katana', 'occultblade', 'sheriff_sword',
            'ithaca_m_37', 'supershotgun', 'steyr_aug', 'remington_m_700', 'rem_m_700_bach',
            'crossbow', 'crossbow_flaming', 'flamethrower'}
NAMES = dict(thirtyeight='Thirtyeight', colt_anaconda='Colt Anaconda', glock_17c='Brokk 17c',
    deserteagle='McLusky .50', mac_10='Braddock 9mm', uzi='Lassiter Killmatic', ithaca_m_37='Utica M37',
    supershotgun='Jaegerspas XV', steyr_aug='Steyr AUG', remington_m_700='Jaime Sue',
    crossbow='Crossbow', flamethrower='Flamethrower', crossbow_flaming='Pyro Crossbow',
    rem_m_700_bach='SWAT M24 SWS', grenade_frag='Fragmentation grenade', knife='Knife',
    baseball_bat='Baseball bat', baton='Police baton', tire_iron='Tire iron', fireaxe='Fire axe',
    sledgehammer='Sledgehammer', bush_hook='Bush hook', katana='Katana', occultblade="Tal'mahe'Ra blade",
    severed_arm='Severed arm', torch='Torch', avamp_blade='Restored combat knife',
    chang_claw='Artificial claws', sheriff_sword="Sheriff's sword")


def matrices(bones, poses):
    result = []
    for i, _, parent in bones:
        x, y, z, rx, ry, rz = poses[i]
        sx, cx, sy, cy, sz, cz = math.sin(rx), math.cos(rx), math.sin(ry), math.cos(ry), math.sin(rz), math.cos(rz)
        m = np.eye(4)
        m[:3, :3] = [[cz*cy, cz*sy*sx-sz*cx, cz*sy*cx+sz*sx],
                      [sz*cy, sz*sy*sx+cz*cx, sz*sy*cx-cz*sx], [-sy, cy*sx, cy*cx]]
        m[:3, 3] = [x, y, z]
        result.append(result[parent] @ m if parent >= 0 else m)
    return result


def sound_paths(node, event):
    found = []
    for sound in blocks(node, 'SoundData'):
        for group in blocks(sound, event):
            found += [v.lower().replace('\\', '/') for k, v in group if k.lower().startswith('sound') and isinstance(v, str)]
    return sorted(set(found))


def import_materials(root, assets, raw, materials, folder, weapon_id):
    directories = []
    count, offset = struct.unpack_from('<2i', raw, 300)
    for i in range(count):
        at = struct.unpack_from('<i', raw, offset+i*4)[0]
        directories.append(raw[at:raw.index(b'\0', at)].decode().replace('\\', '/').strip('/').lower())
    remaps = []
    for material in sorted(materials):
        candidates = [('materials/'+d+'/'+material+'.vmt').lower() for d in directories]
        source_vmt = next((k for k in candidates if k in assets.entries), None)
        if source_vmt is None: raise ValueError('Missing original material: '+source+' '+material)
        vmt = text(assets.read(source_vmt))
        match = re.search(r'"?\$basetexture"?\s+"([^"]+)"', vmt, re.I)
        if not match: raise ValueError('No diffuse texture: '+source_vmt)
        image = texture(assets, match[1].lower().replace('\\', '/'))
        color = folder/'materials'/(material+'_color.png'); (root/color).parent.mkdir(parents=True, exist_ok=True); image.save(root/color)
        target = folder/'materials'/(material+'.vmat')
        alpha = bool(re.search(r'\$(?:alphatest|translucent)"?\s+"?1', vmt, re.I))
        skin = weapon_id == 'severed_arm'
        metal = not skin and not any(w in material for w in ('bat01', 'torch', 'handle', 'rifle', 'hook01', 'baton'))
        (root/target).write_text('Layer0\n{\n shader "vr_complex.vfx"\n TextureColor "'+color.as_posix()+'"\n'+
            (' F_ALPHA_TEST 1\n' if alpha else '')+' F_SPECULAR 1\n g_flMetalness "'+('0.75' if metal else '0')+'"\n'+
            ' g_flRoughnessScaleFactor "'+('0.48' if metal else '0.85')+'"\n}\n', encoding='utf8')
        remaps.append({'from':material+'.vmat', 'to':target.as_posix()})
    return remaps


def export_mesh(root, assets, source, folder, category, weapon_id):
    """Use the wield mesh: ground grenades and some guns have misleading scale.

    Original right-palm bind space gives a repeatable real handle location.
    Long barrels/blades are aligned to their major axis before rebasing.
    No character meshes or hands are imported with the weapon.
    """
    raw = assets.read(source)
    with tempfile.TemporaryDirectory(prefix='vtmbvr-arsenal-') as tmp:
        path = Path(tmp)/'reference.smd'
        info = reference_smd(assets, source, path, default_body=True)
        bones, poses, vertices, triangles = read_smd(path)
    keep = [t for t in triangles if t[0].lower() not in ('null', 'transparent')]
    if weapon_id=='chang_claw':
        # The ground model contains a pair. One physics weapon is one claw;
        # a second copy can be spawned for the other hand.
        keep=[t for t in keep if sum(vertices[i][1][0][1]for i in t[1])>0]
    used = sorted({i for _, tri in keep for i in tri})
    points = np.array([vertices[i][1][0] for i in used])
    basis = np.eye(3); origin = np.zeros(3)
    if len(bones) > 1:
        transforms = matrices(bones, poses)
        # A restored claw model contains an entire null-textured actor. Its
        # weapon is bound to the second right hand, not the first helper hand.
        hand = next((i for i, name, _ in reversed(bones) if name == 'Bip01 R Hand'), None)
        if hand is None:hand=next((i for i,name,_ in bones if name=='Bip01 L Hand'),None)
        if hand is not None:
            basis = transforms[hand][:3, :3]; origin = transforms[hand][:3, 3]
    local = (points-origin) @ basis
    center = np.array([3.5, .8, 0.]) if len(bones) > 1 else np.mean(local, axis=0)
    forward, up = np.array([1., 0., 0.]), np.array([0., 0., 1.])
    if weapon_id in TWO_HAND or category in ('melee','projectile'):
        _, _, axes = np.linalg.svd(local-np.mean(local, axis=0), full_matrices=False)
        axis = axes[0]
        expected = up if category == 'melee' else forward
        if category=='melee':expected=np.mean(local,axis=0)-center
        if np.dot(axis, expected) < 0: axis = -axis
        if category=='melee'and source.endswith('/knife/wield/w_m_knife.mdl'):
            # This wield mesh has a densely tessellated pommel. Its vertex
            # centroid points from the hand toward the pommel, not the blade.
            axis=-axis
        if category == 'melee':
            if weapon_id=='chang_claw':
                # In this ground mesh the knuckle bar is at Y=4 and the
                # three actual tips extend toward +Y. Do not grip the tips.
                up=axis if axis[1]>0 else -axis;center=np.array([0.,4.,1.8])
            else:up = axis
            forward -= up*np.dot(forward, up); forward /= np.linalg.norm(forward)
        else:
            forward = axis; up -= forward*np.dot(up, forward); up /= np.linalg.norm(up)
    side = np.cross(up, forward)
    frame = np.array([forward, side, up]).T
    # Human wielded Sheriff's mesh is very long by design. Retain its original
    # size rather than substituting the vanilla ground model's ordinary katana.
    transformed = (local-center) @ frame
    remap_indices = dict(zip(used, range(len(used))))
    mesh = folder/'reference.smd'; (root/folder).mkdir(parents=True, exist_ok=True)
    lines = ['version 1', 'nodes', '0 "static_prop" -1', 'end', 'skeleton', 'time 0', '0 0 0 0 0 0 0', 'end', 'triangles']
    for material, indices in keep:
        lines.append(material.lower())
        for i in indices:
            _, normal, uv, _ = vertices[i][1]
            normal = np.array(normal) @ basis @ frame
            xyz = transformed[remap_indices[i]]
            lines.append('0 '+' '.join(format(float(v), '.9g') for v in [*xyz, *normal, *uv])+' 1 0 1')
    (root/mesh).write_text('\n'.join(lines+['end'])+'\n', encoding='utf8')
    remaps=import_materials(root,assets,raw,{m.lower()for m,_ in keep},folder,weapon_id)
    lo, hi = np.min(transformed, axis=0), np.max(transformed, axis=0)
    front = transformed[transformed[:, 0] > hi[0]-.4]
    muzzle = [float(hi[0]+.2), float(np.median(front[:, 1])), float(np.median(front[:, 2]))]
    blade_base = [0., 0., float(max(2., lo[2]+(hi[2]-lo[2])*.25))]
    blade_tip = [float((lo[0]+hi[0])/2), float((lo[1]+hi[1])/2), float(hi[2])]
    strikes=[];head_collision=None
    if category=='melee':
        heavy=weapon_id in ('fireaxe','sledgehammer','bush_hook')
        start=float(hi[2]-12 if heavy else (hi[2]-8 if weapon_id=='torch' else max(1.5,lo[2]+(hi[2]-lo[2])*.22)))
        surface=transformed[transformed[:,2]>=start]
        # Deterministic farthest-point cover of the damaging surface. A bat or
        # axe is not an infinitely thin line: physics can stop its outer edge
        # before a centre-line sample ever enters the victim's hitbox.
        chosen=[int(np.argmax(surface[:,2]))]
        distance=np.sum((surface-surface[chosen[0]])**2,axis=1)
        while len(chosen)<48 and float(np.max(distance))>.45**2:
            i=int(np.argmax(distance));chosen.append(i)
            distance=np.minimum(distance,np.sum((surface-surface[i])**2,axis=1))
        strikes=surface[chosen].tolist()
        if heavy:
            head_collision=folder/'collision_head.smd'
            head_lines=lines[:9]
            for material,indices in keep:
                if max(transformed[remap_indices[i]][2]for i in indices)<start:continue
                head_lines.append(material.lower())
                for i in indices:
                    _,normal,uv,_=vertices[i][1];normal=np.array(normal)@basis@frame
                    xyz=transformed[remap_indices[i]]
                    head_lines.append('0 '+' '.join(format(float(v),'.9g')for v in [*xyz,*normal,*uv])+' 1 0 1')
            (root/head_collision).write_text('\n'.join(head_lines+['end'])+'\n',encoding='utf8')
    if category == 'ammo':
        # Inventory ammo models are presentation props. Keep them hand sized.
        max_size = max(hi-lo)
        if max_size > 10:
            scale = 8/max_size
            return export_ammo_scaled(root, mesh, folder, remaps, scale, lo, hi)
    return mesh, remaps, dict(minimum=lo.tolist(), maximum=hi.tolist(), muzzle=muzzle,
        bladeBase=blade_base, bladeTip=blade_tip, strikePoints=strikes,
        headCollision=head_collision.as_posix()if head_collision else None,
        sourceTriangles=len(keep), source=source)


def export_ammo_scaled(root, mesh, folder, remaps, scale, lo, hi):
    # Only static ammo: scale geometry around the grip, never weapon geometry.
    path=root/mesh;lines=path.read_text().splitlines();start=lines.index('triangles')+1
    for i in range(start,len(lines)-1):
        fields=lines[i].split()
        if len(fields)==12:
            fields[1:4]=[format(float(v)*scale,'.9g') for v in fields[1:4]];lines[i]=' '.join(fields)
    path.write_text('\n'.join(lines)+'\n',encoding='utf8')
    return mesh,remaps,dict(minimum=(lo*scale).tolist(),maximum=(hi*scale).tolist(),sourceScale=scale)


def model_document(root, folder, mesh, remaps, geometry, category, two_hand=False,grip_kind=None,variant=0):
    from weapon_parts import grip_data
    lo, hi = geometry['minimum'], geometry['maximum']
    reload_point=geometry.get('reloadPoint',[-1.,0.,-2.]);reload_axis=geometry.get('reloadAxis',[0.,0.,1.])
    attachments = [('hand_attachment', [0.,0.,0.]), ('reload', reload_point),
        ('reload_front',[p+a for p,a in zip(reload_point,reload_axis)])]
    if category == 'melee': attachments += [('blade_base', geometry['bladeBase']), ('blade_tip', geometry['bladeTip'])]
    attachments += [('strike_'+str(i+1),point)for i,point in enumerate(geometry.get('strikePoints',[]))]
    attachments += [(name,point)for name,point in geometry.get('extraAttachments',[])]
    if category == 'gun': attachments += [('muzzle', geometry['muzzle']), ('support_grip', [max(4.,hi[0]*.5),0.,0.])]
    if category in('ammo','projectile'):
        attachments += [('ammo_tip',[hi[0],(lo[1]+hi[1])/2,(lo[2]+hi[2])/2]),
                        ('ammo_base',[lo[0],(lo[1]+hi[1])/2,(lo[2]+hi[2])/2])]
    pose_model,grip_keys=grip_data(grip_kind or('magazine'if category=='ammo'else'tool'),variant)
    if variant==1:
        pose_model,grip_keys=grip_data('tool',0)
        grip_keys.update(finger_index=.53,finger_middle=.55,finger_ring=.58,finger_pinky=.58,finger_thumb=.74,
            max_distance=4.,has_rotation=True,rotation_min=50.,rotation_max=50.)
    pose = dict(_class='GenericGameData', game_class='hand_conform_data',game_keys={
        'shape_type':'5'if grip_kind in('knife','tool')else'0',
        'use_collision_bounds':False,'preferred_catch_origin':[0.,0.,0.],
        'preferred_catch_angles':[0.,0.,0.]})
    grip = dict(_class='GenericGameData',game_class='hand_pose_pair',game_keys=grip_keys)
    # Small convex hulls retain barrel and handle collision without a huge box.
    physics = dict(_class='PhysicsHullFile',name='weapon_hull',parent_bone='static_prop',
        surface_prop='metal',collision_prop='default',recenter_on_parent_bone=False,
        offset_origin=[0.,0.,0.],offset_angles=[0.,0.,0.],filename=mesh.as_posix(),
        import_scale=1.,import_mode='SingleHull',maxHullVertices=32,qemError=0.)
    shapes=[physics]
    if geometry.get('headCollision'):
        physics['filename']=geometry['headCollision'];physics['name']='head_hull'
        shapes.append(dict(_class='PhysicsShapeCapsule',parent_bone='static_prop',surface_prop='wood',
            radius=.7,point0=[0.,0.,lo[2]],point1=[0.,0.,hi[2]-10]))
    children=[dict(_class='RenderMeshList',children=[dict(_class='RenderMeshFile',filename=mesh.as_posix(),import_scale=1.)]),
        dict(_class='MaterialGroupList',children=[dict(_class='DefaultMaterialGroup',remaps=remaps)]),
        dict(_class='AttachmentList',children=[dict(_class='Attachment',name=name,parent_bone='static_prop',
            relative_origin=point,relative_angles=[0.,0.,0.]) for name,point in attachments]),
        dict(_class='PhysicsShapeList',children=shapes),
        dict(_class='GameDataList',children=[dict(_class='GenericGameData',game_class='prop_data',game_keys={
            'base':'Item.Small','health':-1.,'spawn_motion_disabled':False}),pose,grip])]
    header=(root/'models/weapons/vr_katana/katana.vmdl').read_text(encoding='utf8').splitlines()[0]
    if two_hand:
        point=geometry.get('supportPoint',[max(4.,hi[0]*.5),0.,-1.])if category=='gun'else[0.,0.,-3.5]
        _,support=grip_data('tool',0,[-point[1],point[0],point[2]])
        children[-1]['children'].append(dict(_class='GenericGameData',game_class='hand_pose_pair',game_keys=support))
    path=folder/('weapon.vmdl'if variant==0 else'weapon_grip_'+str(variant)+'.vmdl')
    (root/path).write_text(header+'\n'+kv3(dict(rootNode=dict(_class='RootNode',children=children,
        model_archetype='physics_prop_model',primary_associated_entity='prop_physics',anim_graph_name='')))+'\n',encoding='utf8')
    return path.as_posix()


def prepare(root, assets):
    initial=set(assets.reads);rows=[];events={};ammo_cache={};geometry_audit={};ammo_types={}
    from prepare_weapon_optics import prepare as prepare_optics
    optics=prepare_optics(root)
    for index,identifier in enumerate(BASE+PATCH,1):
        definition='vdata/items/item_w_'+identifier+'.txt'
        node=blocks(parse(text(assets.read(definition),True)),'WeaponData')[0];v=values(node)
        acts=blocks(node,'Activation');primary=next((n for n in acts if values(n).get('tag')=='Primary'),None)
        if primary is None:
            primary=next((n for n in acts if values(n).get('tag','').casefold()==v.get('activation0','').casefold()
                          and values(n).get('type')=='Attack'),None)
        if primary is None:raise ValueError(definition+': primary attack not found (activation0='+v.get('activation0','')+')')
        attack=values(primary)
        category={'weapon_melee':'melee','weapon_firearm':'gun','weapon_thrown':'grenade'}[v['item_type']]
        mags=blocks(node,'Magazine');mag=values(mags[0]) if mags else {}
        row=dict(id=identifier,name=NAMES[identifier],nameRussian=v['printname'],index=index,
            edition='base' if identifier in BASE else 'patch',kind=category,twoHand=identifier in TWO_HAND,
            capacity=max(1,int(mag.get('size','1'))),ammoType=mag.get('type',identifier),
            reloadTime=float(mag.get('reloadtime','0')),interval=max(.08,float(attack.get('attack_rate','.5'))),
            automatic=attack.get('allow_autofire')=='1',
            pellets=max(1,int(attack.get('ammo_fired')or(8 if 'DMG_BUCKSHOT'in attack.get('dmg','')else 1))),
            spread=float(attack.get('spreadangle','0'))*.25,
            damage=max(8,min(65,float(attack.get('baselethality',attack.get('lethality','10')))*2)),
            sourceDefinition=definition,sourceAttack=attack)
        row['damageType']=128 if 'DMG_CLUB' in attack.get('dmg','') else (8 if 'DMG_BURN' in attack.get('dmg','') else (4 if category=='melee' else 2))
        if row['ammoType'] not in ammo_types:ammo_types[row['ammoType']]=len(ammo_types)+1
        row['ammoIndex']=ammo_types[row['ammoType']]
        row['mechanism']=category
        row['reach']=220 if identifier=='flamethrower' else 8192
        row['secondary']=[values(n) for n in acts if values(n).get('tag') in ('PrimaryMode2','Secondary')]
        folder=FOLDER/identifier
        source=v['wieldmodel_m'].lower().replace('\\','/')
        if identifier=='chang_claw':source=v['playermodel'].lower()
        # The claw wield model includes unused null-textured character geometry;
        # export_mesh drops it while retaining both real blades.
        mesh,remaps,g=export_mesh(root,assets,source,folder,category,identifier)
        from weapon_parts import prepare as prepare_parts,cartridge
        with tempfile.TemporaryDirectory(prefix='vtmbvr-weapon-parts-')as tmp:
            mesh,remaps=prepare_parts(root,assets,row,g,remaps,Path(tmp))
        parts=row['mechanics']['parts'];kind=row['mechanics']['kind']
        row['mechanism']='bolt'if kind=='crossbow'else('flame'if kind=='tank'else category)
        if kind=='hinge'and identifier=='crossbow_flaming':row['name']="Dragon's Breath"
        elif kind=='crossbow'and row['damageType']==8:row['name']='Pyro Crossbow'
        caliber='9mm'if identifier in('glock_17c','mac_10','uzi')else('50'if identifier=='deserteagle'else('223'if identifier=='steyr_aug'else('12g'if kind in('pump','hinge')or identifier=='supershotgun'else('308'if kind=='bolt'else('44'if identifier=='colt_anaconda'else('38'if identifier=='thirtyeight'else'other'))))))
        row['mechanics']['caliberId']={'9mm':1,'50':2,'223':3,'12g':4,'308':5,'44':6,'38':7,'other':0}[caliber]
        if identifier in('remington_m_700','rem_m_700_bach','steyr_aug'):
            position={'remington_m_700':[.5,.5,4.], 'rem_m_700_bach':[1.02,.693,3.812], 'steyr_aug':[-2.96,.034,7.73]}[identifier]
            row['mechanics']['optic']={'position':position,'fov':22.,'cameraX':g['muzzle'][0]+1.,
                'lens':optics['lensSmall']if identifier=='steyr_aug'else optics['lens'],
                'housing':optics['housing'],'showHousing':identifier=='remington_m_700'}
        pin=next((p for p in parts if p['role']=='pin'),None)
        if pin:g['extraAttachments']=[['pin_socket',pin['pivot']]]
        mag_part=next((p for p in parts if p['role']in('magazine','tank')),None)
        if mag_part:
            # A magazine enters through the heel of the seated magazine, not
            # through its feed lips hidden inside the receiver. Tanks connect
            # at their exposed neck instead of sliding into a magazine well.
            port=mag_part['base']if kind=='magazine'else mag_part['tip']
            g['reloadPoint']=[p+t for p,t in zip(mag_part['pivot'],port)]
            axis=np.array(mag_part['tip'])-mag_part['base'];axis=axis/max(.01,float(np.linalg.norm(axis)));g['reloadAxis']=axis.tolist()
            row['ammoModel']=mag_part['looseModel'];row['mechanics']['ammoKind']='magazine'if kind=='magazine'else'tank'
        elif kind in('revolver','pump','bolt','hinge'):
            is_shell=kind in('pump','hinge');caliber='shell_12g'if is_shell else('rifle_308'if kind=='bolt'else('round_44'if identifier=='colt_anaconda'else'round_38'))
            length=2.75 if is_shell else(2.8 if kind=='bolt' else 1.6);radius=.39 if is_shell else(.22 if kind=='bolt' else .2)
            row['ammoModel']=cartridge(root,caliber,length,radius,is_shell);row['mechanics']['ammoKind']='round'
            g['reloadPoint']=[4.,0.,-1.]if is_shellelse[3.,0.,1.5];g['reloadAxis']=[1.,0.,0.]
        elif kind=='crossbow':
            bolt=next((p for p in parts if p['role']=='loaded_bolt'),None)
            if not bolt:raise ValueError(identifier+': no loaded bolt exported from '+g['source'])
            row['mechanics']['ammoKind']='bolt';g['reloadPoint']=[p+t for p,t in zip(bolt['pivot'],bolt['tip'])];g['reloadAxis']=[1.,0.,0.]
        if kind=='magazine':
            row['mechanics']['looseRoundModel']=cartridge(root,'round_9mm'if identifier in('glock_17c','mac_10','uzi')else('round_50'if identifier=='deserteagle'else('shell_12g'if identifier=='supershotgun'else'rifle_223')),
                2.75 if identifier=='supershotgun'else(2.3 if identifier=='steyr_aug' else 1.3),.39 if identifier=='supershotgun'else.19,identifier=='supershotgun')
        row['mechanics']['support']=row['twoHand']or identifier in('mac_10','uzi')
        row['gripModels']=[model_document(root,folder,mesh,remaps,g,category,row['mechanics']['support'],row['mechanics']['grip'],i)for i in range(3)]
        row['model']=row['gripModels'][0];geometry_audit[identifier]=g
        row['strikeCount']=len(g['strikePoints'])
        if category=='gun'and'ammoModel'not in row and kind!='crossbow':
            ammo_source=mag.get('ammoinfomodel','').lower()
            if ammo_source not in assets.entries:
                # Bach's original definition contains the shipped "amma" typo.
                fixed=ammo_source.replace('_amma.mdl','_ammo.mdl')
                if fixed not in assets.entries:raise ValueError('Missing ammo model: '+ammo_source)
                ammo_source=fixed
            cache_key=(row['ammoType'],ammo_source)
            if cache_key not in ammo_cache:
                af=FOLDER/('ammo_'+re.sub(r'[^a-z0-9]','_',row['ammoType'].lower()))
                am,ar,ag=export_mesh(root,assets,ammo_source,af,'ammo',identifier)
                ammo_cache[cache_key]=model_document(root,af,am,ar,ag,'ammo')
            row['ammoModel']=ammo_cache[cache_key]
        sounds={}
        for event,part in [('fire',primary),('empty',primary),('reload',mags[0] if mags else node),('pickup',node),('arm',node),('explode',primary)]:
            if event in ('arm','explode')and category!='grenade':continue
            source_event={'fire':'attack','arm':'swish','explode':'botch'}.get(event,event)
            if category=='melee' and event=='fire':source_event='swish';part=node
            paths=sound_paths(part,source_event)
            files=[]
            for number,relative in enumerate(paths):
                key='sound/'+relative
                if key not in assets.entries:continue
                dest=Path('sounds/weapons/bloodlines')/identifier/(event+str(number)+Path(relative).suffix)
                (root/dest).parent.mkdir(parents=True,exist_ok=True);(root/dest).write_bytes(assets.read(key));files.append(dest.with_suffix('.vsnd').as_posix())
            if files:
                name='VTMBVR.Weapon.'+identifier+'.'+event;events[name]=dict(type='hlvr_default_3d',volume=.7,
                    volume_falloff_min=80.,volume_falloff_max=2200.,vsnd_files=files);sounds[event]=name
        row['sounds']=sounds;rows.append(row)
        print(identifier,category,g['sourceTriangles'],flush=True)
    for row in rows:
        if row['mechanism']=='bolt':
            bolt=next((p for p in row['mechanics']['parts']if p['role']=='loaded_bolt'),None)
            if not bolt:raise ValueError(row['id']+': cannot build crossbow ammunition without an original loaded bolt')
            row['projectileModel']=bolt['looseModel'];row['ammoModel']=bolt['looseModel']
    from prepare_native_weapon_models import prepare as prepare_native_models
    prepare_native_models(root,rows)
    manifest=dict(version=1,baseCount=len(BASE),patchCount=len(PATCH),weapons=rows,
        exclusions=['monster-only attacks','cut throwing stars without models','rocketlauncher vendor placeholder',
                    'fists/claws: character abilities, not physical inventory weapons'],
        geometry=geometry_audit,sources={k:v for k,v in assets.reads.items() if k not in initial})
    write_json(root/MANIFEST,manifest)
    # Receiver geometry is now available even on a first import.
    prepare_optics(root)
    (root/'scripts/vscripts/weapon_data.lua').write_text('-- Generated by utils/prepare_arsenal.py.\nreturn '+lua(dict(order=[r['id'] for r in rows],weapons={r['id']:r for r in rows}))+'\n',encoding='utf8')
    (root/'panorama/scripts/custom_game/weapon_names.js').write_text('var WeaponNames = '+json.dumps([dict(name=r['name'],edition=r['edition'],kind=r['mechanism'],capacity=r['capacity'],action=r['mechanics']['kind'],family=r['mechanics']['grip'],
        optic=bool(r['mechanics'].get('optic')),alternate=next((s['type']for s in r['secondary']if s.get('type')in('Toggle_Primary_Mode','Zoom_Out_Loop')),None))for r in rows],ensure_ascii=False)+';\n',encoding='utf8')
    header=(root/'soundevents/vtmbvr_asylum.vsndevts').read_text(encoding='utf8').splitlines()[0]
    (root/'soundevents/vtmbvr_weapons.vsndevts').write_text(header+'\n{\n'+'\n'.join(json.dumps(k)+' = '+kv3(v) for k,v in events.items())+'\n}\n',encoding='utf8')
    from prepare_weapon_grips import prepare as prepare_grips
    prepare_grips(root)
    return dict(base=len(BASE),patch=len(PATCH),models=len(rows)+len(ammo_cache),sounds=len(events))


if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('--bloodlines-root',type=Path,required=True);a=p.parse_args()
    print(prepare(Path(__file__).resolve().parents[1],Assets(a.bloodlines_root)))
