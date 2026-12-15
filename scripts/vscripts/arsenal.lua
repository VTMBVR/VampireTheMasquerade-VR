local data=require('weapon_data')
local hands=require('weapon_hands')
local native=require('arsenal_native')
local backpack=require('arsenal_backpack')
local gripPose=require('weapon_grip_pose')
local M={}
local selected=8
local serial=0
local host=nil
local prepareTable=false
local function valid(e)return e and not e:IsNull()end
function M.Precache(context)
    native.Precache(context)
    require('weapon_impacts').Precache(context)
    gripPose.Precache(context)
    for _,path in ipairs({'models/props/max/handposes/handpose_grabpole.vmdl',
        'models/props/max/handposes/handpose_grabbox.vmdl','models/props/handposes/handpose_knob.vmdl',
        'models/weapons/vr_shellcases/pistol_shellcase01.vmdl'})do PrecacheModel(path,context)end
    PrecacheModel('maps/fight_box/entities/fightbox_scope_surface_21003.vmdl',context)
    local seen={}
    local function visit(value)
        if type(value)=='table'then for _,v in pairs(value)do visit(v)end
        elseif type(value)=='string'and value:sub(-5)=='.vmdl'and not seen[value]then
            seen[value]=true;PrecacheModel(value,context)
        end
    end
    visit(data.weapons)
    for _,id in ipairs(data.order)do
        local p=data.weapons[id];PrecacheModel(p.model,context)
        if p.ammoModel then PrecacheModel(p.ammoModel,context)end
        if p.projectileModel then PrecacheModel(p.projectileModel,context)end
    end
    for _,path in ipairs({
        'particles/tracer_fx/pistol_tracer.vpcf','particles/weapon_fx/muzzleflash_pistol_small.vpcf',
        'particles/vtmbvr/arena_flare.vpcf','particles/vtmbvr/arena_flare_core.vpcf',
        'particles/vtmbvr/arena_flare_cloud.vpcf','particles/vtmbvr/arena_pyro.vpcf',
        'particles/entity/env_explosion/explosion_grenade.vpcf',
        'particles/fire_01/env_fire_tiny.vpcf'})do
        PrecacheResource('particle',path,context)
    end
