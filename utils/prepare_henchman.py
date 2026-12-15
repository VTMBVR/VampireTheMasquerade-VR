"""Prepare the shared male enemy clips, graph and Henchman's authored hitboxes."""
import json
from pathlib import Path
import re

from prepare_asylum_models import class_blocks
from prepare_jeanette_skirt import kv3
from enemy_animation import prepare_clips

FOLDER = Path('models/character/npc/common/sabbat_henchman')
PREFAB = 'models/character/shared/prefabs/male/enemy.vmdl_prefab'
GRAPH = 'animgraphs/enemy.vanmgrph'
CLIPS = ['idle01'] + ['hit_head_'+s for s in ('front','back','left','right')] + [
    'hit_torso_'+s for s in ('front','back','left','right','front_left','front_right','back_left','back_right')
] + ['hit_stepback','death01','death02','enemy_ready','enemy_walk','enemy_attack_left','enemy_attack_right']
COMBAT = dict(enemy_ready='fists_anims/fists_ready.smd', enemy_walk='fists_anims/fists_hunt_walk.smd',
              enemy_attack_left='fists_anims/fists_attack_Jableft.smd',
              enemy_attack_right='fists_anims/fists_attack_Jabright.smd')
LOOPS = {'idle01','enemy_ready','enemy_walk'}


