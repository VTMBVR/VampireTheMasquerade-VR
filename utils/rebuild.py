"""Build the prepared Asylum, dialogue and armory with one SDK command."""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile

from alyx_sdk import compiled_relative, install_manifest_alias, resolve_addon, sync_scripts
import build_asylum
import build_dialogue
import build_fightbox


def active_maps(checkout):
    text=(checkout/'addoninfo.txt').read_text(encoding='utf8')
    match=re.search(r'\bmaps\s*=\s*\[(.*?)\]',text,re.S)
    if not match:raise ValueError('addoninfo.txt has no playable maps list')
    names=re.findall(r'"([^"\n]+)"',match[1])
    if not names or any(not re.fullmatch(r'[A-Za-z0-9_-]+',name)for name in names):
        raise ValueError('Invalid playable map names in addoninfo.txt')
    return list(dict.fromkeys(names))


def resource_plan(checkout):
    requested=build_asylum.resource_list(checkout)+build_dialogue.resource_list(checkout)+build_fightbox.resource_list(checkout)
    # Include shared graphs and every custom UI entry, not just resources used
    # by the original Jeanette proof of concept.
    for folder,pattern in [('animgraphs','*.vanmgrph'),('panorama','*.xml'),
                           ('panorama','*.css'),('panorama','*.js'),('soundevents','*.vsndevts')]:
        requested.extend(p.relative_to(checkout).as_posix()for p in (checkout/folder).rglob(pattern))
    resources=set()
    for relative in requested:
        path=Path(relative)
        if path.is_absolute()or '..'in path.parts:raise ValueError('Resource must be checkout-relative: '+relative)
        # The focused SDK builder uses -r for these filename patterns.
        matches=list((checkout/path.parent).rglob(path.name))if any(c in relative for c in '*?[')else[checkout/path]
        if not matches:raise ValueError('No source resources match '+relative)
        for file in matches:
            if not file.is_file():raise ValueError('Missing source resource: '+str(file))
            if not file.resolve().is_relative_to(checkout.resolve()):raise ValueError('Resource escapes checkout: '+str(file))
            if file.suffix!='.vmap':resources.add(file.relative_to(checkout).as_posix())
    return sorted(resources)


def map_options(lighting,threads):
    options=['-threads',str(threads),'-world','-phys','-vis','-retail','-nompi']
    if lighting!='none':
        options+=['-bakelighting','-vrad3','-lightmapMaxResolution','512'if lighting=='preview'else'2048',
                  '-lightmapVRadQuality','1','-lightmapLocalCompile']
    return options


def run_compiler(command,stream,env):
    result=subprocess.run(command,stdout=stream,stderr=subprocess.STDOUT,env=env,
                          creationflags=getattr(subprocess,'CREATE_NO_WINDOW',0))
    stream.flush()
    return result.returncode


