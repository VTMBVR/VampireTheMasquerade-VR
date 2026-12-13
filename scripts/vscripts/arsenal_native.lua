-- Native Alyx inventory/hand attachment with the arsenal's physical mechanisms.
local M={}
local catalog=require('weapon_data')
local current=nil
local prepareEmpty=false
local INVENTORY='bloodlines_arsenal'
local NODRAW=32
local function valid(e)return e and not e:IsNull()end
local function primary()
    local player=Entities:GetLocalPlayer()
    local avatar=valid(player)and player:GetHMDAvatar()
    local id=Convars:GetBool('hlvr_left_hand_primary')and 0 or 1
    return valid(avatar)and avatar:GetVRHand(id)or nil,id,player
end
local function nativeEntity()
    local entity=Entities:FindByName(nil,INVENTORY)
    return valid(entity)and entity:GetClassname()=='hlvr_weapon_generic_pistol'and entity or nil
end
local function grabPressed(player,hand)
    local literal=hand:GetLiteralHandType()
    return player:IsDigitalActionOnForHand(literal,3)or player:IsDigitalActionOnForHand(literal,4)
end
local function active(native)
    local hand,id,player=primary()
    if not valid(native)or native:GetClassname()~='hlvr_weapon_generic_pistol'or native:GetName()~=INVENTORY or not valid(hand)then return nil end
    local criteria={};player:GatherCriteria(criteria)
    if criteria.primaryhand_active_attachment=='hlvr_weapon_generic_pistol'then return hand,id end
    return nil
end
local function show(entity,on)
    if not valid(entity)then return end
    if on then entity:RemoveEffects(NODRAW)else entity:AddEffects(NODRAW)end
end
local function showVisual(entity,on)
    if not valid(entity)then return end
    show(entity,on)
    for _,child in ipairs(entity:GetChildren())do
        if child:GetClassname()=='prop_animinteractable'then show(child,on)
        elseif child:GetClassname()=='prop_handpose'then show(child,false)end
    end
end
local function hideNative(native,visual)
    show(native,false)
    for _,child in ipairs(native:GetChildren())do
        if child:GetMoveParent()==native and child~=visual then
            show(child,false)
            -- NODRAW alone leaves the stock pistol slide interactive. Its
            -- invisible grab volume can pull the off hand away from a revolver.
            local kind=child:GetClassname()
            if (kind=='prop_animinteractable'or kind=='hlvr_generic_pistol_slide_interactable')and
                child:Attribute_GetIntValue('arsenal_carrier_locked',0)==0 then
                DoEntFireByInstanceHandle(child,'DisableInteraction','1',0,nil,nil)
                DoEntFireByInstanceHandle(child,'ForcePlayerRelease','',0,nil,nil)
                child:Attribute_SetIntValue('arsenal_carrier_locked',1)
            elseif kind=='prop_handpose'and child:Attribute_GetIntValue('arsenal_carrier_locked',0)==0 then
                DoEntFireByInstanceHandle(child,'SetAutoGrip','0',0,nil,nil)
                DoEntFireByInstanceHandle(child,'Disable','',0,nil,nil)
                child:Attribute_SetIntValue('arsenal_carrier_locked',1)
            end
        end
    end
end
local function removeAttachment(removes)
    local hand=primary();if not valid(hand)then return end
    -- Alyx requires these four attachments to be restored before weapons.
    local order={'hlvr_prop_renderable_glove','hand_use_controller','worldui_interact_controller','hlvr_weaponswitch_controller'}
    local special,rest,seen={},{},{}
    local attachment=hand:GetHandAttachment()
    while valid(attachment)do
        if not(removes and removes[attachment])and not seen[attachment]then
            seen[attachment]=true
            local name=attachment:GetClassname();local reserved=false
            for _,key in ipairs(order)do if name==key then special[key]=attachment;reserved=true end end
            if not reserved then table.insert(rest,1,attachment)end
        end
        hand:RemoveHandAttachmentByHandle(attachment)
        attachment=hand:GetHandAttachment()
    end
    for _,name in ipairs(order)do if special[name]then hand:AddHandAttachment(special[name])end end
    for _,entity in ipairs(rest)do hand:AddHandAttachment(entity)end
    local empty=special.hand_use_controller
    if valid(empty)then hand:AddHandAttachment(empty);hand:AddHandAttachment(empty)end
end
function M.EmptyPrimary()
    local hand,_,player=primary()
    if not valid(hand)or not valid(hand:GetHandAttachment())then return false end
    local criteria={};player:GatherCriteria(criteria)
    if criteria.primaryhand_active_attachment~='hand_use_controller'then removeAttachment(nil)end
    return true
