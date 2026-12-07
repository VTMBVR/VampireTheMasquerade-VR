-- Bolts keep moving after a gun is dropped. A single controller owns updates.
local mathlib=require('weapon_ballistics')
local targets=require('weapon_targets')
local M={}
local projectiles={}
local function valid(e)return e and not e:IsNull()end
function M.Bolt(host,source,owner,position,direction,profile)
    local angles=RotateOrientation(VectorToAngles(direction),QAngle(0,-90,0))
    local visual=SpawnEntityFromTableSynchronous('prop_dynamic',{model=profile.projectileModel,origin=position,
        angles=angles,solid=0,disableshadows=true})
    local fire=nil
    if profile.id=='crossbow_flaming'and valid(visual)then
        fire=ParticleManager:CreateParticle('particles/fire_01/env_fire_tiny.vpcf',1,visual)
        ParticleManager:SetParticleControl(fire,0,position)
    end
    projectiles[#projectiles+1]={source=source,owner=owner,position=position,velocity=direction*1800,
        visual=visual,damage=profile.damage,kind=profile.damageType,fire=fire,expires=Time()+6}
    host:SetContextThink('WeaponProjectiles',function()return M.Tick()end,.016)
end
function M.Tick()
    local now=Time()
    for i=#projectiles,1,-1 do
        local p=projectiles[i];local dt=math.min(.04,now-(p.lastTime or now-.016));p.lastTime=now
        local nextPosition,nextVelocity=mathlib.Advance(p.position,p.velocity,dt,180)
        local hit=targets.Trace(p.position,nextPosition,p.source,.4)
        if hit.blocked or now>=p.expires or not valid(p.source) then
            if hit.entity and valid(p.source) then targets.Damage(p.source,p.owner,hit.entity,p.damage,p.kind,hit.position,p.velocity*.02) end
            if p.fire then ParticleManager:DestroyParticle(p.fire,false);ParticleManager:ReleaseParticleIndex(p.fire)end
            if valid(p.visual) then UTIL_Remove(p.visual) end;table.remove(projectiles,i)
        else
            p.position=nextPosition;p.velocity=nextVelocity
            if p.fire then ParticleManager:SetParticleControl(p.fire,0,nextPosition)end
            if valid(p.visual) then
                local a=RotateOrientation(VectorToAngles(nextVelocity),QAngle(0,-90,0))
                p.visual:SetAbsOrigin(nextPosition);p.visual:SetAbsAngles(a.x,a.y,a.z)
            end
        end
    end
    return #projectiles>0 and .016 or nil
end
function M.Clear()
    for _,p in ipairs(projectiles) do
        if p.fire then ParticleManager:DestroyParticle(p.fire,false);ParticleManager:ReleaseParticleIndex(p.fire)end
        if valid(p.visual)then UTIL_Remove(p.visual)end
    end
    projectiles={}
end
function M.Count()return #projectiles end
return M
