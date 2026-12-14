"""Compile the Henchman weapon test and install its scripts into the Alyx addon."""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess

from alyx_sdk import resolve_addon, sync_scripts, install_manifest_alias
from prepare_henchman import prepare


def prepare_sources(root, sdk, bloodlines_root=None):
    from prepare_fightbox_optics import prepare as prepare_optics_map
    prepare_optics_map(root,sdk)
    print(prepare(root),flush=True)
    if bloodlines_root:
        from bloodlines_assets import Assets
        from prepare_enemy_models import prepare as prepare_models
        from prepare_melee import prepare as prepare_melee
        from prepare_arsenal import prepare as prepare_arsenal
        assets=Assets(bloodlines_root)
        prepare_models(root,assets)
        prepare_melee(root,assets)
        print(prepare_arsenal(root,assets),flush=True)
    from prepare_melee import prepare_bench
    prepare_bench(root)
    from prepare_weapon_grips import prepare as prepare_grips
    print('Controller grips:',prepare_grips(root),flush=True)
    from prepare_weapon_grip_fit import prepare as prepare_grip_fit
    print('Fitted hand poses:',prepare_grip_fit(root),flush=True)
    from prepare_native_weapon_models import prepare as prepare_native_models
    print('Native receivers:',prepare_native_models(root),flush=True)
    from prepare_inventory_models import prepare as prepare_inventory
    print('Native inventory models:',prepare_inventory(root),flush=True)


def resource_list(root):
    arsenal=list(sorted((root/'models/weapons/arsenal').rglob('*.vmdl')))
    if not arsenal:raise SystemExit('Arsenal sources missing. Run with --bloodlines-root to import the playable weapons.')
    catalog=json.loads((root/'scripts/weapons/arsenal.json').read_text(encoding='utf8'))
    expected=set()
    def collect(value):
        if isinstance(value,dict):
            for v in value.values():collect(v)
        elif isinstance(value,list):
            for v in value:collect(v)
        elif isinstance(value,str)and value.startswith('models/weapons/arsenal/')and value.endswith('.vmdl'):expected.add(value)
    collect(catalog['weapons'])
    missing=sorted(path for path in expected if not(root/path).is_file())
    bank=(root/'soundevents/vtmbvr_weapons.vsndevts').read_text(encoding='utf8')
    missing += sorted(path for path in re.findall(r'"(sounds/[^"\n]+)\.vsnd"',bank)
                      if not any((root/(path+suffix)).is_file()for suffix in('.wav','.mp3')))
    if missing:raise SystemExit('Incomplete arsenal sources. Re-import with --bloodlines-root:\n'+'\n'.join(missing))
    weapon_audio=['sounds/weapons/bloodlines/*'+suffix for suffix in ('.wav','.mp3')
                  if any((root/'sounds/weapons/bloodlines').rglob('*'+suffix))]
    return [*weapon_audio,'models/hands/weapon_grips/*.vmdl','animgraphs/enemy.vanmgrph',
                     'soundevents/vtmbvr_weapons.vsndevts',
                     'particles/vtmbvr/arena_flare.vpcf',
                     'particles/vtmbvr/arena_flare_core.vpcf',
                     'particles/vtmbvr/arena_flare_cloud.vpcf',
                     'particles/vtmbvr/arena_pyro.vpcf',
                     'particles/vtmbvr/arena_impact_dust.vpcf',
                     'particles/vtmbvr/arena_sparks.vpcf',
                     'panorama/scripts/custom_game/weapon_names.js',
                     'panorama/styles/custom_game/enemy_feedback.css',
                     'panorama/styles/custom_game/weapon_guide.css',
                     'panorama/layout/custom_game/weapon_guide.xml',
                     'panorama/styles/custom_game/weapon_readout.css',
                     'panorama/scripts/custom_game/weapon_readout.js',
                     'panorama/layout/custom_game/weapon_readout.xml',
                     'panorama/scripts/custom_game/enemy_feedback.js',
                     'panorama/layout/custom_game/enemy_feedback.xml',
                     'panorama/styles/custom_game/weapon_help.css',
                     'panorama/scripts/custom_game/weapon_help.js',
                     'panorama/layout/custom_game/weapon_help.xml',
                     'panorama/styles/custom_game/fightbox.css',
                     'panorama/scripts/custom_game/fightbox.js',
                     'panorama/layout/custom_game/fightbox.xml',
                     'models/character/npc/common/sabbat_henchman/sabbat_henchman.vmdl',
                     'models/character/npc/common/shovelhead/shovelhead.vmdl',
                     'models/weapons/vr_katana/katana.vmdl',
                     'models/weapons/vr_katana/display_table.vmdl',
                     'models/weapons/arsenal/*.vmat',
                     'models/weapons/arsenal/*.vmdl',
                     'resourcemanifests/vtmbvr_addon_resources.vrman','maps/fight_box.vmap']


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--alyx-root',required=True,type=Path)
    parser.add_argument('--addon')
    parser.add_argument('--bloodlines-root',type=Path,
                        help='Re-export both sandbox enemies and the playable weapon arsenal from Bloodlines')
    parser.add_argument('--temp-directory',type=Path,help='Compiler scratch folder, useful when the system drive is full')
    parser.add_argument('--bake-cubemaps',action='store_true',help='Bake reflections in an owned tools session after compiling; requires Alyx to be closed')
    args=parser.parse_args()
    root=Path(__file__).resolve().parents[1]
    paths=resolve_addon(args.alyx_root,root,args.addon)
    prepare_sources(root,args.alyx_root,args.bloodlines_root)
    env=os.environ.copy()
    if args.temp_directory:
        args.temp_directory.mkdir(parents=True,exist_ok=True)
        env.update(TEMP=str(args.temp_directory.resolve()),TMP=str(args.temp_directory.resolve()))
    for relative in resource_list(root):
        command=[str(paths.compiler),'-i',str(paths.source/relative),'-game',str(args.alyx_root/'game/hlvr'),'-nop4','-fshallow']
        if '*'in relative:command.append('-r')
        if relative.endswith('.vmap'):
            command+=['-threads','4','-world','-phys','-vis','-bakelighting','-lightmapMaxResolution','512',
                      '-vrad3','-lightmapVRadQuality','1','-lightmapLocalCompile','-retail','-nompi']
        result=subprocess.run(command,capture_output=True,text=True,errors='replace',env=env,
                              creationflags=getattr(subprocess,'CREATE_NO_WINDOW',0))
        text=result.stdout+result.stderr
        print(text,flush=True)
        if result.returncode or '0 failed' not in text or any(t in text for t in
            ('Unknown bone','Invalid bone','Failed!','[FAIL]','Error processing texture','Error reading texture')):
            raise SystemExit('Compile failed: '+relative)
    print('Scripts installed:',sync_scripts(paths))
    install_manifest_alias(paths)
    if args.bake_cubemaps:
        from bake_fightbox import bake
        bake(args.alyx_root,paths.name)


if __name__=='__main__':main()
