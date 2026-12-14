-- Native Alyx inventory/hand attachment with the arsenal's physical mechanisms.
local M={}
local catalog=require('weapon_data')
local current=nil
local prepareEmpty=false
local wheel=require('arsenal_wheel')
local NODRAW=32
local function valid(e)return e and not e:IsNull()end
local function primary()
    local player=Entities:GetLocalPlayer()
    local avatar=valid(player)and player:GetHMDAvatar()
    local id=Convars:GetBool('hlvr_left_hand_primary')and 0 or 1
    return valid(avatar)and avatar:GetVRHand(id)or nil,id,player
end
local function nativeEntity()
    if not current or not current.acquiringSince then return nil end
    local e=Entities:FindByName(nil,wheel.Name(current.profile))
    if wheel.Owns(e)then return e end
end
local function grabPressed(player,hand)
    local literal=hand:GetLiteralHandType()
    return player:IsDigitalActionOnForHand(literal,3)or player:IsDigitalActionOnForHand(literal,4)
end
local function active(native)
    if valid(native)and native==wheel.Active()then return primary()end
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
            local kind=child:GetClassname()
            if kind=='item_hlvr_clip_generic_pistol'then
                -- The spectator HUD reads this child separately from the
                -- carrier. Keep it networked, with no visible duplicate mesh.
                if child:GetRenderAlpha()~=0 then
                    child:SetRenderMode(1);child:SetRenderAlpha(0)
                end
                show(child,true)
            else show(child,false)end
            -- NODRAW alone leaves the stock pistol slide interactive. Its
            -- invisible grab volume can pull the off hand away from a revolver.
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
function M.EmptyPrimary()return wheel.Empty()end
function M.Enabled(profile)return profile.kind=='gun'and profile.nativeModel~=nil end
function M.Precache(context)
    for _,name in ipairs({'vr_alyxgun','vr_alyxgun_lhand','vr_alyxgun_slide_anim_interact',
        'vr_alyxgun_slide_anim_interact_lhand','vr_alyxgun_clip','vr_alyxgun_clip_lhand','vr_alyxgun_bullet'})do
        PrecacheModel('models/weapons/vr_alyxgun/'..name..'.vmdl',context)
    end
    PrecacheModel('models/interface/inventory/pistol_interface_ui.vmdl',context)
    for _,id in ipairs(catalog.order)do
        local p=catalog.weapons[id]
        if M.Enabled(p)then PrecacheModel(wheel.Icon(p),context)end
    end
end
function M.Register(world,profile,model,grip,snapshot)
    current={world=world,profile=profile,model=profile.nativeModel or model,grip=grip or 0,snapshot=snapshot}
