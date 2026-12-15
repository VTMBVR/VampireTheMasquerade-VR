-- Tracked presentation for the three restored melee props. Native two-hand
-- physics can lose the final release when the secondary controller lets go.
-- Keep normal physics on the bench. Only the tracked visual drives the
-- existing melee script while held.
local M={}
local active=nil
local zero=Vector(0,0,0)
local function valid(e)return e and not e:IsNull()end
local function hands()return require('weapon_hands')end
local function down(h)return valid(h)and (hands().Button(h,3)or hands().Button(h,4))end
local function inv(a)
    return RotateOrientation(RotateOrientation(QAngle(0,0,-a.z),QAngle(-a.x,0,0)),QAngle(0,-a.y,0))
end
local function v(a,p)return RotatePosition(zero,a,p)end
function M.Enabled(p)
    return p and (p.id=='avamp_blade'or p.id=='chang_claw'or p.id=='sheriff_sword')
end
function M.Held(id)
    if active and valid(active.visual)and (active.id==id or active.support==id)then return active.visual end
end
function M.HandFor(e)
    if active and active.visual==e then return active.hand,active.id end
end
local function pose(g)
    local rotation=g.rotation
    if g.twoHands then
        local off=hands().Hand(1-g.id)
        local side=nil
        if down(off)and (not hands().Held(1-g.id)or g.support)then
            local origin=hands().GripOrigin(g.hand)
            local delta=origin-hands().GripOrigin(off)
            local size=delta:Length()
            local h=g.hand:GetAttachmentAngles(g.socket)
            local localDelta=v(inv(h),delta)
            local up=v(g.rotation,Vector(0,0,1))
            if size>3 and size<15 and (g.support or (localDelta-up*7.5):Length()<3.8)then
                local z=localDelta:Normalized()
                local x=v(g.rotation,Vector(1,0,0))
                x=x-z*x:Dot(z)
                if x:Length()>.1 then
                    local a=VectorToAngles(x:Normalized())
                    local roll=math.deg(math.atan2(z:Dot(v(a,Vector(0,-1,0))),z:Dot(v(a,Vector(0,0,1)))))
                    rotation=QAngle(a.x,a.y,roll)
                    side=1-g.id
                end
            end
        end
        if side~=g.support then
            g.support=side
            g.visual:Attribute_SetIntValue('weapon_support_side',side and side+1 or 0)
            if side and off.FireHapticPulse then pcall(off.FireHapticPulse,off,1)end
        end
    end
    g.visual:SetLocalAngles(rotation.x,rotation.y,rotation.z)
    g.visual:SetLocalOrigin(v(rotation,g.offset)*-1)
end
function M.Take(world,h)
    local data=require('weapon_data')
    local index=world:Attribute_GetIntValue('weapon_index',0)
    local profile=data.weapons[data.order[index]]
    if not M.Enabled(profile)or not down(h)or active then return false end
    local id=h==hands().Hand(0)and 0 or 1
    local slot=h:ScriptLookupAttachment('vr_controller_hold')
    if not slot or slot<=0 then return false end
    local e=SpawnEntityFromTableSynchronous('prop_dynamic_override',{
        targetname='arena_carry_pending',model=world:GetModelName(),solid=0,
        origin=world:GetAbsOrigin(),angles=QAngle(0,0,0),vscripts='arsenal_weapon.lua'})
    if not valid(e)then return false end
    local i=e:ScriptLookupAttachment(id==0 and 'vr_controller_held_left'or'vr_controller_held_right')
    local s=e:GetPrivateScriptScope()
    if not i or i<=0 or not s or not s.WeaponConfigure then UTIL_Remove(e);return false end
    local old=world:GetPrivateScriptScope()
    local snapshot=old and old.WeaponGetSnapshot and old.WeaponGetSnapshot()
    e:Attribute_SetIntValue('weapon_index',index)
    e:Attribute_SetIntValue('weapon_grip',world:Attribute_GetIntValue('weapon_grip',0))
    active={hand=h,id=id,socket=slot,visual=e,rotation=inv(e:GetAttachmentAngles(i)),
        offset=e:GetAttachmentOrigin(i)-e:GetAbsOrigin(),twoHands=profile.id=='sheriff_sword'}
    if old and old.WeaponCleanup then old.WeaponCleanup()end
    world:SetEntityName('arena_replaced_'..world:GetEntityIndex())
    UTIL_Remove(world)
    e:SetEntityName('fightbox_katana');e:SetParent(h,'vr_controller_hold')
    pose(active)
    s.WeaponConfigure(profile.id,snapshot)
    s.WeaponPickedUp()
    return true
end
function M.Tick()
    local g=active
    if not g then return end
    if not valid(g.visual)then active=nil;return end
    if down(g.hand)then pose(g);return end
    local e=g.visual
    local pos,a=e:GetAbsOrigin(),e:GetAngles()
    local s=e:GetPrivateScriptScope()
    local snapshot=s.WeaponGetSnapshot()
    active=nil
    e:SetParent(nil,'')
    if s.WeaponFinishDrop()then return end
    if not valid(e)or e:GetName()~='fightbox_katana'then return end
    local ok,body=require('arsenal').Spawn(snapshot,pos)
    if ok and valid(body)then body:SetAbsAngles(a.x,a.y,a.z)end
end
return M
