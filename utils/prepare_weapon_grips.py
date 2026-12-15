"""Author Alyx's preferred controller mounts for the imported weapon axes."""
import argparse
import json
from pathlib import Path

from prepare_asylum_models import class_blocks
from prepare_jeanette_skirt import kv3


def prepare(root):
    root=Path(root)
    catalog=json.loads((root/'scripts/weapons/arsenal.json').read_text(encoding='utf8'))
    models={}
    def add(path,kind):
        if path:
            if path in models and models[path]!=kind:
                raise ValueError('Conflicting grip axes: '+path)
            models[path]=kind
    for row in catalog['weapons']:
        kind='gun'if row['kind']=='gun'else('fist'if row['mechanics'].get('grip')=='fist'else'up')
        for path in row.get('gripModels',[row['model']]):add(path,kind)
        mechanics=row['mechanics']
        ammo=mechanics.get('ammoKind')
        add(row.get('ammoModel'),'round'if ammo=='round'else('gun'if ammo=='bolt'else'up'))
        add(mechanics.get('looseRoundModel'),'round')
        for part in mechanics['parts']:
            add(part.get('looseModel'),'gun'if part['role']=='loaded_bolt'else'up')
    legacy='models/weapons/vr_katana/katana.vmdl'
    if(root/legacy).is_file():add(legacy,'up')
    changed=[]
    for relative,kind in sorted(models.items()):
        path=root/relative
        source=path.read_text(encoding='utf8')
        block=next(class_blocks(source,'AttachmentList'),None)
        if block is None:raise ValueError('No attachment list: '+relative)
        existing=[b for b in class_blocks(block,'Attachment')
                  if not any('"vr_controller_held_'+side+'"'in b for side in('left','right'))]
        # The SMD importer rotates the source frame 90 degrees around Z.
        # Guns/bolts point along source +X, cartridges +Z along the finger,
        # while handles and magazines stand along +Z across the palm.
        # Claws extend along the punch/aim axis; a knife or tool extends from
        # the thumb side. Both have mesh +Z shafts but different hand mounts.
        angles={'gun':[0.,90.,90.],'round':[0.,0.,0.],'fist':[0.,0.,0.],'up':[0.,0.,90.]}[kind]
        if path.stem=='weapon_grip_1':angles[2]-=8.
        elif path.stem=='weapon_grip_2':angles[2]+=8.
        mounts=[kv3(dict(_class='Attachment',name='vr_controller_held_'+side,
                        parent_bone='static_prop',relative_origin=[0.,0.,0.],relative_angles=angles))
                for side in('left','right')]
        replacement='{_class="AttachmentList" children=[\n'+',\n'.join(existing+mounts)+'\n]}'
        result=source.replace(block,replacement)
        if result!=source:
            path.write_text(result,encoding='utf8');changed.append(relative)
    return {'models':len(models),'changed':changed}


if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--root',type=Path,default=Path(__file__).resolve().parents[1])
    print(json.dumps(prepare(p.parse_args().root),indent=2))
