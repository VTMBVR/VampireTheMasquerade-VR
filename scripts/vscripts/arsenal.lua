local data=require('weapon_data')
local hands=require('weapon_hands')
local M={}
local selected=8
local serial=0
local host=nil
local function valid(e)return e and not e:IsNull()end
function M.Precache(context)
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
    for _,path in ipairs({'particles/tracer_fx/pistol_tracer.vpcf','particles/weapon_fx/muzzleflash_pistol_small.vpcf',
        'particles/creatures/blind_zombie/bs_torch_burner_attack.vpcf','particles/entity/env_explosion/explosion_grenade.vpcf',
        'particles/fire_01/env_fire_tiny.vpcf'})do
        PrecacheResource('particle',path,context)
    end
end
function M.Init(entity)
    hands.Start()
    host=entity;selected=entity:Attribute_GetIntValue('arsenal_selection',8)
    require('weapon_holsters').Init(entity)
    require('weapon_optics').Reset()
    selected=math.max(1,math.min(#data.order,selected))
end
function M.Tick()require('weapon_holsters').Tick()end
function M.Selected()return data.weapons[data.order[selected]],selected end
function M.Step(delta)
    selected=(selected-1+delta)%#data.order+1
    if valid(host)then host:Attribute_SetIntValue('arsenal_selection',selected)end
    return M.Selected()
end
function M.Weapon()return Entities:FindByName(nil,'fightbox_katana')end
function M.Held()
    local e=M.Weapon();return valid(e)and(e:Attribute_GetIntValue('weapon_held',0)==1 or e:Attribute_GetIntValue('melee_held',0)==1
        or e:Attribute_GetIntValue('weapon_part_busy',0)==1)
end
function M.Spawn(snapshot,position,takingHand)
    if M.Held()then return false end
    local marker=Entities:FindByName(nil,'fightbox_weapon_spawn');if not valid(marker)then return false end
    local old=M.Weapon()
    if valid(old)then
        local s=old:GetPrivateScriptScope();if s and s.WeaponCleanup then s.WeaponCleanup()end
        UTIL_Remove(old)
    end
    local p=M.Selected()
    local grip=valid(host)and host:Attribute_GetIntValue('arsenal_grip_'..p.index,0)or 0
    local model=p.gripModels and p.gripModels[grip+1]or p.model
    local e=SpawnEntityFromTableSynchronous('prop_physics',{targetname='fightbox_katana',model=model,
        origin=position or marker:GetAbsOrigin()+Vector(0,0,4),angles=QAngle(p.kind=='melee'and 90 or 0,90,0),vscripts='arsenal_weapon.lua',
        carrytype_override=0, -- CarryType_t::CARRY_TYPE_1H_RIGID
        physdamagescale=0,candepositinitemholder=p.kind=='grenade'})
    if not valid(e)then return false end
    e:Attribute_SetIntValue('weapon_index',p.index)
    local scope=e:GetPrivateScriptScope()
    e:Attribute_SetIntValue('weapon_grip',grip)
    if scope and scope.WeaponConfigure then scope.WeaponConfigure(p.id,snapshot)end
    if takingHand then
        e:SetContextThink('ArsenalHandoff',function()
            if valid(e)and valid(takingHand)then hands.Grab(e,takingHand)end
            return nil
        end,.05)
    end
    print('[ARSENAL] SPAWN '..p.id);return true,e
end
function M.Ammo()
    local p=M.Selected();if not p.ammoModel then return false end
    local marker=Entities:FindByName(nil,'fightbox_weapon_spawn');if not valid(marker)then return false end
    local count=0
    for _,e in ipairs(Entities:FindAllByClassname('prop_physics'))do
        if e:Attribute_GetIntValue('weapon_ammo_type',0)>0 then
            local compatible=e:Attribute_GetIntValue('weapon_ammo_type',0)==p.ammoIndex or
                (e:Attribute_GetIntValue('weapon_ammo_kind',0)==2 and
                 e:Attribute_GetIntValue('weapon_ammo_caliber',0)==p.mechanics.caliberId)
            local parent=e.GetMoveParent and e:GetMoveParent()
            if not compatible and e:Attribute_GetIntValue('weapon_ammo_held',0)==0 and not valid(parent)then
                UTIL_Remove(e)
            else count=count+1 end
        end
    end
    if count>=12 then return false end
    local kind=({magazine=1,round=2,bolt=3,tank=4})[p.mechanics.ammoKind]
    local bundle=kind==1 and 2 or(kind==2 and 6 or(kind==3 and 3 or 1))
    local total=bundle+(kind==1 and 4 or 0)
    for i=1,math.min(total,12-count)do
        serial=serial+1;local looseRound=kind==1 and i>bundle
        local model=looseRound and p.mechanics.looseRoundModel or p.ammoModel
        local itemKind=looseRound and 2 or kind
        local quantity=itemKind==1 and p.capacity-1 or(itemKind==4 and p.capacity or 1)
        local e=SpawnEntityFromTableSynchronous('prop_physics',{targetname='arsenal_ammo_'..serial,
            model=model,origin=marker:GetAbsOrigin()+Vector(23,(i-3)*5,8+(i%2)*2),
            angles=QAngle(90,0,0),vscripts='arsenal_ammo.lua',physdamagescale=0,
            carrytype_override=0,candepositinitemholder=true})
        if valid(e)then
            e:Attribute_SetIntValue('weapon_ammo_type',p.ammoIndex)
            e:Attribute_SetIntValue('weapon_ammo_quantity',quantity)
            e:Attribute_SetIntValue('weapon_ammo_capacity',quantity)
            e:Attribute_SetIntValue('weapon_ammo_caliber',p.mechanics.caliberId or 0)
            e:Attribute_SetIntValue('weapon_ammo_kind',itemKind)
            e:Attribute_SetIntValue('weapon_ammo_insert_ready',1)
            e:Attribute_SetIntValue('melee_weapon',1)
            if e.SetMass then e:SetMass(itemKind==2 and .015 or .06)end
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
    for _,e in ipairs(Entities:FindAllByClassname('prop_physics'))do
        local parent=e.GetMoveParent and e:GetMoveParent()
        if e:Attribute_GetIntValue('weapon_ammo_type',0)>0 and e:Attribute_GetIntValue('weapon_ammo_held',0)==0 and not valid(parent)then UTIL_Remove(e)end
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