def validate_build(log,returncode,expected):
    summaries=re.findall(r'(\d+) compiled,\s*(\d+) failed,\s*(\d+) skipped',log)
    errors=('error!','error calling','[fail]','unknown bone','invalid bone',
            'error processing texture','error reading texture','difference in mesh and proxy')
    if returncode or not summaries or any(int(row[1])for row in summaries)or any(e in log.lower()for e in errors):
        raise RuntimeError('SDK compilation failed; inspect the compile log')
    if sum(int(r[0])+int(r[2])for r in summaries)<len(expected):
        raise RuntimeError('SDK did not process the complete resource list')
    missing=[str(p)for p in expected if not p.is_file()or p.stat().st_size==0]
    if missing:raise RuntimeError('SDK reported success but outputs are missing: '+str(missing[:10]))
    return dict(compiled=sum(int(r[0])for r in summaries),skipped=sum(int(r[2])for r in summaries))


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--alyx-root',required=True,type=Path)
    parser.add_argument('--addon',help='SDK addon folder; detected from the checkout by default')
    parser.add_argument('--maps',nargs='+',help='Only rebuild these active maps; defaults to addoninfo.txt')
    parser.add_argument('--no-maps',action='store_true',help='Build resources and scripts without rebuilding maps')
    parser.add_argument('--scripts-only',action='store_true',help='Install the entire scripts directory without compiling')
    parser.add_argument('--plan',action='store_true',help='Show coverage without changing sources or compiling')
    parser.add_argument('--force',action='store_true',help='Force recompilation instead of using the SDK incremental cache')
    parser.add_argument('--lighting',choices=['none','preview','full'],default='preview')
    parser.add_argument('--threads',type=int,default=4)
    parser.add_argument('--compile-log',type=Path,help='Defaults to a per-addon log outside the checkout')
    parser.add_argument('--temp-directory',type=Path,help='Use this drive for compiler scratch files')
    args=parser.parse_args()
    checkout=Path(__file__).resolve().parents[1];sdk=args.alyx_root.resolve()
    if args.threads<1:parser.error('--threads must be positive')
    if args.maps and args.no_maps:parser.error('--maps and --no-maps cannot be combined')
    try:
        paths=resolve_addon(sdk,checkout,args.addon)
        available=active_maps(checkout)
        maps=[]if args.no_maps or args.scripts_only else list(dict.fromkeys(args.maps or available))
        if any(name not in available for name in maps):raise ValueError('--maps must be listed in addoninfo.txt: '+', '.join(available))
        if any(not(checkout/'maps'/(name+'.vmap')).is_file()for name in maps):raise ValueError('Missing playable map source')
        resources=[]if args.scripts_only else resource_plan(checkout)
    except ValueError as error:parser.error(str(error))
    if args.plan:
        print(json.dumps(dict(addon=paths.name,resources=len(resources),maps=maps,lighting=args.lighting,
            scripts='complete scripts tree',runtime=str(paths.runtime),force=args.force),indent=2))
        return
    if args.scripts_only:
        print('Scripts installed:',sync_scripts(paths))
        return
    # Replacing loaded model resources is unsafe; this builder never starts or
    # closes the user's game. Compilation can be rerun after it is closed.
    if os.name=='nt':
        tasklist=subprocess.run(['tasklist','/FI','IMAGENAME eq hlvr.exe','/FO','CSV','/NH'],capture_output=True,text=True,
                                creationflags=getattr(subprocess,'CREATE_NO_WINDOW',0))
        if 'hlvr.exe'in tasklist.stdout.lower():parser.error('Close Alyx before rebuilding loaded resources')
    log_path=(args.compile_log or Path(tempfile.gettempdir())/'vtmbvr-build'/paths.name/'build.log').resolve()
    log_path.parent.mkdir(parents=True,exist_ok=True)
    env=os.environ.copy()
    if args.temp_directory:
        scratch=args.temp_directory.resolve();scratch.mkdir(parents=True,exist_ok=True)
        env.update(TEMP=str(scratch),TMP=str(scratch))
    print('Generating prepared source data...',flush=True)
    build_asylum.generate(checkout)
    build_dialogue.generate_data(checkout)
    build_dialogue.generate_world_layout(checkout)
    build_fightbox.prepare_sources(checkout,sdk)
    resources=resource_plan(checkout)
    inputs=log_path.with_suffix('.inputs.txt')
    inputs.write_text('\n'.join(str(paths.source/r)for r in resources)+'\n',encoding='utf8')
    print('Building',len(resources),'resources and',len(maps),'maps in',paths.name,flush=True)
    print('Compile log:',log_path,flush=True)
    totals=dict(compiled=0,skipped=0)
    with log_path.open('w',encoding='utf8')as stream:
        common=[str(paths.compiler),'-game',str(sdk/'game/hlvr'),'-nop4']
        if args.force:common.append('-fshallow')
        command=common+['-filelist',str(inputs)]
        code=run_compiler(command,stream,env)
        report=log_path.read_text(encoding='utf8',errors='replace')
        result=validate_build(report,code,[paths.runtime/compiled_relative(r)for r in resources])
        for key in totals:totals[key]+=result[key]
        for name in maps:
            print('Building map:',name,flush=True)
            offset=log_path.stat().st_size
            code=run_compiler(common+['-i',str(paths.source/'maps'/(name+'.vmap'))]+map_options(args.lighting,args.threads),stream,env)
            with log_path.open('rb')as reader:reader.seek(offset);report=reader.read().decode('utf8',errors='replace')
            result=validate_build(report,code,[paths.runtime/'maps'/(name+'.vpk')])
            for key in totals:totals[key]+=result[key]
    build_dialogue.check_compiled_images(paths.source,paths.runtime)
    installed=sync_scripts(paths)
    install_manifest_alias(paths)
    report=dict(addon=paths.name,resources=len(resources),maps=maps,lighting=args.lighting,
                compiler=totals,scripts=installed,log=str(log_path),inputs=str(inputs))
    log_path.with_suffix('.json').write_text(json.dumps(report,indent=2),encoding='utf8')
    print(json.dumps(report,indent=2),flush=True)


if __name__=='__main__':
    try:main()
    except (RuntimeError,ValueError)as error:raise SystemExit(str(error))
