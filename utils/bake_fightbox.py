"""Bake the arena reflection probe in a temporary, owned Alyx tools process."""
import argparse
from pathlib import Path
import socket
import struct
import subprocess
import time

from alyx_sdk import resolve_addon
import dialogue_preview as console
from vconsole_command import command


def has_cubemap(vpk):
    if not vpk.is_file():return False
    with vpk.open('rb')as f:
        sig,version,size=struct.unpack('<3I',f.read(12))
        if sig!=0x55aa1234 or version not in(1,2):return False
        f.seek(28 if version==2 else 12)
        return b'env_cubemap_array\0'in f.read(size)


def bake(sdk,addon=None,timeout=180):
    root=Path(__file__).resolve().parents[1];paths=resolve_addon(sdk,root,addon)
    try:
        s=socket.create_connection(('127.0.0.1',29000),.3);s.close()
    except OSError:pass
    else:raise RuntimeError('Close the running Alyx/tools console before baking reflection probes.')
    game=Path(sdk)/'game/bin/win64/hlvr.exe';vpk=paths.runtime/'maps/fight_box.vpk'
    process=subprocess.Popen([str(game),'-tools','-novr','-vconsole','-console','-condebug',
        '-windowed','-w','1280','-h','800','-x','60','-y','1500','-addon',paths.name,
        '+r_always_render_all_windows','1'],
        cwd=game.parent,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,
        creationflags=getattr(subprocess,'CREATE_NO_WINDOW',0))
    console.command=lambda text,_timeout:command(text,2.,port=29000)
    deadline=time.monotonic()+timeout
    def wait_for(predicate):
        while time.monotonic()<deadline:
            if process.poll()is not None:raise RuntimeError('Alyx tools exited during reflection baking.')
            try:
                if predicate():return
            except OSError:pass
            time.sleep(.4)
        raise TimeoutError('Reflection baking timed out.')
    try:
        wait_for(lambda:'mainmenu'in console.send('status'))
        print(console.send('addon_tools_map fight_box')[-600:],flush=True)
        requested=time.monotonic()
        def map_ready():
            nonlocal requested
            status=console.send('status')
            if 'active 1000000'in status and 'fight_box'in status:return True
            if 'mainmenu'in status and time.monotonic()-requested>5:
                console.send('addon_tools_map fight_box');requested=time.monotonic()
            return False
        wait_for(map_ready)
        stamp=vpk.stat().st_mtime_ns
        print(console.send('buildcubemaps')[-1000:],flush=True)
        wait_for(lambda:vpk.stat().st_mtime_ns!=stamp and has_cubemap(vpk))
        wait_for(lambda:'active 1000000'in console.send('status'))
        print('Reflection array installed in '+str(vpk),flush=True)
    finally:
        try:console.send('quit')
        except OSError:pass
        try:process.wait(timeout=8)
        except subprocess.TimeoutExpired:
            process.terminate();process.wait(timeout=5)
    return vpk


if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('--alyx-root',type=Path,required=True);p.add_argument('--addon');a=p.parse_args()
    bake(a.alyx_root,a.addon)
