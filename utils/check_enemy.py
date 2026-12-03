"""Exercise hit-region selection, repeated hits, death and reset without a game."""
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
    root=Path(__file__).resolve().parents[1]
    lua.globals().scripts=(root/'scripts/vscripts').as_posix()
    result=lua.execute(r'''
        package.path=scripts..'/?.lua;'..package.path
        local v={};v.__index=v
        function Vector(x,y,z)return setmetatable({x=x,y=y,z=z},v)end
        function v.__sub(a,b)return Vector(a.x-b.x,a.y-b.y,a.z-b.z)end
        function v.__add(a,b)return Vector(a.x+b.x,a.y+b.y,a.z+b.z)end
        function v.__mul(a,b)return Vector(a.x*b,a.y*b,a.z*b)end
        function v:Dot(b)return self.x*b.x+self.y*b.y+self.z*b.z end
        function QAngle(x,y,z)return Vector(x,y,z)end
        function RotatePosition(_,_,p)return p end
        function Time()return 0 end
        Entities={GetLocalPlayer=function()return nil end}
        local data=require('enemy_data');assert(#data.regions==18)
        local attributes,thinks,changes={},{},{}
        local actor={}
        thisEntity=actor
        function actor:IsNull()return false end
        function actor:GetName()return 'test_enemy' end
        function actor:GetAbsOrigin()return self.origin or Vector(0,0,0)end
        function actor:SetAbsOrigin(p)self.origin=p end
        function actor:GetAngles()return Vector(0,0,0)end
        function actor:SetAbsAngles()end
        function actor:GetForwardVector()return Vector(1,0,0)end
        function actor:Attribute_GetIntValue(k,d)local n=attributes[k];if n==nil then return d end;return n end
        function actor:Attribute_SetIntValue(k,n)attributes[k]=n end
        function actor:SetHealth(n)self.health=n end
        function actor:SetGraphParameterEnum(_,n)changes[#changes+1]=n end
        function actor:SetContextThink(k,fn,delay)thinks[k]=fn end
        function actor:ScriptLookupAttachment(name)
            for i,b in ipairs(data.regions)do if b.attachment==name then return i end end
            return 0
        end
        function actor:GetAttachmentOrigin(i)return Vector(i*100,0,0)end
        function actor:GetAttachmentAngles()return Vector(0,0,0)end
        print=function()end
        dofile(scripts..'/enemy.lua');Activate(0)
        assert(attributes.enemy_health==120 and actor.health==10000)
        local front={IsNull=function()return false end,GetAbsOrigin=function()return Vector(100,0,0)end}
        local checked=0
        for i,box in ipairs(data.regions)do
            EnemyReset();OnTakeDamage({damage=10,damage_position=actor:GetAttachmentOrigin(i),attacker=front})
            assert(attributes.enemy_group==box.group,box.name)
            assert(attributes.enemy_health==110 and attributes.enemy_hits==1)
            local previous=changes[#changes]
            OnTakeDamage({damage=10,damage_position=actor:GetAttachmentOrigin(i),attacker=front})
            assert(changes[#changes]~=previous,'Repeated hit must restart reaction')
            thinks.EnemyRecover();assert(changes[#changes]==0)
            checked=checked+1
        end
        EnemyReset();OnTakeDamage({damage=0});assert(attributes.enemy_hits==0)
        OnTakeDamage({damage=120,damage_position=Vector(200,0,0),attacker=front})
        assert(attributes.enemy_dead==1 and attributes.enemy_health==0 and not thinks.EnemyRecover)
        local n=#changes;OnTakeDamage({damage=1});assert(#changes==n)
        Activate(2);assert(attributes.enemy_dead==1,'Save restore must retain death')
        EnemyReset();assert(attributes.enemy_dead==0 and attributes.enemy_health==120 and changes[#changes]==0)
        return {regions=checked,repeatedHits=checked,deathReset=true,saveRestore=true,nativeWeaponTested=false}
    ''')
    print(json.dumps(dict(result),indent=2))


if __name__=='__main__':main()