end
function M.Init(entity,activationType,training)
    hands.Start()
    gripPose.Init()
    host=entity;selected=entity:Attribute_GetIntValue('arsenal_selection',8)
    require('weapon_holsters').Init(entity)
    require('weapon_optics').Reset()
    local weapon=M.Weapon();if valid(weapon)then weapon:Attribute_SetIntValue('weapon_handoff_pending',0)end
    native.Init(activationType==0,entity)
    backpack.Init(entity,training)
    selected=math.max(1,math.min(#data.order,selected))
    -- The Hammer placeholder uses detachable two-hand physics. Replace it
    -- once, after map activation, using the same factory as the arena button.
    -- Never replace the player's restored item when loading a save.
    prepareTable=activationType==0 and data.order[selected]=='katana'
end
function M.Tick()
    if prepareTable then
        prepareTable=false
        local e=M.Weapon()
        if valid(e)and not M.Held()and e:GetModelName():find('/katana/',1,true)then M.Spawn()end
    end
    native.Tick()
    require('arena_carry').Tick()
    gripPose.Tick()
    backpack.Tick()
    local weapon=M.Weapon()
    hands.PickupMagazines(weapon)
    if valid(weapon)and weapon:GetClassname()=='prop_physics'and not M.Held()then
        local attachment=weapon:ScriptLookupAttachment('hand_attachment')
        local point=attachment and attachment>0 and weapon:GetAttachmentOrigin(attachment)or weapon:GetAbsOrigin()
        local nearest=nil;local distance=6
        for id=0,1 do
            local hand=hands.Hand(id)
            if valid(hand)and not hands.Held(id)and(hands.Button(hand,3)or hands.Button(hand,4))then
                local d=(hands.GripOrigin(hand)-point):Length()
                if d<distance or(not nearest and hands.BenchTarget(hand,weapon))then
                    nearest=hand;distance=d
                end
            end
        end
        if nearest then
            -- A distant Use on a scripted prop does not run the native
            -- gravity-glove path. Bring the handle to the requesting hand
            -- first. BenchTarget has already checked visibility.
            if require('arena_carry').Take(weapon,nearest)then return end
            if distance>6 then
                local offset=weapon:GetAbsOrigin()-point
                weapon:SetAbsOrigin(hands.GripOrigin(nearest)+offset)
            end
            weapon:Attribute_SetIntValue('weapon_handoff_pending',1)
            hands.Grab(weapon,nearest)
            weapon:SetContextThink('ArsenalPickupPending',function()
                if valid(weapon)then weapon:Attribute_SetIntValue('weapon_handoff_pending',0)end
                return nil
            end,.15)
        end
    end
    require('weapon_holsters').Tick()
end
function M.Selected()return data.weapons[data.order[selected]],selected end
function M.Step(delta)
    selected=(selected-1+delta)%#data.order+1
    if valid(host)then host:Attribute_SetIntValue('arsenal_selection',selected)end
    return M.Selected()
end
function M.Weapon()return Entities:FindByName(nil,'fightbox_katana')end
function M.Held()
    local e=M.Weapon();return valid(e)and(e:Attribute_GetIntValue('weapon_held',0)==1 or e:Attribute_GetIntValue('melee_held',0)==1
        or e:Attribute_GetIntValue('weapon_part_busy',0)==1 or e:Attribute_GetIntValue('weapon_native_pending',0)==1
        or e:Attribute_GetIntValue('weapon_handoff_pending',0)==1)
end
function M.Spawn(snapshot,position,takingHand)
    if M.Held()then return false end
    local marker=Entities:FindByName(nil,'fightbox_weapon_spawn');if not valid(marker)then return false end
    local old=M.Weapon()
    if valid(old)then
        local s=old:GetPrivateScriptScope();if s and s.WeaponCleanup then s.WeaponCleanup()end
    end
    gripPose.Cleanup();native.ReleaseDisplay()
    if valid(old)then UTIL_Remove(old)end
    local p=M.Selected()
    local grip=valid(host)and host:Attribute_GetIntValue('arsenal_grip_'..p.index,0)or 0
    local model=p.gripModels and p.gripModels[grip+1]or p.model
    local origin=position or marker:GetAbsOrigin()+Vector(0,0,4)
    local angles=QAngle(p.kind=='melee'and 90 or 0,90,0)
    if not position and native.Enabled(p)then
        -- The marker sits seven units above the bench. Lay the model on
        -- its side with a small clearance instead of dropping it upright.
        origin=marker:GetAbsOrigin()+Vector(0,0,-4)
        angles=QAngle(90,90,0)
    end
    local e
    if native.Enabled(p)then e=native.Spawn(p,model,grip,snapshot,origin,angles)
    else e=SpawnEntityFromTableSynchronous('prop_physics',{targetname='fightbox_katana',model=model,
        origin=origin,angles=angles,vscripts='arsenal_weapon.lua',
        carrytype_override='CARRY_TYPE_1H_RIGID',
        inertiaScale=p.kind=='melee'and .15 or 1,
        physdamagescale=0,candepositinitemholder=false})end
    if not valid(e)then return false end
    e:Attribute_SetIntValue('weapon_index',p.index)
    if require('arena_carry').Enabled(p)then DoEntFireByInstanceHandle(e,'DisablePickup','',0,nil,nil)end
    local scope=e:GetPrivateScriptScope()
    e:Attribute_SetIntValue('weapon_grip',grip)
    if scope and scope.WeaponConfigure then scope.WeaponConfigure(p.id,snapshot)end
    if takingHand then
        e:Attribute_SetIntValue('weapon_handoff_pending',1)
        e:SetContextThink('ArsenalHandoff',function()
            if valid(e)then
                e:Attribute_SetIntValue('weapon_handoff_pending',0)
                if valid(takingHand)then hands.Grab(e,takingHand)end
            end
            return nil
        end,.05)
    end
    print('[ARSENAL] SPAWN '..p.id);return true,e
end
function M.Ammo()
    local p=M.Selected();if not p.ammoModel then return false end
    local marker=Entities:FindByName(nil,'fightbox_weapon_spawn');if not valid(marker)then return false end
    local kind=({magazine=1,round=2,bolt=3,tank=4})[p.mechanics.ammoKind]
    local bundle=kind==1 and 2 or(kind==2 and 3 or 1)
    -- A refill replaces only unattended training props. A picked-up item,
    -- a saved item or a previously dropped magazine is not a dispenser.
    for _,e in ipairs(backpack.Items())do
        if e:GetName():find('^arsenal_ammo_') and e:Attribute_GetIntValue('weapon_ammo_held',0)==0
            and not valid(e:GetMoveParent())and not hands.HandFor(e)then hands.ConsumeAmmo(e)end
    end
    for i=1,bundle do
        repeat serial=serial+1 until not valid(Entities:FindByName(nil,'arsenal_ammo_'..serial))
        local itemKind=kind
        local quantity=backpack.Quantity(p,kind)
        local point=marker:GetAbsOrigin()+Vector(23,(i-3)*6,-3+(i%2))
        -- Small rolling items used to bounce off the far lip on the first
        -- physics step. Place them just above the actual tabletop instead.
        if itemKind==2 then
            local above=marker:GetAbsOrigin()+Vector(19,(i-3)*6,0)
            local surface={startpos=above,endpos=above-Vector(0,0,12),mask=33636363}
            TraceLine(surface)
            point=surface.hit and surface.pos+Vector(0,0,1.25)or above
        end
        local e=backpack.Create(p,itemKind,quantity,point,QAngle(itemKind==2 and 0 or 90,0,0),'arsenal_ammo_'..serial)
        if valid(e)then
            hands.SetPhysicsMass(e,itemKind==2 and .015 or .06)
        end
    end
    print('[ARSENAL] AMMO '..p.id);return true
end
function M.CycleGrip()
    if M.Held()then return false end
    local p=M.Selected();local grip=(host:Attribute_GetIntValue('arsenal_grip_'..p.index,0)+1)%3
    host:Attribute_SetIntValue('arsenal_grip_'..p.index,grip)
    local e=M.Weapon();local s=valid(e)and e:GetPrivateScriptScope()
    local saved=valid(e)and e:Attribute_GetIntValue('weapon_index',0)==p.index and s and s.WeaponGetSnapshot and s.WeaponGetSnapshot()or nil
    return M.Spawn(saved)
end
function M.Grip()
    local p=M.Selected();return host and host:Attribute_GetIntValue('arsenal_grip_'..p.index,0)or 0
end
function M.ClearAmmo()
    for _,e in ipairs(backpack.Items())do
        local parent=e.GetMoveParent and e:GetMoveParent()
        if e:Attribute_GetIntValue('weapon_ammo_type',0)>0 and e:Attribute_GetIntValue('weapon_ammo_held',0)==0 and not valid(parent)then hands.ConsumeAmmo(e)end
    end
end
function M.Mode()
    local e=M.Weapon();local s=valid(e)and e:GetPrivateScriptScope()
    if not valid(e)or e:Attribute_GetIntValue('weapon_index',0)~=selected then return false end
    return s and s.WeaponMode and s.WeaponMode()or false
end
function M.HandOccupied(hand)
    local e=M.Weapon()
    if not M.Held()or not valid(e)then return false end
    return (e:GetAbsOrigin()-hand:GetAbsOrigin()):Length()<14
end
return M
