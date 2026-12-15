-- Bolts keep moving after a gun is dropped. A single controller owns updates.
local mathlib=require('weapon_ballistics')
local targets=require('weapon_targets')
local M={}
local projectiles={}
local lodged={}
local function valid(e)return e and not e:IsNull()end
function M.Bolt(host,source,owner,position,direction,profile)
    local angles=RotateOrientation(VectorToAngles(direction),QAngle(0,-90,0))
    local visual=SpawnEntityFromTableSynchronous('prop_dynamic_override',{model=profile.projectileModel,origin=position,
        angles=angles,solid=0,disableshadows=true})
    local fire=nil
    if profile.damageType==8 and valid(visual)then
        fire=SpawnEntityFromTableSynchronous('info_particle_system',{
            targetname='arena_pyro_'..visual:GetEntityIndex(),origin=position,start_active=1,
            effect_name='particles/vtmbvr/arena_pyro.vpcf'})
        if valid(fire)then fire:SetParent(visual,'ammo_tip');fire:SetLocalOrigin(Vector(0,0,0))end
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
            if valid(p.fire)then
                p.fire:SetParent(nil,'')
                p.fire:SetAbsOrigin(hit.position)
                DoEntFireByInstanceHandle(p.fire,'Stop','',hit.blocked and 1.5 or 0,nil,nil)
                DoEntFireByInstanceHandle(p.fire,'Kill','',1.85,nil,nil)
            end
            if valid(p.visual)and hit.project and hit.normal and not hit.entity then
                local dir=p.velocity:Normalized()
                local tip=p.visual:ScriptLookupAttachment('ammo_tip')
                local depth=tip and tip>0 and (p.visual:GetAttachmentOrigin(tip)-p.visual:GetAbsOrigin()):Length()or 3
                p.visual:SetAbsOrigin(hit.position-dir*math.max(.5,depth-.45))
                p.visual:SetEntityName('fightbox_lodged_'..p.visual:GetEntityIndex())
                lodged[#lodged+1]=p.visual
                if #lodged>12 then
                    local old=table.remove(lodged,1)
                    if valid(old)then UTIL_Remove(old)end
                end
            elseif valid(p.visual)then UTIL_Remove(p.visual)end
            table.remove(projectiles,i)
        else
            p.position=nextPosition;p.velocity=nextVelocity
            if valid(p.visual) then
                local a=RotateOrientation(VectorToAngles(nextVelocity),QAngle(0,-90,0))
                p.visual:SetAbsOrigin(nextPosition);p.visual:SetAbsAngles(a.x,a.y,a.z)
            end
        end
    end
    return #projectiles>0 and .016 or nil
end
function M.Clear()
    for _,e in ipairs(Entities:FindAllByClassname('info_particle_system'))do
        if e:GetName():find('^arena_pyro_')then UTIL_Remove(e)end
    end
    for _,e in ipairs(lodged)do if valid(e)then UTIL_Remove(e)end end
    lodged={}
    for _,p in ipairs(projectiles) do
        if valid(p.fire)then UTIL_Remove(p.fire)end
        if valid(p.visual)then UTIL_Remove(p.visual)end
    end
    projectiles={}
end
function M.Count()return #projectiles end
return M
