-- Bounded physical ejections. Spent cases never contribute impact damage.
local M={}
local loose={}
local function valid(e)return e and not e:IsNull()end
function M.Case(host,position,direction)
    local e=SpawnEntityFromTableSynchronous('prop_physics',{
        model='models/weapons/vr_shellcases/pistol_shellcase01.vmdl',origin=position,
        angles=QAngle(0,0,0),physdamagescale=0,vscripts='weapon_debris.lua'})
    if not valid(e)then return end
    e:Attribute_SetIntValue('melee_weapon',1)
    if e.SetMass then e:SetMass(.02)end
    e:ApplyAbsVelocityImpulse(direction*90+Vector(0,0,45));SetPhysAngularVelocity(e,Vector(120,220,170))
    loose[#loose+1]=e
    for i=#loose,1,-1 do if not valid(loose[i])then table.remove(loose,i)end end
    if #loose>32 then
        for i,p in ipairs(loose)do
            if p:Attribute_GetIntValue('debris_held',0)==0 then UTIL_Remove(p);table.remove(loose,i);break end
        end
    end
end
return M
