"""Check pursuit, obstruction, melee windup and hit interruption scenarios."""
import argparse
import json
from pathlib import Path
import sys


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--lua-runtime',type=Path)
    args=parser.parse_args()
    if args.lua_runtime:sys.path.insert(0,str(args.lua_runtime))
    from lupa import LuaRuntime
    lua=LuaRuntime(unpack_returned_tuples=True)
    lua.globals().scripts=(Path(__file__).resolve().parents[1]/'scripts/vscripts').as_posix()
    result=lua.execute(r'''
        package.path=scripts..'/?.lua;'..package.path
        local V={};V.__index=V
        function Vector(x,y,z)return setmetatable({x=x,y=y,z=z},V)end
        function V.__sub(a,b)return Vector(a.x-b.x,a.y-b.y,a.z-b.z)end
        function V.__add(a,b)return Vector(a.x+b.x,a.y+b.y,a.z+b.z)end
        function V.__mul(a,n)return Vector(a.x*n,a.y*n,a.z*n)end
        function V:Dot(b)return self.x*b.x+self.y*b.y+self.z*b.z end
        math.atan2=math.atan
        local now=0
        function Time()return now end
        local actor={pos=Vector(0,256,0),yaw=270,attrs={}}
        function actor:IsNull()return false end
        function actor:GetAbsOrigin()return self.pos end
        function actor:SetAbsOrigin(p)self.pos=p end
        function actor:GetAngles()return Vector(0,self.yaw,0)end
        function actor:SetAbsAngles(_,y)self.yaw=y end
        function actor:GetForwardVector()return Vector(math.cos(math.rad(self.yaw)),math.sin(math.rad(self.yaw)),0)end
        function actor:Attribute_GetIntValue(k,d)local n=self.attrs[k];if n==nil then return d end;return n end
        function actor:Attribute_SetIntValue(k,n)self.attrs[k]=n end
        function actor:GetName()return 'scenario_enemy' end
        function actor:SetContextThink()end
        local player={pos=Vector(0,0,0),health=100}
        function player:IsNull()return false end
        function player:GetAbsOrigin()return self.pos end
        function player:EyePosition()return self.pos+Vector(0,0,64)end
        function player:GetHealth()return self.health end
        function player:TakeDamage(info)self.health=self.health-info.damage end
        Entities={GetLocalPlayer=function()return player end}
        function CreateDamageInfo(_,_,_,_,damage)return {damage=damage}end
        function DestroyDamageInfo()end
        local wall=false;local los=true;local ground=true
        function TraceLine(t)
            if t.endpos.z<t.startpos.z-30 then
                t.hit=ground;t.pos=Vector(t.endpos.x,t.endpos.y,0);t.normal=Vector(0,0,1)
            else t.hit=not los;t.enthit=nil end
        end
        function TraceHull(t)t.hit=wall end
        print=function()end
        local dead=false;local clip
        local ai=require('enemy_ai').New(actor,{play=function(c)clip=c end,dead=function()return dead end,
            durations={enemy_attack_left=.6,enemy_attack_right=.6}})
        local function tick(seconds)
            for _=1,math.floor(seconds/.02)do now=now+.02;ai:Tick()end
        end
        ai:Reset();tick(1)
        assert(actor:GetForwardVector():Dot(Vector(0,-1,0))>.99,
            'Pursuit must face its travel direction, rather than turn east after stepping')
        tick(4)
        assert(actor.pos.y<60 and actor.pos.y>40,'Must approach without overlapping player')
        tick(2);assert(ai.attacks>=1 and ai.landed>=1 and player.health<100,'Melee must damage player')
        local attacks=ai.landed;los=false;tick(2);assert(ai.landed==attacks,'No damage through wall')
        ai:Reset();player.health=100;los=true;wall=true;tick(2)
        assert(actor.pos.y==256,'Must not move through collision')
        wall=false;ground=false;tick(1);assert(actor.pos.y==256,'Must not walk into unsupported gap')
        ground=true;ai:Enable(false);tick(1);assert(actor.pos.y==256,'Disabled target must stand still')
        ai:Enable(true);tick(4)
        while not ai.attack do tick(.02)end
        attacks=ai.landed;ai:Interrupt(.6);tick(.5)
        assert(ai.landed==attacks and not ai.attack,'Hit reaction must cancel pending strike')
        dead=true;local p=actor.pos;tick(1)
        assert(actor.pos==p and ai.state=='dead','Dead actor must not move')
        ai:Enable(true);assert(ai.state=='dead','Enabling AI must not revive a dead pose')
        dead=false;ai:Reset();player.pos=Vector(0,-900,0);actor.pos=Vector(0,210,0);tick(2)
        assert(math.abs(actor.pos.y-256)<5 and ai.state=='idle','Lost target must return home')
        player.pos=Vector(0,500,0);ai:Reset();tick(1)
        assert(actor.pos.y==256,'Player behind an unalerted enemy must not be seen')
        return {pursuit=true,meleeDamage=true,lineOfSight=true,wall=true,ground=true,
            toggle=true,hitInterrupt=true,death=true,returnHome=true,fieldOfView=true}
    ''')
    print(json.dumps(dict(result),indent=2))


if __name__=='__main__':main()
