-- Native event/API contract checked against FrostSource/AlyxLib documentation:
-- https://github.com/FrostSource/alyxlib (no framework globals are installed).
local M={}
local held={}
local pickupUsed={}
local pickupPending={}
local blocked={}
local started=false
local lastEntity,lastTime=nil,-1
local function valid(e)return e and not e:IsNull()end
local function handId(tip)
    local id=tip-1
    if not Convars:GetBool('hlvr_left_hand_primary')then id=1-id end
    return id
end
function M.Hand(id)
    local p=Entities:GetLocalPlayer();local h=valid(p)and p:GetHMDAvatar()
    return valid(h)and h:GetVRHand(id)or nil
end
function M.GripOrigin(hand)
    -- The physics entity origin is not the controller attachment in every
    -- physical controller pose. Use the authored grip frame when available.
    local i=hand.ScriptLookupAttachment and hand:ScriptLookupAttachment('vr_controller_hold')
    return i and i>0 and hand:GetAttachmentOrigin(i)or hand:GetAbsOrigin()
end
function M.SetPhysicsMass(entity,mass)
    if not valid(entity)then return end
    if entity.SetMass then entity:SetMass(mass)
    else DoEntFireByInstanceHandle(entity,'SetMass',tostring(mass),0,nil,nil)end
end
function M.Start()
    if started or not ListenToGameEvent then return end;started=true
    ListenToGameEvent('physgun_pickup',function(d)
        if d.entindex then lastEntity=EntIndexToHScript(d.entindex);lastTime=Time()end
    end,nil)
    ListenToGameEvent('item_pickup',function(d)
        if not d.vr_tip_attachment then return end
        local id=handId(d.vr_tip_attachment);local hand=M.Hand(id);if not valid(hand)then return end
        local e=d.item_name and d.item_name~=''and Entities:FindByName(nil,d.item_name)or nil
        if not valid(e)and valid(lastEntity)and Time()-lastTime<.05 and lastEntity:GetClassname()==d.item then e=lastEntity end
        if not valid(e)then
            local distance=24
            for _,candidate in ipairs(Entities:FindAllByClassname(d.item))do
                local parent=candidate:GetMoveParent()
                local hidden=valid(parent)and parent:GetClassname()=='hlvr_weapon_generic_pistol'
                local d=(candidate:GetAbsOrigin()-hand:GetAbsOrigin()):Length()
                if not hidden and d<distance then distance=d;e=candidate end
            end
        end
        if valid(e)and d.item=='item_hlvr_clip_generic_pistol'then
            local carrier=e:GetMoveParent()
            if valid(carrier)and carrier:GetClassname()=='hlvr_weapon_generic_pistol'then return end
            require('arsenal_backpack').Picked(e)
        end
        held[id]=e
        if valid(e)then pickupUsed[id]=true;pickupPending[id]=nil end
        for other=0,1 do if other~=id and held[other]==e then held[other]=nil end end
        if valid(e)and(e:Attribute_GetIntValue('weapon_ammo_kind',0)>0 or e:Attribute_GetIntValue('weapon_pin_item',0)==1)then
            e:Attribute_SetIntValue('weapon_ammo_held',1)
        end
    end,nil)
    ListenToGameEvent('item_released',function(d)
        if d.vr_tip_attachment then
            local id=handId(d.vr_tip_attachment);local e=held[id]
            if valid(e)and d.item=='item_hlvr_clip_generic_pistol'and e:GetName():find('^arsenal_transfer_')then return end
            held[id]=nil
            if valid(e)and e:GetClassname()=='item_hlvr_clip_generic_pistol'then require('arsenal_backpack').Released(e)end
            if valid(e)then e:Attribute_SetIntValue('weapon_ammo_held',0)end
            if valid(e)and not M.HandFor(e)then
                -- Physics props do not emit every item/hand output on every
                -- controller type. The native release event is authoritative.
                local scope=e:GetPrivateScriptScope()
                local drop=scope and(scope.WeaponDropped or scope.AmmoDropped or scope.MeleeDropped)
                if drop then drop()end
            end
        end
    end,nil)
end
function M.Held(id)
    local native=require('arena_carry').Held(id)or require('arsenal_native').Held(id)
    if native then return native end
    local e=held[id]
    if valid(e)then
        local p=e:GetMoveParent()
        if not valid(p)or p:GetClassname()~='hlvr_weapon_generic_pistol'then return e end
    end
    held[id]=nil