end
function M.Enabled(profile)return profile.kind=='gun'and profile.nativeModel~=nil end
function M.Precache(context)
    for _,name in ipairs({'vr_alyxgun','vr_alyxgun_lhand','vr_alyxgun_slide_anim_interact',
        'vr_alyxgun_slide_anim_interact_lhand','vr_alyxgun_clip','vr_alyxgun_clip_lhand','vr_alyxgun_bullet'})do
        PrecacheModel('models/weapons/vr_alyxgun/'..name..'.vmdl',context)
    end
    PrecacheModel('models/interface/inventory/pistol_interface_ui.vmdl',context)
end
function M.Register(world,profile,model,grip,snapshot)
    current={world=world,profile=profile,model=profile.nativeModel or model,grip=grip or 0,snapshot=snapshot}
end
local function acquisitionItem(profile)
    local prefix='models/weapons/vr_alyxgun/'
    local entity=SpawnEntityFromTableSynchronous('item_hlvr_weapon_generic_pistol',{
        targetname='_arsenal_native_acquisition',model=prefix..'vr_alyxgun.vmdl',
        origin=Vector(0,0,-4096),angles=QAngle(0,0,0),physdamagescale=0,
        inventory_name=INVENTORY,inventory_position=8,
        inventory_model='models/interface/inventory/pistol_interface_ui.vmdl',
        set_spawn_ammo=-1,ammo_per_clip=profile.capacity,damage=0,attack_interval=profile.interval,
        clip_grab_dist=.01,bullet_count_anim_rate=1,slide_interact_min_dist=.01,slide_interact_max_dist=.02,
        bottom_grip_min_dist=.01,bottom_grip_max_dist=.02,bottom_grip_disengage_dist=.03,
        model_right_handed=prefix..'vr_alyxgun.vmdl',model_left_handed=prefix..'vr_alyxgun_lhand.vmdl',
        slide_model_right_handed=prefix..'vr_alyxgun_slide_anim_interact.vmdl',
        slide_model_left_handed=prefix..'vr_alyxgun_slide_anim_interact_lhand.vmdl',
        clip_model_right_handed=prefix..'vr_alyxgun_clip.vmdl',
        clip_model_left_handed=prefix..'vr_alyxgun_clip_lhand.vmdl',
        single_bullet_model=prefix..'vr_alyxgun_bullet.vmdl',
        eject_shell_model='models/weapons/vr_shellcases/pistol_shellcase01.vmdl',
        shoot_sound='',no_ammo_sound='',last_shot_chambered='Pistol.LastShotChambered',
        slide_lock_sound='Pistol.SlideLock',slide_back_sound='AlyxPistol.Slideback',
        slide_close_sound='Pistol.CloseSlide',clip_insert_sound='Pistol.ClipInsert',clip_release_sound='Pistol.ClipRelease',
        muzzle_flash_effect='particles/weapon_fx/muzzleflash_pistol_small.vpcf',
        tracer_effect='particles/tracer_fx/pistol_tracer.vpcf',
        eject_shell_smoke_effect='particles/weapon_fx/weapon_shell_smoke.vpcf',
        glow_effect=prefix..'vr_alyxgun_worlditem_glow.vpcf',
        barrel_smoke_effect='particles/weapon_fx/weapon_pistol_barrel_smoke.vpcf',
        clip_glow_effect=prefix..'vr_alyxgun_clip_glow.vpcf'})
    return entity
end
function M.Spawn(profile,model,grip,snapshot,position,angles)
    local entity=SpawnEntityFromTableSynchronous('prop_physics',{
        targetname='fightbox_katana',model=model,origin=position,angles=angles,
        vscripts='arsenal_weapon.lua',physdamagescale=0,carrytype_override='CARRY_TYPE_1H_RIGID'})
    if valid(entity)then M.Register(entity,profile,model,grip,snapshot)end
    return entity
end
local function acquire(snapshot)
    if not current then return false end
    if current.acquiringSince then return true end
    local existing=nativeEntity()
    if valid(existing)then current.native=existing;return true end
    local hand,id,player=primary();if not valid(hand)then return false end
    local item=acquisitionItem(current.profile);if not valid(item)then return false end
    current.snapshot=snapshot or current.snapshot;current.acquisition=item;current.acquiringSince=Time()
    if valid(current.world)then
        current.world:Attribute_SetIntValue('weapon_native_pending',1)
        showVisual(current.world,false)
    end
    DoEntFireByInstanceHandle(item,'Use',tostring(id),0,player,player)
    return true
