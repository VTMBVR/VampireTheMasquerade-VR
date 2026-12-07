-- Native event/API contract checked against FrostSource/AlyxLib documentation:
-- https://github.com/FrostSource/alyxlib (no framework globals are installed).
local M={}
local held={}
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
                local d=(candidate:GetAbsOrigin()-hand:GetAbsOrigin()):Length()
                if d<distance then distance=d;e=candidate end
            end
        end
        held[id]=e
        for other=0,1 do if other~=id and held[other]==e then held[other]=nil end end
        if valid(e)and(e:Attribute_GetIntValue('weapon_ammo_kind',0)>0 or e:Attribute_GetIntValue('weapon_pin_item',0)==1)then
            e:Attribute_SetIntValue('weapon_ammo_held',1)
        end
    end,nil)
    ListenToGameEvent('item_released',function(d)
        if d.vr_tip_attachment then
            local id=handId(d.vr_tip_attachment);local e=held[id];held[id]=nil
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
function M.Held(id)return valid(held[id])and held[id]or nil end
function M.HandFor(entity)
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
function M.Grab(entity,hand)
    if not valid(entity)or not valid(hand)then return false end
    if M.HandFor(entity)==hand then return true end
    local player=Entities:GetLocalPlayer();if not valid(player)then return false end
    DoEntFireByInstanceHandle(entity,'Use',tostring(hand:GetHandID()),0,player,player)
    return true
end
function M.ConsumeAmmo(entity)
    if not valid(entity)then return end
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
function M.IgnorePlayerCollision(entity)
    local player=Entities:GetLocalPlayer();local avatar=valid(player)and player:GetHMDAvatar()
    if not valid(entity)or not valid(avatar)then return nil end
    -- Native hands/tool attachments can push an imported gun away from its
    -- grip, even while the visible tool is hidden. Exclude only the player's
    -- own hierarchy; world, enemies and loose props still collide normally.
    local pairsByTarget={};local guard={};local dead=false
    local function apply()
        if dead or not valid(entity)then return end
        local queue={player,avatar};local seen={}
        for id=0,1 do local h=M.Hand(id);if valid(h)then queue[#queue+1]=h end end
        local i=1
        while i<=#queue do
            local target=queue[i];i=i+1
            if valid(target)and target~=entity and not seen[target:GetEntityIndex()]then
                local index=target:GetEntityIndex();seen[index]=true
                for _,child in ipairs(target:GetChildren())do queue[#queue+1]=child end
                local pair=pairsByTarget[index]
                if not valid(pair)then
                    local name=entity:GetName()..'_player_collision_'..entity:GetEntityIndex()..'_'..index
                    pair=Entities:FindByName(nil,name)or SpawnEntityFromTableSynchronous('logic_collision_pair',{
                        targetname=name,attach1=entity:GetName(),startdisabled=false})
                    pairsByTarget[index]=pair
                end
                -- !activator binds this exact entity, including unnamed hands
                -- and duplicate native names such as bubble_highlight.
                if valid(pair)then DoEntFireByInstanceHandle(pair,'DisableCollisionsWith','!activator',0,target,target)end
            end
        end
    end
    function guard:Refresh()
        apply()
        -- Pickup changes the active native hand attachments after its output.
        entity:SetContextThink('PlayerCarryCollision',function()apply();return nil end,.08)
    end
    guard:Refresh()
    function guard:Cleanup()
        dead=true
        for _,pair in pairs(pairsByTarget)do
            if valid(pair)then
                DoEntFireByInstanceHandle(pair,'EnableCollisions','',0,nil,nil)
                DoEntFireByInstanceHandle(pair,'Kill','',.1,nil,nil)
            end
        end
        pairsByTarget={}
    end
    return guard
end
return M