end
function M.HandFor(entity)
    local carry,side=require('arena_carry').HandFor(entity)
    if carry then return carry,side end
    local hand,id=require('arsenal_native').HandFor(entity)
    if valid(hand)then return hand,id end
    for id=0,1 do if held[id]==entity then return M.Hand(id),id end end
    return nil
end
function M.Nearest(position,range,exclude)
    local best=nil;local distance=range or 12
    local primary=nil
    if valid(exclude)then
        local scope=exclude:GetPrivateScriptScope();local state=scope and scope.WeaponStatus and scope.WeaponStatus()
        if state and state.held then primary=state.hand end
    end
    for id=0,1 do
        local hand=M.Hand(id)
        if valid(hand)and not M.Held(id)and id~=primary then
            local d=(hand:GetAbsOrigin()-position):Length()
            if d<distance then distance=d;best=hand end
        end
    end
    return best
end
function M.Button(hand,action)
    local p=Entities:GetLocalPlayer();if not valid(p)or not valid(hand)then return false end
    local literal=hand:GetLiteralHandType()
    local ok,value=pcall(p.IsDigitalActionOnForHand,p,literal,action)
    return ok and value==true
end
function M.GripPressed(hand)
    if M.Button(hand,4)then return true end
    local player=Entities:GetLocalPlayer();if not valid(player)or not valid(hand)then return false end
    local ok,trigger=pcall(player.GetAnalogActionPositionForHand,player,hand:GetLiteralHandType(),1)
    return M.Button(hand,3)and ok and trigger.x<.2
end
function M.Grab(entity,hand)
    if not valid(entity)or not valid(hand)then return false end
    if require('arena_carry').Take(entity,hand)or require('arsenal_native').Grab(entity,hand)then return true end
    if M.HandFor(entity)==hand then return true end
    local player=Entities:GetLocalPlayer();if not valid(player)then return false end
    DoEntFireByInstanceHandle(entity,'Use',tostring(hand:GetHandID()),0,player,player)
    return true
end
-- Prevent a farther loose round taking a press intended for a magazine.
-- Native pickup is restored as soon as the palm moves away or is occupied.
local function setBlocked(nextBlocked)
    for e in pairs(blocked)do
        if valid(e)and not nextBlocked[e]then
            DoEntFireByInstanceHandle(e,'EnablePickup','',0,nil,nil)
            e:Attribute_SetIntValue('arena_pickup_blocked',0)
        end
    end
    for e in pairs(nextBlocked)do
        if not blocked[e]then
            DoEntFireByInstanceHandle(e,'DisablePickup','',0,nil,nil)
            e:Attribute_SetIntValue('arena_pickup_blocked',1)
        end
    end
    blocked=nextBlocked
end
-- Resolve intent while the hand is still empty. Once Alyx attaches a
-- different prop the local fallback must not steal the occupied hand.
function M.BenchTarget(hand,weapon)
    if not valid(hand)or not valid(weapon)or weapon:GetClassname()~='prop_physics'or
        weapon:Attribute_GetIntValue('weapon_held',0)~=0 or M.HandFor(weapon)then return false end
    local i=weapon:ScriptLookupAttachment('hand_attachment')
    local grip=i and i>0 and weapon:GetAttachmentOrigin(i)or weapon:GetAbsOrigin()
    if (grip-M.GripOrigin(hand)):Length()<6.5 then return true end
    local k=hand:ScriptLookupAttachment('vr_hand_origin')
    if not k or k<=0 then return false end
    local o=hand:GetAttachmentOrigin(k)
    local f=hand:GetAttachmentForward(k)
    -- On a long prop the model origin is nowhere near its visual
    -- centre. Test the visible object as well as its handle.
    local cast={startpos=o+f*2,endpos=o+f*100,mask=33636363,ignore=hand}
    TraceLine(cast)
    if not cast.startsolid and cast.hit and cast.enthit==weapon then return true end
    local d=grip-o;local along=d:Dot(f)
    if along<4 or along>86 or (d-f*along):Length()>4 then return false end
    local t={startpos=o+f*2,endpos=grip,mask=33636363,ignore=hand}
    TraceLine(t)
    return not t.startsolid and (not t.hit or t.enthit==weapon or
        (t.enthit and t.enthit:GetOwner()==weapon)or (t.pos-grip):Length()<1)