end
function M.WorldPickedUp(entity,snapshot)
    if not current or current.world~=entity then return false end
    if current.acquiringSince then return true end
    local hand,_,player=primary()
    local holding=require('weapon_hands').HandFor(entity)
    if valid(holding)then return holding==hand and acquire(snapshot)or false end
    return valid(hand)and grabPressed(player,hand)and acquire(snapshot)or false
end
function M.Grab(entity,hand)
    local main=primary()
    return current and current.world==entity and hand==main and acquire(current.snapshot)or false
end
function M.HandFor(entity)
    if valid(entity)and entity:Attribute_GetIntValue('weapon_native_owner',0)>0 then
        local native=EntIndexToHScript(entity:Attribute_GetIntValue('weapon_native_owner',0))
        return active(native)
    end
    return nil
end
local function inverseAngles(a)
    -- Source composes yaw, pitch, roll. Invert in reverse order.
    local xy=RotateOrientation(QAngle(0,0,-a.z),QAngle(-a.x,0,0))
    return RotateOrientation(xy,QAngle(0,-a.y,0))
end
function M.Follow(entity)
    -- Let the native tracked-hand attachment update every render frame. Server
    -- origin updates lag fast real hands and can disagree with the shown glove.
    local hand=M.HandFor(entity);if not valid(hand)then return end
    local grip=entity:Attribute_GetIntValue('weapon_grip',0)
    local tilt=grip==1 and -8 or(grip==2 and 8 or 0)
    local profile=catalog.weapons[catalog.order[entity:Attribute_GetIntValue('weapon_index',0)]]
    local offset=profile and profile.nativeGripOffset or{0,0,0}
    if entity:GetMoveParent()~=hand then
        -- The hold attachment is rotated relative to the pointer/aim frame on
        -- real controllers. Derive the local mount from the actual aim once;
        -- copying -90 degrees directly into the hold frame turned guns sideways.
        local i=hand:ScriptLookupAttachment('vr_hand_origin')
        local raw=i and i>0 and hand:GetAttachmentAngles(i)or hand:GetAngles()
        local rotation=RotateOrientation(QAngle(raw.x,raw.y,raw.z),QAngle(0,-90,tilt))
        local j=hand:ScriptLookupAttachment('vr_controller_hold')
        local frame=j and j>0 and hand:GetAttachmentAngles(j)or hand:GetAngles()
        local mount=RotateOrientation(inverseAngles(frame),rotation)
        -- SetAbsAngles on a parented prop resolves against the entity root,
        -- not the socket. Supply the full transform in socket space instead.
        entity:SetParent(hand,j and j>0 and 'vr_controller_hold'or '')
        entity:SetLocalAngles(mount.x,mount.y,mount.z)
        entity:SetLocalOrigin(RotatePosition(Vector(0,0,0),mount,Vector(offset[1],offset[2],offset[3])))
    end
end
function M.Held(id)
    if current and valid(current.visual)then
        local hand,heldId=M.HandFor(current.visual)
        if hand and heldId==id then return current.visual end
    end
    return nil
end
function M.Cleanup()
    local removes={}
    for _,entity in ipairs(Entities:FindAllByClassname('hlvr_weapon_generic_pistol'))do
        if entity:GetName()==INVENTORY then removes[entity]=true end
    end
    if current and valid(current.visual)then current.visual:SetParent(nil,'')end
    if current and valid(current.world)then current.world:Attribute_SetIntValue('weapon_native_pending',0)end
    if current and valid(current.acquisition)and current.acquisition:GetClassname()=='item_hlvr_weapon_generic_pistol'then
        UTIL_Remove(current.acquisition)
    end
    current=nil
    if next(removes)then
        removeAttachment(removes)
        for entity in pairs(removes)do if valid(entity)then UTIL_Remove(entity)end end
    else M.EmptyPrimary()end
