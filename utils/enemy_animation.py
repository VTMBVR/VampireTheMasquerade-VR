"""Turn Bloodlines' two-pose impacts into recoverable, in-place clips."""
import math
from pathlib import Path
import re

from bloodlines_animation import quaternion_euler


def read_smd(path):
    text = path.read_text(encoding='utf8')
    nodes = text.split('nodes\n', 1)[1].split('\nend', 1)[0]
    skeleton = text.split('skeleton\n', 1)[1].split('\nend', 1)[0]
    frames = []
    for part in re.split(r'(?m)^[ \t]*time[ \t]+\d+[ \t]*\n', skeleton)[1:]:
        frames.append({int(row.split()[0]): list(map(float, row.split()[1:]))
                       for row in part.strip().splitlines()})
    assert frames, 'Missing animation frames: '+str(path)
    return nodes, frames


def quaternion(angles):
    x, y, z = (a/2 for a in angles)
    cx, cy, cz = math.cos(x), math.cos(y), math.cos(z)
    sx, sy, sz = math.sin(x), math.sin(y), math.sin(z)
    return (sx*cy*cz-cx*sy*sz, cx*sy*cz+sx*cy*sz,
            cx*cy*sz-sx*sy*cz, cx*cy*cz+sx*sy*sz)


def blend(a, b, weight):
    qa, qb = quaternion(a[3:]), quaternion(b[3:])
    dot = sum(x*y for x, y in zip(qa, qb))
    if dot < 0:
        qb = tuple(-v for v in qb)
        dot = -dot
    if dot > .9995:
        q = tuple(x+(y-x)*weight for x, y in zip(qa, qb))
    else:
        theta = math.acos(min(1, dot))
        q = tuple((x*math.sin((1-weight)*theta)+y*math.sin(weight*theta))/math.sin(theta)
                  for x, y in zip(qa, qb))
    return [x+(y-x)*weight for x, y in zip(a[:3], b[:3])] + list(quaternion_euler(q))


def prepare_clips(root, names, combat):
    base = root/'models/character/shared/male'
    nodes, neutral = read_smd(base/'misc_anims/idle01.smd')
    result = {}
    for name in names:
        source = combat.get(name)
        relative = Path('models/character/shared/male')/(source or 'misc_anims/'+name+'.smd')
        own_nodes, frames = read_smd(root/relative)
        if name.startswith('hit_') or source:
            common = nodes.strip().splitlines()
            assert own_nodes.strip().splitlines()[:len(common)] == common, name
            if name.startswith('hit_') and len(frames) == 2:
                impacts = frames
                frames = []
                for i in range(19):
                    t = i/30
                    if t <= .12:
                        w = t/.12
                        w = w*w*(3-2*w)
                        target = impacts[0]
                    elif t <= .24:
                        w = 1
                        u = (t-.12)/.12
                        target = {bone: blend(impacts[0][bone], impacts[1][bone], u)
                                  for bone in neutral[0]}
                    else:
                        w = max(0, 1-(t-.24)/.36)
                        w = w*w*(3-2*w)
                        target = impacts[1]
                    frames.append({bone: blend(pose, target[bone], .7*w)
                                   for bone, pose in neutral[0].items()})
            for frame in frames:
                # Steering owns motion; mesh and damage shell must stay together.
                frame[0][:2] = neutral[0][0][:2]
            relative = Path('models/character/shared/male/enemy_runtime')/(name+'.smd')
            path = root/relative
            path.parent.mkdir(parents=True, exist_ok=True)
            lines = ['version 1', 'nodes', own_nodes, 'end', 'skeleton']
            for i, frame in enumerate(frames):
                lines.append('time '+str(i))
                lines.extend(str(bone)+' '+' '.join(f'{v:.7f}' for v in pose)
                             for bone, pose in frame.items())
            lines.append('end')
            path.write_text('\n'.join(lines)+'\n', encoding='utf8')
        result[name] = (relative.as_posix(), max(.5, (len(frames)-1)/30))
    return result
