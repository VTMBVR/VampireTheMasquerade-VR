"""Surface assignments for the two native sandbox enemy texture atlases.

Regions use original image pixels (top left origin). Only SMD material names
change: positions, normals, UVs, triangle order and skin weights remain intact.
The same original color atlas is shared by the resulting surface materials.
"""
from collections import Counter
from pathlib import Path
import re

from PIL import Image


def rectangle(x0, y0, x1, y1):
    return [(x0, y0), (x1, y0), (x1, y1), (x0, y1)]


# Ordered regions; the first containing the triangle's UV centroid wins.
# Hands, boot soles and neck strips are separate UV islands in the native mesh.
REGIONS = {
    'sabbat_henchman': {
        'sabhenchmanhead': (512, 256, 'hair', [
            ('skin', [(143, 84), (190, 84), (204, 97), (205, 111),
                      (219, 117), (233, 130), (234, 155), (225, 169),
                      (217, 196), (222, 208), (318, 209), (318, 245),
                      (10, 245), (10, 209), (114, 209), (120, 197),
                      (115, 175), (105, 164), (104, 134), (117, 119),
                      (128, 110), (131, 96)]),
            ('skin', rectangle(332, 107, 375, 146)),
        ]),
        'sabhenchmanbody': (1024, 512, 'leather', [
            ('skin', rectangle(540, 415, 735, 511)),
            ('skin', rectangle(845, 435, 1024, 512)),
            ('skin', [(101, 18), (185, 18), (181, 45),
                      (165, 75), (117, 75), (99, 43)]),
            ('skin', rectangle(373, 0, 419, 12)),
            ('boots', rectangle(735, 205, 805, 510)),
            ('boots', rectangle(801, 12, 1005, 390)),
            ('cloth', rectangle(117, 79, 158, 386)),
        ]),
    },
    'shovelhead': {
        'shovelheadface': (512, 512, 'hair', [
            ('skin', [(190, 5), (250, 6), (276, 22), (292, 81),
                      (310, 119), (342, 171), (381, 195), (348, 210),
                      (315, 220), (286, 254), (270, 286), (198, 292),
                      (158, 280), (160, 255), (116, 231), (56, 215),
                      (8, 196), (5, 185), (53, 182), (69, 165),
                      (78, 119), (92, 69), (106, 39), (138, 18)]),
            ('skin', [(450, 282), (512, 282), (512, 512),
                      (476, 512), (470, 442), (470, 361)]),
            ('skin', rectangle(457, 8, 486, 38)),
        ]),
        'shovelheadbody': (512, 1024, 'leather', [
            ('skin', rectangle(288, 447, 506, 666)),
            ('skin', rectangle(27, 930, 240, 1012)),
            ('boots', rectangle(375, 261, 505, 447)),
            ('boots', rectangle(389, 23, 480, 180)),
            ('boots', rectangle(268, 360, 348, 456)),
            ('cloth', rectangle(0, 0, 375, 360)),
        ]),
    },
}


def inside(point, polygon):
    x, y = point
    result = False
    for (ax, ay), (bx, by) in zip(polygon, polygon[1:]+polygon[:1]):
        if (ay > y) != (by > y) and x < (bx-ax)*(y-ay)/(by-ay)+ax:
            result = not result
    return result


def split_mesh(source, destination, name):
    text = source.read_text(encoding='utf8')
    prefix, section = text.split('triangles\n', 1)
    body, suffix = section.split('\nend', 1)
    rows = body.splitlines()
    counts = Counter()
    # Shovelhead's head and each hair card are disjoint UV islands. Keep each
    # card on one shader even where its atlas rectangle overlaps the face's.
    island_roles = {}
    if name == 'shovelhead':
        indices = [i for i in range(0, len(rows), 4) if rows[i].lower() == 'shovelheadface']
        parents = {i: i for i in indices}
        def find(i):
            while parents[i] != i:
                parents[i] = parents[parents[i]]
                i = parents[i]
            return i
        edges, points = {}, {}
        for i in indices:
            points[i] = [(round(float(v.split()[7]), 5), round(float(v.split()[8]), 5))
                         for v in rows[i+1:i+4]]
            for a, b in zip(points[i], points[i][1:]+points[i][:1]):
                edge = tuple(sorted((a, b)))
                if edge in edges:
                    parents[find(i)] = find(edges[edge])
                else:
                    edges[edge] = i
        groups = {}
        for i in indices:
            groups.setdefault(find(i), []).append(i)
        width, height, default, regions = REGIONS[name]['shovelheadface']
        for group in groups.values():
            uv = [point for i in group for point in points[i]]
            center = (sum(u for u, v in uv)/len(uv)*width,
                      (1-sum(v for u, v in uv)/len(uv))*height)
            role = next((r for r, polygon in regions if inside(center, polygon)), default)
            island_roles.update({i: role for i in group})
    for i in range(0, len(rows), 4):
        material = rows[i].lower()
        if material not in REGIONS[name]:
            continue
        width, height, default, regions = REGIONS[name][material]
        fields = [row.split() for row in rows[i+1:i+4]]
        uv = (sum(float(v[7]) for v in fields)/3*width,
              (1-sum(float(v[8]) for v in fields)/3)*height)
        role = island_roles.get(i) or next(
            (role for role, polygon in regions if inside(uv, polygon)), default)
        surface = material+'_'+role
        rows[i] = surface
        counts[(material, role, surface)] += 1
    destination.write_text(prefix+'triangles\n'+'\n'.join(rows)+'\nend'+suffix,
                           encoding='utf8')
    return [dict(sourceMaterial=material, role=role, name=surface, triangles=count)
            for (material, role, surface), count in sorted(counts.items())]