end
function M.Init(fresh)
    current=nil
    prepareEmpty=fresh==true
    local unfinished=Entities:FindByName(nil,'_arsenal_native_acquisition')
    if valid(unfinished)and unfinished:GetClassname()=='item_hlvr_weapon_generic_pistol'then UTIL_Remove(unfinished)end
    local weapon=Entities:FindByName(nil,'fightbox_katana')
    if not valid(weapon)then return end
    local profile=catalog.weapons[catalog.order[weapon:Attribute_GetIntValue('weapon_index',0)]]
    if not profile or not M.Enabled(profile)then return end
    local grip=weapon:Attribute_GetIntValue('weapon_grip',0)
    M.Register(weapon,profile,profile.gripModels and profile.gripModels[grip+1]or profile.model,grip)
    local native=nativeEntity()
    if valid(native)and weapon:Attribute_GetIntValue('weapon_native_owner',0)>0 then
        current.world=nil;current.native=native;current.visual=weapon;current.configured=false
        weapon:SetParent(nil,'')
        weapon:Attribute_SetIntValue('weapon_native_owner',native:GetEntityIndex())
        weapon:SetOwner(native)
    end
end
local function mount(native)
    local visual=SpawnEntityFromTableSynchronous('prop_dynamic_override',{
        targetname='fightbox_katana',model=current.model,solid=0,vscripts='arsenal_weapon.lua'})
    if not valid(visual)then return nil end
    visual:Attribute_SetIntValue('weapon_index',current.profile.index)
    visual:Attribute_SetIntValue('weapon_grip',current.grip)
    visual:Attribute_SetIntValue('weapon_native_owner',native:GetEntityIndex())
    visual:SetOwner(native)
    native:Attribute_SetIntValue('weapon_index',current.profile.index)
    M.Follow(visual)
    return visual
end
function M.Tick()
    local hand,id,player=primary();if not valid(hand)then return end
    if prepareEmpty and M.EmptyPrimary()then prepareEmpty=false end
    if not current then return end
    local down=grabPressed(player,hand)
    if valid(current.world)then
        local scope=current.world:GetPrivateScriptScope()
        if scope and scope.WeaponGetSnapshot then current.snapshot=scope.WeaponGetSnapshot()end
        local attachment=current.world:ScriptLookupAttachment('hand_attachment')
        local point=attachment and attachment>0 and current.world:GetAttachmentOrigin(attachment)or current.world:GetAbsOrigin()
        if down and(point-hand:GetAbsOrigin()):Length()<9 then
            acquire(current.snapshot)
        end
    end
    local native=valid(current.native)and current.native or nativeEntity()
    if not valid(native)then
        if valid(current.visual)then
            local visual=current.visual;local scope=visual:GetPrivateScriptScope()
            if scope and scope.WeaponCleanup then scope.WeaponCleanup()end
            M.Cleanup();UTIL_Remove(visual);return
        end
        if current.acquiringSince and Time()-current.acquiringSince>1 then
            if valid(current.acquisition)then UTIL_Remove(current.acquisition)end
            current.acquisition=nil;current.acquiringSince=nil
            if valid(current.world)then
                current.world:Attribute_SetIntValue('weapon_native_pending',0)
                showVisual(current.world,true)
            end
            print('[ARSENAL] NATIVE_EQUIP_FAILED',current.profile.id)
        end
        return
    end
    current.native=native;current.acquisition=nil;current.acquiringSince=nil
    if valid(current.world)then
        local world=current.world;local scope=world:GetPrivateScriptScope()
        if scope and scope.WeaponGetSnapshot then current.snapshot=scope.WeaponGetSnapshot()end
        if scope and scope.WeaponCleanup then scope.WeaponCleanup()end
        for _,output in ipairs({{'OnPlayerPickup','WeaponPickedUp'},{'OnAttachedToHand','WeaponPickedUp'},
            {'OnPhysGunDrop','WeaponDropped'},{'OnDetachedFromHand','WeaponDropped'}})do
            world:DisconnectRedirectedOutput(output[1],output[2],world)
        end
        current.world=nil;UTIL_Remove(world)
    end
    local equipped=active(native)
    if not valid(current.visual)then
        if not valid(equipped)then return end
        current.visual=mount(native);current.configured=false
    end
    local visual=current.visual;if not valid(visual)then return end
    M.Follow(visual)
    hideNative(native,visual)
    local scope=visual:GetPrivateScriptScope()
    if not scope or not scope.WeaponConfigure then return end
    if not current.configured then
        scope.WeaponConfigure(current.profile.id,current.snapshot);current.configured=true
    end
    local status=scope.WeaponStatus()
    if valid(equipped)and not status.held then scope.WeaponPickedUp()
    elseif not valid(equipped)and status.held then scope.WeaponFinishDrop()end
    showVisual(visual,valid(equipped))
    if not valid(equipped)and valid(visual)then
        visual:SetParent(nil,'');visual:SetAbsOrigin(Vector(0,0,-4096))
    end
end
return M