def prepare(root):
    model = root/FOLDER/'sabbat_henchman.vmdl'
    source = model.read_text(encoding='utf8')
    header = source.splitlines()[0]
    animations = []
    durations = {}
    prepared = prepare_clips(root, CLIPS, COMBAT)
    for name in CLIPS:
        path, duration = prepared[name]
        durations[name] = round(duration,4)
        animations.append(dict(_class='AnimFile', name=name, source_filename=path,
            framerate=30.0,
            looping=name in LOOPS, fade_in_time=.15, fade_out_time=.15,
            children=[dict(_class='AnimOffset',translation=[0.,0.,0.],rotation_xyz=[0.,0.,-90.])]))
    prefab = dict(rootNode=dict(_class='RootNode',children=[dict(_class='AnimationList',children=animations)]))
    target = root/PREFAB
    target.parent.mkdir(parents=True,exist_ok=True)
    target.write_text(header+'\n'+kv3(prefab)+'\n',encoding='utf8')
    # Keep the other authored clips. Replace only clips owned by this prefab.
    block = next(class_blocks(source,'AnimationList'))
    retained = [b for b in class_blocks(block,'AnimFile')
                if re.search(r'\bname\s*=\s*"([^"]+)"',b)[1] not in CLIPS]
    retained += [b for b in class_blocks(block,'Prefab') if PREFAB not in b]
    retained.append(kv3(dict(_class='Prefab',target_file=PREFAB)))
    source = source.replace(block,'{_class="AnimationList" children=[\n'+',\n'.join(retained)+'\n]}')
    bones = set(re.findall(r'^\s*\d+\s+"([^"]+)"\s+-?\d+',
                          (root/FOLDER/'Sabbat_Henchman_REF.smd').read_text(encoding='utf8'),re.M))
    boxes=[]; attachments=[]; regions=[]
    qc=(root/FOLDER/'sabbat_henchman.qc').read_text(encoding='utf8')
    for group,bone,values in re.findall(r'^\$hbox\s+(\d+)\s+"([^"]+)"\s+([^\n]+)',qc,re.M):
        group=int(group)
        if group==0:continue  # obsolete overlapping source helper boxes
        assert bone in bones,bone
        numbers=list(map(float,values.split()));assert len(numbers)==6
        lo,hi=numbers[:3],numbers[3:]
        assert all(a<b for a,b in zip(lo,hi)),bone
        name=bone.lower().replace(' ','_')
        center=[(a+b)/2 for a,b in zip(lo,hi)];half=[(b-a)/2 for a,b in zip(lo,hi)]
        canonical=bone.lower().replace(' ','_')
        boxes.append(dict(_class='Hitbox',name=name,parent_bone=canonical,hitbox_mins=lo,
                          hitbox_maxs=hi,group_id=group,surface_property='flesh',translation_only=False))
        attachments.append(dict(_class='Attachment',name='enemy_'+name,parent_bone=canonical,
            relative_origin=center,relative_angles=[0.,0.,0.],weight=1.,ignore_rotation=False))
        regions.append(dict(name=name,group=group,attachment='enemy_'+name,half=half))
    # Source pelvis group 0 is generic; use its original volume as stomach.
    match=re.search(r'^\$hbox\s+0\s+"(Bip01 Pelvis)"\s+([^\n]+)',qc,re.M)
    bone=match[1];n=list(map(float,match[2].split()));lo,hi=n[:3],n[3:]
    boxes.append(dict(_class='Hitbox',name='pelvis',parent_bone='bip01_pelvis',hitbox_mins=lo,
                      hitbox_maxs=hi,group_id=3,surface_property='flesh',translation_only=False))
    attachments.append(dict(_class='Attachment',name='enemy_pelvis',parent_bone='bip01_pelvis',
        relative_origin=[(a+b)/2 for a,b in zip(lo,hi)],relative_angles=[0.,0.,0.],weight=1.,ignore_rotation=False))
    regions.append(dict(name='pelvis',group=3,attachment='enemy_pelvis',half=[(b-a)/2 for a,b in zip(lo,hi)]))
    shapes=[]
    for box in boxes:
        lo,hi=box['hitbox_mins'],box['hitbox_maxs']
        shapes.append(dict(_class='PhysicsShapeBox',parent_bone=box['parent_bone'],surface_prop='flesh',
            collision_prop='default',origin=[(a+b)/2 for a,b in zip(lo,hi)],angles=[0.,0.,0.],
            dimensions=[b-a for a,b in zip(lo,hi)]))
    physics=kv3(dict(_class='PhysicsShapeList',children=shapes))
    old=next(class_blocks(source,'PhysicsShapeList'),None)
    if old:source=source.replace(old,physics)
    else:
        where=source.index('[',source.index('children'))+1
        source=source[:where]+physics+',\n'+source[where:]
    for kind,new in [('HitboxSetList',dict(_class='HitboxSetList',children=[dict(_class='HitboxSet',name='default',children=boxes)]))]:
        old=next(class_blocks(source,kind),None)
        if old:source=source.replace(old,kv3(new))
        else:
            where=source.index('children');where=source.index('[',where)+1
            source=source[:where]+'\n'+kv3(new)+',\n'+source[where:]
    old=next(class_blocks(source,'AttachmentList'),None)
    kept=[b for b in class_blocks(old,'Attachment') if not re.search(r'name\s*=\s*"enemy_',b)] if old else []
    new='{_class="AttachmentList" children=['+','.join(kept+[kv3(v) for v in attachments])+']}'
    if old:source=source.replace(old,new)
    else:
        where=source.index('[',source.index('children'))+1
        source=source[:where]+new+',\n'+source[where:]
    source=re.sub(r'model_archetype\s*=\s*"[^"]*"','model_archetype="generic_actor_model"',source)
    source=re.sub(r'primary_associated_entity\s*=\s*"[^"]*"','primary_associated_entity="generic_actor"',source)
    source=re.sub(r'anim_graph_name\s*=\s*"[^"]*"','anim_graph_name="'+GRAPH+'"',source)
    while re.search(r',\s*,',source):source=re.sub(r',\s*,',',',source)
    model.write_text(source,encoding='utf8')
    # Two slots per reaction restart even two consecutive hits on the same spot.
    options=['idle01'];nodes=[];children=[];bindings={}
    for clip in CLIPS:
        indices=[]
        for repeat in range(1 if clip=='idle01' else 2):
            index=0 if clip=='idle01' else len(options)
            if clip!='idle01':options.append(clip+('_repeat' if repeat else ''))
            identifier=3100100000+index;children.append(dict(m_id=identifier));indices.append(index)
            nodes.append(dict(key=dict(m_id=identifier),value=dict(_class='CSequenceAnimNode',m_sName=options[index],
                m_nNodeID=dict(m_id=identifier),m_networkMode='ServerAuthoritative',m_vecPosition=[0.,float(index*90)],
                m_sequenceName=clip,m_playbackSpeed=1.,m_bLoop=clip in LOOPS)))
        bindings[clip]=indices
    root_id=3100000000;selector=3100000001;parameter=3100000002
    nodes += [dict(key=dict(m_id=selector),value=dict(_class='CSelectorAnimNode',m_sName='Enemy hit reactions',
        m_nNodeID=dict(m_id=selector),m_networkMode='ServerAuthoritative',m_vecPosition=[400.,0.],m_children=children,
        m_tags=[dict(m_id=4294967295) for _ in children],m_selectionSource='SelectionSource_Enum',
        m_boolParamID=dict(m_id=4294967295),m_enumParamID=dict(m_id=parameter),m_blendDuration=.18,
        m_bResetOnChange=True,m_bSyncCyclesOnChange=False,m_tagBehavior='SelectorTagBehavior_OffWhenFinished')),
        dict(key=dict(m_id=root_id),value=dict(_class='CRootAnimNode',m_sName='Enemy',m_nNodeID=dict(m_id=root_id),
            m_networkMode='ServerAuthoritative',m_vecPosition=[700.,0.],m_childID=dict(m_id=selector)))]
    graph=dict(_class='CAnimationGraph',m_pParameterList=dict(_class='CAnimParameterList',m_Parameters=[
        dict(_class='CEnumAnimParameter',m_name='enemy_clip',m_id=dict(m_id=parameter),m_bNetwork=True,
            m_defaultValue=0,m_enumOptions=options,m_bAutoReset=False)]),
        m_pTagManager=dict(_class='CAnimTagManager',m_tags=[]),m_rootNodeID=dict(m_id=root_id),
        m_previewModels=[(FOLDER/'sabbat_henchman.vmdl').as_posix()],m_nodes=nodes)
    graph_header=(root/'animgraphs/face_fisted.vanmgrph').read_text(encoding='utf8').splitlines()[0]
    (root/GRAPH).write_text(graph_header+'\n'+kv3(graph)+'\n',encoding='utf8')
    from build_asylum import lua
    data=dict(clips=bindings,durations=durations,regions=regions)
    (root/'scripts/vscripts/enemy_data.lua').write_text('-- Generated by utils/prepare_henchman.py.\nreturn '+lua(data)+'\n',encoding='utf8')
    return dict(hitboxes=len(boxes),clips=len(CLIPS),graph=GRAPH,prefab=PREFAB)


if __name__=='__main__':
    print(json.dumps(prepare(Path(__file__).resolve().parents[1]),indent=2))