end
local function acquisitionItem(profile,slot,snapshot)
    local prefix='models/weapons/vr_alyxgun/'
    local entity=SpawnEntityFromTableSynchronous('item_hlvr_weapon_generic_pistol',{
        targetname='_arsenal_native_acquisition',model=prefix..'vr_alyxgun.vmdl',
        origin=Vector(0,0,-4096),angles=QAngle(0,0,0),physdamagescale=0,
        inventory_name=wheel.Name(profile),inventory_position=wheel.Direction(slot),
        inventory_model=wheel.Icon(profile),
        set_spawn_ammo=snapshot and ((snapshot.rounds or 0)+(snapshot.chamber or 0))or profile.capacity,ammo_per_clip=profile.capacity,damage=0,attack_interval=profile.interval,
        clip_grab_dist=.01,bullet_count_anim_rate=1,slide_interact_min_dist=.01,slide_interact_max_dist=.02,
        bottom_grip_min_dist=.01,bottom_grip_max_dist=.02,bottom_grip_disengage_dist=.03,
        model_right_handed=prefix..'vr_alyxgun.vmdl',model_left_handed=prefix..'vr_alyxgun_lhand.vmdl',
        slide_model_right_handed=prefix..'vr_alyxgun_slide_anim_interact.vmdl',
        slide_model_left_handed=prefix..'vr_alyxgun_slide_anim_interact_lhand.vmdl',
        clip_model_right_handed=profile.ammoModel or prefix..'vr_alyxgun_clip.vmdl',
        clip_model_left_handed=profile.ammoModel or prefix..'vr_alyxgun_clip_lhand.vmdl',
        single_bullet_model=prefix..'vr_alyxgun_bullet.vmdl',
        eject_shell_model='models/weapons/vr_shellcases/pistol_shellcase01.vmdl',
        shoot_sound='',no_ammo_sound='',last_shot_chambered='Pistol.LastShotChambered',
        slide_lock_sound='Pistol.SlideLock',slide_back_sound='AlyxPistol.Slideback',
        slide_close_sound='Pistol.CloseSlide',clip_insert_sound='Pistol.ClipInsert',clip_release_sound='Pistol.ClipRelease',
        muzzle_flash_effect='',
        tracer_effect='',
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
    local hand,id,player=primary();if not valid(hand)then return false end
    local slot,existing=wheel.Prepare(current.profile)
    if not slot then return false end
    if valid(existing)then
        snapshot=wheel.Snapshot(wheel.Entry(current.profile.index))or snapshot
    end
    local item=acquisitionItem(current.profile,slot,snapshot)
    if not valid(item)then
        if valid(existing)then hand:RemoveHandAttachmentByHandle(existing);hand:AddHandAttachment(existing)end
        return false
    end
    current.snapshot=snapshot or current.snapshot
    if valid(existing)then
        hand:RemoveHandAttachmentByHandle(existing)
        existing:SetEntityName('retired_carrier_'..existing:GetEntityIndex())
        current.refreshing=existing;current.reused=true
    end
    current.slot=slot;current.acquisition=item;current.acquiringSince=Time()
    if valid(current.world)then
        current.world:Attribute_SetIntValue('weapon_native_pending',1)
        showVisual(current.world,false)
    end
    if valid(item)then DoEntFireByInstanceHandle(item,'Use',tostring(id),0,player,player)end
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
local function remember()
    if not current or not valid(current.native)or not valid(current.visual)then return end
    local s=current.visual:GetPrivateScriptScope()
    if s and s.WeaponGetSnapshot then
        current.snapshot=s.WeaponGetSnapshot()
        wheel.Save(current.native,current.snapshot)
    end
end
function M.ReleaseDisplay()
    if not current then return end
    remember()
    if valid(current.visual)then current.visual:SetParent(nil,'')end
    if valid(current.acquisition)and current.acquisition:GetClassname()=='item_hlvr_weapon_generic_pistol'then UTIL_Remove(current.acquisition)end
    current=nil
end
function M.Cleanup()
    local carrier=current and current.native
    M.ReleaseDisplay()
    if valid(carrier)then wheel.Forget(carrier)end
end
function M.Init(fresh,controller)
    current=nil
    wheel.Init(controller)
    -- Wait for the map's equip_player to finish before clearing the initial
    -- stock selection. A real pickup or menu action cancels this one-shot.
    prepareEmpty=fresh and Time()+.6 or nil
    local unfinished=Entities:FindByName(nil,'_arsenal_native_acquisition')
    if valid(unfinished)and unfinished:GetClassname()=='item_hlvr_weapon_generic_pistol'then UTIL_Remove(unfinished)end
    local weapon=Entities:FindByName(nil,'fightbox_katana')
    if not valid(weapon)then return end
    local profile=catalog.weapons[catalog.order[weapon:Attribute_GetIntValue('weapon_index',0)]]
    if not profile or not M.Enabled(profile)then return end
    local grip=weapon:Attribute_GetIntValue('weapon_grip',0)
    M.Register(weapon,profile,profile.gripModels and profile.gripModels[grip+1]or profile.model,grip)
    local row=wheel.Entry(profile.index);local native=row and row.entity
    if valid(native)and weapon:Attribute_GetIntValue('weapon_native_owner',0)>0 then
        current.world=nil;current.native=native;current.visual=weapon;current.configured=false;current.snapshot=wheel.Snapshot(row)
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
-- The public generic item takes a clip count only at acquisition. Rebind
-- that slot after a scripted transfer or an automatic burst has settled.
-- Never grant a reserve, touch the backpack, or replay the gameplay action.
local function rebind(hand,id,player,native,visual,status)
    if status.ammo==native:Attribute_GetIntValue('armory_display',0)then current.changed=nil;return end
    if grabPressed(player,hand)or require('weapon_hands').Button(hand,5)or
        visual:Attribute_GetIntValue('weapon_part_busy',0)~=0 then current.changed=nil;return end
    if not current.changed then current.changed=Time();return end
    if Time()-current.changed<.3 then return end
    local row=wheel.Entry(current.profile.index)
    if not row then return end
    remember()
    local item=acquisitionItem(current.profile,row.slot,current.snapshot)
    if not valid(item)then current.changed=nil;return end
    current.slot=row.slot;current.changed=nil;current.refreshing=native
    current.acquisition=item;current.acquiringSince=Time()
    hand:RemoveHandAttachmentByHandle(native)
    native:SetEntityName('retired_carrier_'..native:GetEntityIndex())
    current.native=nil
    DoEntFireByInstanceHandle(item,'Use',tostring(id),0,player,player)
end
local function switchTo(row)
    local old=Entities:FindByName(nil,'fightbox_katana')
    remember()
    if valid(old)then
        local s=old:GetPrivateScriptScope()
        if s and s.WeaponCleanup then s.WeaponCleanup()end
        old:SetEntityName('retired_visual_'..old:GetEntityIndex())
        UTIL_Remove(old)
    end
    M.ReleaseDisplay()
    local p=row.profile
    current={profile=p,model=p.nativeModel,grip=row.grip,native=row.entity,
        snapshot=wheel.Snapshot(row),slot=row.slot,configured=false}
    local arsenal=require('arsenal')
    local _,previous=arsenal.Selected()
    arsenal.Step(p.index-previous)
    print('[WHEEL] SELECT',row.slot,p.id)
end
function M.Tick()
    local hand,id,player=primary();if not valid(hand)then return end
    if prepareEmpty then
        if current or grabPressed(player,hand)or require('weapon_hands').Button(hand,5)then prepareEmpty=nil
        elseif Time()>=prepareEmpty and M.EmptyPrimary()then prepareEmpty=nil end
    end
    local row=wheel.Tick(hand,id,player)
    if row and (not current or current.native~=row.entity)and not(current and current.acquiringSince)then
        switchTo(row)
    end
    if not current then return end
    local down=grabPressed(player,hand)
    if valid(current.world)then
        local scope=current.world:GetPrivateScriptScope()
        if not current.reused and scope and scope.WeaponGetSnapshot then current.snapshot=scope.WeaponGetSnapshot()end
        local attachment=current.world:ScriptLookupAttachment('hand_attachment')
        local point=attachment and attachment>0 and current.world:GetAttachmentOrigin(attachment)or current.world:GetAbsOrigin()
        if down and(point-hand:GetAbsOrigin()):Length()<9 then
            acquire(current.snapshot)
        end
    end
    local native=valid(current.native)and current.native or nativeEntity()
    if not valid(native)then
        if valid(current.refreshing)then
            if Time()-current.acquiringSince<1 then return end
            native=current.refreshing;native:SetEntityName(wheel.Name(current.profile))
            hand:AddHandAttachment(native)
            if valid(current.acquisition)then UTIL_Remove(current.acquisition)end
            current.native=native;current.acquisition=nil;current.refreshing=nil
            if not valid(current.world)then current.acquiringSince=nil end
            print('[WHEEL] RESTORED',current.profile.id)
            return
        end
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
    if current.acquiringSince then
        if valid(current.refreshing)then
            if valid(current.visual)then
                current.visual:Attribute_SetIntValue('weapon_native_owner',native:GetEntityIndex())
                current.visual:SetOwner(native)
            end
            -- The client can still be interpolating the previous selection
            -- when the replacement arrives. Retire it through queued I/O
            -- after the new owner and its children have replicated.
            DoEntFireByInstanceHandle(current.refreshing,'Kill','',.75,nil,nil)
            current.refreshing=nil
        end
        local s=current.snapshot
        native:Attribute_SetIntValue('armory_display',s and ((s.rounds or 0)+(s.chamber or 0))or current.profile.capacity)
        wheel.Add(native,current.profile,current.slot,current.grip)
        wheel.Save(native,current.snapshot)
        print('[WHEEL] ACQUIRED',current.slot,current.profile.id,native:GetEntityIndex())
    end
    current.native=native;current.acquisition=nil;current.acquiringSince=nil
    if valid(current.world)then
        local world=current.world;local scope=world:GetPrivateScriptScope()
        if not current.reused and scope and scope.WeaponGetSnapshot then current.snapshot=scope.WeaponGetSnapshot()end
        if scope and scope.WeaponCleanup then scope.WeaponCleanup()end
        for _,output in ipairs({{'OnPlayerPickup','WeaponPickedUp'},{'OnAttachedToHand','WeaponPickedUp'},
            {'OnPhysGunDrop','WeaponDropped'},{'OnDetachedFromHand','WeaponDropped'}})do
            world:DisconnectRedirectedOutput(output[1],output[2],world)
        end
        current.world=nil;world:SetEntityName('retired_visual_'..world:GetEntityIndex());UTIL_Remove(world)
        current.reused=nil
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
    if status.held then wheel.Save(native,status.mechanics)end
    if valid(equipped)and not status.held then scope.WeaponPickedUp()
    elseif not valid(equipped)and status.held then remember();scope.WeaponFinishDrop()end
    if not current or current.visual~=visual then return end
    showVisual(visual,valid(equipped))
    if valid(equipped)and status.held then rebind(hand,id,player,native,visual,status)end
    if not valid(equipped)and valid(visual)then
        visual:SetParent(nil,'');visual:SetAbsOrigin(Vector(0,0,-4096))
    end
end
return M
