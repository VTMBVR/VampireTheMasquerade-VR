"""Build receiver visuals that share the native weapon's hand pose."""
import argparse
import json
from pathlib import Path
import re
import math
import numpy as np

from bloodlines_assets import write_json
from build_jeanette_face import lua, read_smd
from prepare_asylum_models import class_blocks

NATIVE_GRIP_OFFSETS = {
    'deserteagle': [0.0, -0.28, -0.32],
    'ithaca_m_37': [0.0, -0.65, 1.05],
    'supershotgun': [0.0, 0.0, 2.0],
}


def align_visual(source, path):
    """Recover the visual forward vector lost when importing the hand bind."""
    _, _, vertices, triangles = read_smd(path)
    xyz = np.array([v[1][0] for v in vertices])
    faces = xyz[[indices for _, indices in triangles]]
    edges = (np.roll(faces, -1, axis=1)-faces).reshape(-1, 3)
    # Find the largest cluster of parallel longitudinal mesh edges. The
    # imported bind can rotate around both axes, including on long models.
    lines = edges[np.abs(edges[:, 0]) > np.ptp(xyz[:, 0]) * .09]
    slopes = lines[:, 1:] / lines[:, :1]
    slopes = slopes[np.all(np.abs(slopes) < .28, axis=1)]
    if not len(slopes):
        raise ValueError(f'No usable model-space reference in {path}')
    bins, counts = np.unique(np.round(slopes, 2), axis=0, return_counts=True)
    cluster = slopes[np.linalg.norm(slopes - bins[counts.argmax()], axis=1) < .012]
    if len(cluster) < 20:
        raise ValueError(f'Insufficient parallel reference edges in {path}')
    slope = np.median(cluster, axis=0)
    pitch = -math.degrees(math.atan2(slope[1], math.hypot(1., slope[0])))
    yaw = math.degrees(math.atan(slope[0]))
    axis = [round(pitch, 5), round(yaw, 5), 0.]
    block = next(b for b in class_blocks(source, 'Attachment') if re.search(r'name\s*=\s*"muzzle"', b))
    fixed = re.sub(r'relative_angles\s*=\s*\[[^\]]+\]', 'relative_angles = '+json.dumps(axis), block)
    return source.replace(block, fixed)


def left_variant(root, part):
    """Reuse the exact mesh. Reflect only the animation about its neutral pose."""
    right = root/part['model']
    left = right.with_name('cylinder_left.vmdl')
    relative = right.relative_to(root).with_name('cylinder_interact.smd')
    other = relative.with_name('cylinder_left_interact.smd')
    text = right.read_text(encoding='utf8')
    if relative.as_posix() not in text:
        raise ValueError(f'Unexpected animation for {right}')
    anim = (root/relative).read_text(encoding='utf8').splitlines()
    count = 0
    for i, line in enumerate(anim):
        fields = line.split()
        if len(fields)==7 and fields[0]=='1':
            for k in (2, 4, 6):
                fields[k]=format(-float(fields[k]) or 0.,'.9g')
            anim[i]=' '.join(fields)
            count+=1
    if not count:
        raise ValueError(f'Missing animation frames for {right}')
    for target,contents in ((root/other, '\n'.join(anim)+'\n'),
                            (left, text.replace(relative.as_posix(),other.as_posix()))):
        if not target.is_file() or target.read_text(encoding='utf8')!=contents:
            target.write_text(contents,encoding='utf8')
    return left.relative_to(root).as_posix()


def prepare(root, weapons=None):
    root = Path(root)
    manifest = None
    if weapons is None:
        manifest = json.loads((root / 'scripts/weapons/arsenal.json').read_text(encoding='utf8'))
        weapons = manifest['weapons']
    changed = []
    catalog_changed = False
    for weapon in weapons:
        if weapon['kind'] != 'gun':
            continue
        source_path = root / weapon['model']
        source = source_path.read_text(encoding='utf8')
        source = align_visual(source, source_path.with_name('reference.smd'))
        for part in weapon['mechanics']['parts']:
            if part['role']=='cylinder':
                variant=left_variant(root,part)
                if part.get('leftModel')!=variant:
                    part['leftModel']=variant
                    catalog_changed=True
        game_data = next(class_blocks(source, 'GameDataList'))
        entries = [block for block in class_blocks(game_data, 'GenericGameData')
                   if not re.search(r'game_class\s*=\s*"(?:handpose_data|hand_pose_pair|hand_conform_data)"', block)]
        source = source.replace(game_data, '{_class="GameDataList" children=[\n' + ',\n'.join(entries) + '\n]}')
        physics = next(class_blocks(source, 'PhysicsShapeList'), None)
        if physics:
            source = source.replace(physics, '{_class="PhysicsShapeList" children=[]}')
        relative = source_path.with_name('weapon_native.vmdl').relative_to(root)
        target = root / relative
        if not target.is_file() or target.read_text(encoding='utf8') != source:
            target.write_text(source, encoding='utf8')
            changed.append(relative.as_posix())
        if weapon.get('nativeModel') != relative.as_posix():
            weapon['nativeModel'] = relative.as_posix()
            catalog_changed = True
        offset = NATIVE_GRIP_OFFSETS.get(weapon['id'], [0.0, 0.0, 0.0])
        if weapon.get('nativeGripOffset') != offset:
            weapon['nativeGripOffset'] = offset
            catalog_changed = True
    if manifest is not None and catalog_changed:
        write_json(root / 'scripts/weapons/arsenal.json', manifest)
        data = dict(order=[row['id'] for row in weapons], weapons={row['id']: row for row in weapons})
        (root / 'scripts/vscripts/weapon_data.lua').write_text(
            '-- Generated by utils/prepare_arsenal.py.\nreturn ' + lua(data) + '\n', encoding='utf8')
    return {'models': sum(weapon['kind'] == 'gun' for weapon in weapons), 'changed': changed}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--root', type=Path, default=Path(__file__).resolve().parents[1])
    print(json.dumps(prepare(parser.parse_args().root), indent=2))