end
local function nearestItem(palm,claimed,skip,weapon,focused)
    local nearest,reach=nil,2.65
    local rounds={}
    local items=Entities:FindAllByClassnameWithin('prop_physics',palm,10)
    for _,e in ipairs(Entities:FindAllByClassnameWithin('item_hlvr_clip_generic_pistol',palm,10))do items[#items+1]=e end
    local taking=focused==true
    for _,item in ipairs(items)do
        local kind=item:Attribute_GetIntValue('weapon_ammo_kind',0)
        if item~=claimed and kind>0 and item:Attribute_GetIntValue('weapon_ammo_held',0)==0 and
            item:Attribute_GetIntValue('weapon_ammo_insert_ready',0)==1 and
            not valid(item:GetMoveParent())and not M.HandFor(item)then
            local a=item:ScriptLookupAttachment('ammo_base')
            local b=item:ScriptLookupAttachment('ammo_tip')
            local point=item:GetAbsOrigin()
            if a and a>0 and b and b>0 then
                local base=item:GetAttachmentOrigin(a)
                local axis=item:GetAttachmentOrigin(b)-base
                local along=(palm-base):Dot(axis)/math.max(.0001,axis:Dot(axis))
                point=base+axis*math.max(0,math.min(1,along))
            end
            local d=(point-palm):Length()
            if taking then skip[item]=true
            elseif kind==2 then rounds[item]=d
            elseif d<reach then nearest=item;reach=d end
        end
    end
    -- Tiny loose items are below the palm when resting on the table. Use
    -- the same tracked pickup as a magazine, with a shorter contact radius.
    for e,d in pairs(rounds)do
        if d<2.3 and d+.08<reach then nearest=e;reach=d end
    end
    if nearest then
        for _,d in pairs(rounds)do if d+.08<reach then return nil end end
        for e,d in pairs(rounds)do if reach+.08<d and d<5 then skip[e]=true end end
    end
    return nearest
end
-- Resting thin props can be below the physics hand's contact point on a table.
-- Let the engine do the actual pickup, using a short reach from the palm.
-- A single squeeze must not collect the next magazine after loading the first.
function M.PickupMagazines(weapon)
    local busy=valid(weapon)and(weapon:Attribute_GetIntValue('weapon_part_busy',0)~=0 or
        weapon:Attribute_GetIntValue('weapon_part_hover',0)~=0)
    local claimed=nil
    local skip={}
    for id=0,1 do
        local hand=M.Hand(id)
        local available=not busy and valid(hand)and not M.Held(id)
        local focus=available and M.BenchTarget(hand,weapon)
        if focus then
            local base=weapon:GetAbsOrigin()
            for _,e in ipairs(Entities:FindAllByClassnameWithin('item_hlvr_clip_generic_pistol',base,32))do
                if e:Attribute_GetIntValue('weapon_ammo_type',0)>0 and e:Attribute_GetIntValue('weapon_ammo_held',0)==0
                    and not valid(e:GetMoveParent())then skip[e]=true end
            end
            for _,e in ipairs(Entities:FindAllByClassnameWithin('prop_physics',base,40))do
                if e~=weapon and not M.HandFor(e)and not valid(e:GetMoveParent())and
                   (e:GetModelName():find('bottle',1,true)or e:Attribute_GetIntValue('weapon_ammo_kind',0)>0)then
                    skip[e]=true
                end
            end
        end
        local nearest=available and nearestItem(M.GripOrigin(hand),claimed,skip,weapon,focus)
        if not valid(hand)or not(M.Button(hand,3)or M.Button(hand,4))then
            pickupUsed[id]=nil;pickupPending[id]=nil
        elseif not available then pickupUsed[id]=true;pickupPending[id]=nil
        elseif not pickupUsed[id]then
            -- A Use request isn't a confirmed pickup. Only retry the same
            -- contact while still in reach, and stop on the native event.
            local pending=pickupPending[id]
            if pending and (not valid(pending.item)or pending.item~=nearest or Time()>pending.deadline)then
                pickupPending[id]=nil;pickupUsed[id]=true
            elseif nearest and (not pending or Time()>=pending.nextTry)then
                if M.Grab(nearest,hand)then
                    pickupPending[id]={item=nearest,nextTry=Time()+.12,deadline=pending and pending.deadline or Time()+.27}
                    claimed=nearest
                end
            end
        end
    end
    if claimed then skip[claimed]=nil end
    setBlocked(skip)
end
function M.ConsumeAmmo(entity)
    if not valid(entity)then return end
    for id=0,1 do
        if held[id]==entity then held[id]=nil;pickupUsed[id]=true end
        if pickupPending[id]and pickupPending[id].item==entity then pickupPending[id]=nil;pickupUsed[id]=true end
    end
    entity:Attribute_SetIntValue('weapon_ammo_held',0)
    if entity:GetClassname()=='item_hlvr_clip_generic_pistol'then
        UTIL_Remove(entity);return
    end
    local scope=entity:GetPrivateScriptScope()
    if scope and scope.AmmoCleanup then scope.AmmoCleanup()end
    -- Removing a held magazine also releases it. Disconnect self-directed
    -- outputs before removal, while its script scope is still alive.
    for _,row in ipairs({{'OnPlayerPickup','AmmoPickedUp'},{'OnAttachedToHand','AmmoPickedUp'},
        {'OnPhysGunDrop','AmmoDropped'},{'OnDetachedFromHand','AmmoDropped'}})do
        entity:DisconnectRedirectedOutput(row[1],row[2],entity)
    end
    UTIL_Remove(entity)
end
function M.IgnorePlayerCollision(entity,handsOnly)
    local player=Entities:GetLocalPlayer();local avatar=valid(player)and player:GetHMDAvatar()
    if not valid(entity)or not valid(avatar)then return nil end
    -- Exclude the player's own hierarchy during a grab. For loose magazines,
    -- exclude just the two physics hands and keep other collisions intact.
    local pairsByTarget={};local guard={};local dead=false
    local function release(pair)
        if valid(pair)then
            DoEntFireByInstanceHandle(pair,'EnableCollisions','',0,nil,nil)
            DoEntFireByInstanceHandle(pair,'Kill','',0,nil,nil)
        end
    end
    local function apply()
        if dead or not valid(entity)then return end
        local queue=handsOnly and{}or{player,avatar};local seen={}
        local nativeIndex=entity:Attribute_GetIntValue('weapon_native_owner',0)
        local owner=entity:GetOwner()
        if nativeIndex==0 and valid(owner)then nativeIndex=owner:Attribute_GetIntValue('weapon_native_owner',0)end
        if not handsOnly and nativeIndex>0 then
            local native=EntIndexToHScript(nativeIndex)
            if valid(native)then queue[#queue+1]=native end
        end
        for id=0,1 do local h=M.Hand(id);if valid(h)then queue[#queue+1]=h end end
        local i=1
        while i<=#queue do
            local target=queue[i];i=i+1
            if valid(target)and target~=entity and not seen[target:GetEntityIndex()]then
                local index=target:GetEntityIndex();seen[index]=true
                if not handsOnly then
                    for _,child in ipairs(target:GetChildren())do queue[#queue+1]=child end
                end
                local pair=pairsByTarget[index]
                if not valid(pair)then
                    local name=entity:GetName()..'_player_collision_'..entity:GetEntityIndex()..'_'..index
                    pair=Entities:FindByName(nil,name)or SpawnEntityFromTableSynchronous('logic_collision_pair',{
                        targetname=name,attach1=entity:GetName(),startdisabled=false,include_hierarchy=false})
                    pairsByTarget[index]=pair
                    -- One binding per target. Replaying an input against
                    -- every child on every refresh can flood the I/O queue.
                    if valid(pair)then DoEntFireByInstanceHandle(pair,'DisableCollisionsWith','!activator',0,target,target)end
                end
            end
        end
        if handsOnly then
            for index,pair in pairs(pairsByTarget)do
                if not seen[index]then release(pair);pairsByTarget[index]=nil end
            end
        end
    end
    function guard:Refresh()
        apply()
        -- Pickup changes the active native hand attachments after its output.
        entity:SetContextThink('PlayerCarryCollision',function()
            if dead or not valid(entity)then return nil end
            if handsOnly then return nil end
            apply();return .25
        end,.08)
    end
    function guard:HandsOnly(value)
        if handsOnly==value then return end
        handsOnly=value;self:Refresh()
    end
    guard:Refresh()
    function guard:Cleanup()
        dead=true
        for _,pair in pairs(pairsByTarget)do release(pair)end
        pairsByTarget={}
    end
    return guard
end
return M
