"""Compile the Henchman weapon test and install its scripts into the Alyx addon."""
import argparse
import os
from pathlib import Path
import subprocess

from alyx_sdk import resolve_addon, sync_scripts
from prepare_henchman import prepare


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--alyx-root',required=True,type=Path)
    parser.add_argument('--addon')
    parser.add_argument('--bloodlines-root',type=Path,
                        help='Re-export both sandbox enemies from the installed Bloodlines assets')
    parser.add_argument('--temp-directory',type=Path,help='Compiler scratch folder, useful when the system drive is full')
    args=parser.parse_args()
    root=Path(__file__).resolve().parents[1]
    paths=resolve_addon(args.alyx_root,root,args.addon)
    print(prepare(root),flush=True)
    if args.bloodlines_root:
        from bloodlines_assets import Assets
        from prepare_enemy_models import prepare as prepare_models
        prepare_models(root,Assets(args.bloodlines_root))
    env=os.environ.copy()
    if args.temp_directory:
        args.temp_directory.mkdir(parents=True,exist_ok=True)
        env.update(TEMP=str(args.temp_directory.resolve()),TMP=str(args.temp_directory.resolve()))
    for relative in ['animgraphs/enemy.vanmgrph',
                     'models/character/npc/common/sabbat_henchman/sabbat_henchman.vmdl',
                     'models/character/npc/common/shovelhead/shovelhead.vmdl','maps/fight_box.vmap']:
        command=[str(paths.compiler),'-i',str(paths.source/relative),'-game',str(args.alyx_root/'game/hlvr'),'-nop4','-fshallow']
        if relative.endswith('.vmap'):
            command+=['-threads','4','-world','-phys','-vis','-bakelighting','-lightmapMaxResolution','512',
                      '-vrad3','-lightmapVRadQuality','1','-lightmapLocalCompile','-retail','-nompi']
        result=subprocess.run(command,capture_output=True,text=True,errors='replace',env=env,
                              creationflags=getattr(subprocess,'CREATE_NO_WINDOW',0))
        text=result.stdout+result.stderr
        print(text,flush=True)
        if result.returncode or '0 failed' not in text or any(t in text for t in ('Unknown bone','Invalid bone','Failed!')):
            raise SystemExit('Compile failed: '+relative)
    print('Scripts installed:',sync_scripts(paths))


if __name__=='__main__':main()