def surface_material(role, color, alpha, roughness):
    shader = {'skin': 'vr_skin.vfx', 'hair': 'vr_hair.vfx'}.get(role, 'vr_complex.vfx')
    lines = ['Layer0', '{', '\tshader "'+shader+'"',
             '\tTextureColor "'+color+'"',
             '\tTextureNormal "materials/default/default_normal.tga"',
             '\tTextureRoughness "'+roughness+'"',
             '\tTextureAmbientOcclusion "materials/default/default_ao.tga"']
    if role == 'skin':
        lines += [
            '\tTextureDiffuseFalloff "materials/default/default_skin_diffusewarp.tga"',
            '\tTextureShadowFalloff "materials/default/default_skin_shadowwarp.tga"',
            '\tTextureInsideMouth "materials/default/default_black_mask.tga"',
            '\tg_flDiffuseNormalBlur "0.5"',
            '\tg_flSecondSpecularLobeGlossiness "0.4"',
            '\tg_flSecondSpecularLobeRatio "0.1"',
            '\tg_flTransmissionFalloff "0.8"',
            '\tg_vTransmissionColor "[0.45 0.20 0.16 0]"',
            '\tTextureTransmissiveMask "materials/default/default_black_mask.tga"',
        ]
    elif role == 'hair':
        if alpha is None:
            raise ValueError('Native hair surface has no alpha mask')
        lines += ['\tF_TRANSLUCENT 1', '\tF_RENDER_BACKFACES 1',
                  '\tTextureTranslucency "'+alpha+'"', '\tg_flOpacityScale "1"']
    else:
        lines += ['\tF_SPECULAR 1', '\tg_flMetalness "0"']
        if role == 'cloth':
            lines.append('\tF_CLOTH_SHADING 1')
    return '\n'.join(lines+['}', '']), shader


def prepare_surfaces(root, name, mesh, materials, document):
    folder = mesh.parent
    for material, (width, height, _, _) in REGIONS[name].items():
        if materials[material]['sourceSize'] != [width, height]:
            raise ValueError('Native atlas layout changed; review surface regions: '+name+': '+material)
    target = folder/'surface_reference.smd'
    surfaces = split_mesh(root/mesh, root/target, name)
    expected = {role for _, _, default, regions in REGIONS[name].values()
                for role in [default, *(r for r, _ in regions)]}
    if {s['role'] for s in surfaces} != expected:
        raise ValueError('A native surface region was lost: '+name)
    material_folder = Path('materials')/folder/'native_import'
    roughness = dict(skin=185, hair=165, cloth=225, leather=170, boots=155)
    for role, value in roughness.items():
        Image.new('L', (8, 8), value).save(root/material_folder/(role+'_roughness.png'))
    # Old remaps stay available to the native re-export, and generated remaps
    # are updated in place. This makes the whole prepare/build cycle repeatable.
    from prepare_asylum_models import class_blocks
    block = next(class_blocks(document, 'DefaultMaterialGroup'))
    for surface in surfaces:
        original = materials[surface['sourceMaterial']]
        vmat = material_folder/(surface['name']+'.vmat')
        rough = (material_folder/(surface['role']+'_roughness.png')).as_posix()
        text, shader = surface_material(surface['role'], original['color'],
                                        original.get('alpha'), rough)
        (root/vmat).write_text(text, encoding='utf8')
        surface.update(material=vmat.as_posix(), shader=shader, color=original['color'])
        pattern = (r'("?from"?\s*=\s*"'+re.escape(surface['name'])+
                   r'\.vmat"\s*,?\s*"?to"?\s*=\s*")[^"]+(\")')
        block, count = re.subn(pattern, lambda m: m[1]+vmat.as_posix()+m[2], block, flags=re.I)
        if not count:
            at = block.index('[', block.index('remaps'))+1
            entry = '\n{ from = "'+surface['name']+'.vmat" to = "'+vmat.as_posix()+'" },'
            block = block[:at]+entry+block[at:]
    old = next(class_blocks(document, 'DefaultMaterialGroup'))
    return target, surfaces, document.replace(old, block, 1)
