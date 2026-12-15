"""Re-export the two sandbox enemies from the effective Bloodlines installation.

Preserves the authored ModelDoc animations, graphs, attachments and hitboxes.
Textures retain their original resolution and alpha. Eyes use the native MDL
projection baked into the eye UVs, since the imported rigs have no Alyx eye data.
"""
import argparse
from functools import lru_cache
from pathlib import Path
import re

from bloodlines_assets import Assets, write_json
from bloodlines_mesh import reference_smd
from build_jeanette_face import read_smd
from prepare_asylum_eyes import bake, eye_records
from prepare_asylum_models import class_blocks
from prepare_dialogue_art import texture
from enemy_materials import prepare_surfaces


MODELS = ('sabbat_henchman', 'shovelhead')


def material_values(text):
    text = re.sub(r'//[^\n\r]*', '', text)
    return {key.lower(): value.strip('"') for key, value in re.findall(
        r'"?\$([\w]+)"?\s+("[^"\r\n]*"|[^\s{}]+)', text)}


def prepare(root, assets):
    load_texture = lru_cache(maxsize=64)(
        lambda stem: texture(assets, stem.lower().replace('\\', '/')))
    resources = []
    for name in MODELS:
        folder = Path('models/character/npc/common')/name
        model = root/folder/(name+'.vmdl')
        document = model.read_text(encoding='utf-8-sig')
        original = (folder/(name+'.mdl')).as_posix()
        eyes, directories = eye_records(assets.read(original))
        mesh = folder/'native_reference.smd'
        geometry = reference_smd(assets, original, root/mesh)
        bones, poses, vertices, triangles = read_smd(root/mesh)
        if set(poses) != {i for i, _, _ in bones}:
            raise ValueError('Incomplete native bind pose: '+name)
        for _, vertex in vertices:
            weights = vertex[3]
            if not weights or abs(sum(w for _, w in weights)-1) > .001:
                raise ValueError('Invalid native skin weights: '+name)
        material_folder = Path('materials')/folder/'native_import'
        (root/material_folder).mkdir(parents=True, exist_ok=True)
        material_report = {}
        for material in sorted({m for m, _ in triangles}):
            key = Path(material).stem.lower()
            candidates = [('materials/'+d+'/'+key+'.vmt').lower() for d in directories]
            source = next((p for p in candidates if p in assets.entries), None)
            if source is None:
                raise ValueError('Missing original material: '+name+': '+material)
            values = material_values(assets.read(source).decode('cp1252'))
            if 'basetexture' not in values:
                raise ValueError('Missing base texture: '+source)
            base = load_texture(values['basetexture'])
            report = dict(sourceMaterial=source, values=values, sourceSize=list(base.size))
            is_eye = key in eyes
            if is_eye:
                if 'iris' not in values:
                    raise ValueError('Missing iris: '+source)
                color, stats = bake(base, load_texture(values['iris']), eyes[key],
                                    vertices, [t for m, t in triangles if m == material])
                report.update(stats, gaze='neutral_baked')
            else:
                color = base
            color_path = material_folder/(key+'_color.png')
            color.save(root/color_path)
            target = material_folder/(key+'.vmat')
            lines = ['Layer0', '{', '\tshader "vr_complex.vfx"',
                     '\tTextureColor "'+color_path.as_posix()+'"',
                     '\tg_flRoughnessScaleFactor "'+('0.200' if is_eye else '0.800')+'"']
            if values.get('alphatest', '0') == '1' and not is_eye:
                alpha_path = material_folder/(key+'_alpha.png')
                base.getchannel('A').save(root/alpha_path)
                lines += ['\tF_ALPHA_TEST "1"',
                          '\tTextureTranslucency "'+alpha_path.as_posix()+'"',
                          '\tg_flAlphaTestReference "'+values.get('alphatestreference', '0.5')+'"']
                report['alpha'] = alpha_path.as_posix()
            if values.get('nocull', '0') == '1':
                lines.append('\tF_RENDER_BACKFACES "1"')
            lines += ['}', '']
            (root/target).write_text('\n'.join(lines), encoding='utf8')
            pattern = (r'("?from"?\s*=\s*"'+re.escape(key)+
                       r'\.vmat"\s*,?\s*"?to"?\s*=\s*")[^"]+(\")')
            document, count = re.subn(pattern, lambda m: m[1]+target.as_posix()+m[2],
                                      document, flags=re.I)
            if count != 1:
                raise ValueError('Expected one existing material remap: '+name+': '+key)
            report.update(material=target.as_posix(), color=color_path.as_posix())
            material_report[key] = report
        render_mesh, surfaces, document = prepare_surfaces(root, name, mesh, material_report, document)
        # Change only the reference mesh; preserve all other ModelDoc nodes.
        blocks = list(class_blocks(document, 'RenderMeshFile'))
        if len(blocks) != 1:
            raise ValueError('Expected one reference mesh: '+name)
        replacement, count = re.subn(r'(\bfilename\s*=\s*")[^"]+(\")',
            lambda m: m[1]+render_mesh.as_posix()+m[2], blocks[0])
        if count != 1:
            raise ValueError('Missing reference mesh filename: '+name)
        document = document.replace(blocks[0], replacement, 1)
        model.write_text(document, encoding='utf8')
        sources = {p: info for p, info in assets.reads.items()
                   if p == original or p == original[:-4]+'.dx80.vtx'
                   or p in {v['sourceMaterial'] for v in material_report.values()}}
        # Texture reads include the effective TTH/TTZ provenance and hashes.
        stems = {v.replace('\\', '/').lower() for r in material_report.values()
                 for k, v in r['values'].items() if k in ('basetexture', 'iris')}
        for path, info in assets.reads.items():
            if any(path.startswith('materials/'+stem+'.') for stem in stems):
                sources[path] = info
        write_json(root/folder/'native_import.json', dict(
            model=original, mesh=render_mesh.as_posix(),
            geometry=geometry, surfaces=surfaces,
            materials=material_report, sources=sources))
        # The native export is an intermediate; only the authored surface mesh
        # is consumed by ModelDoc. Keep its original MDL/VTX hashes above.
        (root/mesh).unlink()
        resources.append((folder/(name+'.vmdl')).as_posix())
        print(f'Re-exported {name}: {geometry["triangles"]} triangles, '
              f'{geometry["bones"]} bones, {len(material_report)} materials', flush=True)
    return resources


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--bloodlines-root', type=Path, required=True)
    args = parser.parse_args()
    prepare(Path(__file__).resolve().parents[1], Assets(args.bloodlines_root))


if __name__ == '__main__':
    main()
