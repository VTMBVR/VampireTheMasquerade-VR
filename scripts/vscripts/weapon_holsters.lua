-- Two body slots. Stored weapons have no hidden physics collider on the player;
-- their mechanism snapshot is recreated through the normal arsenal factory.
local M={}
local hands=require('weapon_hands')
local mechanics=require('weapon_mechanics')
local host=nil
local previous={}
local wristModels={}
local atHip={}
local function valid(e)return e and not e:IsNull()end
local function centers()
    local player=Entities:GetLocalPlayer();local avatar=valid(player)and player:GetHMDAvatar()
    if not valid(avatar)then return nil end
    local head=avatar:GetAbsOrigin();local yaw=math.rad(avatar:GetAngles().y)
    local forward=Vector(math.cos(yaw),math.sin(yaw),0);local right=Vector(math.sin(yaw),-math.cos(yaw),0)
    local base=head-forward*6-Vector(0,0,33)
    return {base-right*12,base+right*12}
end
local function wrist(id)
    local h=hands.Hand(id);if not valid(h)then return end
    local closest,dist=nil,11
    for _,e in ipairs(Entities:FindAllByClassname('hlvr_hand_item_holder'))do
        local v=(e:GetAbsOrigin()-h:GetAbsOrigin()):Length()
        if v<dist then dist=v;closest=e end
    end
    return closest
end
local function showWrist(id)
    if valid(wristModels[id])then UTIL_Remove(wristModels[id])end
    wristModels[id]=nil
    local index=host:Attribute_GetIntValue('arena_wrist_'..id,0)
    if index==0 then return end
    local data=require('weapon_data')
    local p=data.weapons[data.order[index]]
    local socket=wrist(id)
    if not p or not valid(socket)then return end
    local e=SpawnEntityFromTableSynchronous('prop_dynamic_override',{
        targetname='arena_wrist_preview_'..id,model=p.model,origin=socket:GetAbsOrigin(),solid=0,disableshadows=true})
    if valid(e)then
        e:SetParent(socket,'');e:SetLocalOrigin(Vector(0,0,0));e:SetAbsScale(.45)
        wristModels[id]=e
    end
end
function M.Init(controller)
    host=controller;previous={};atHip={}
    for id=0,1 do
        wristModels[id]=Entities:FindByName(nil,'arena_wrist_preview_'..id)
        showWrist(id)
    end
end
-- Never give a native wrist pocket the live scripted hierarchy with
-- interactable children. Keep the state on the map and show one inert mesh.
function M.StashWrist(e,p,s,id)
    if not valid(host)or not valid(e)or id==nil or p.kind~='grenade'or
        s.pinPresent~=1 or s.spoonReleased~=0 or hands.HandFor(e)then return false end
    local side=1-id
    local slot='arena_wrist_'..side
    if host:Attribute_GetIntValue(slot,0)~=0 then return false end
    local pocket=wrist(side)
    if not valid(pocket)or (pocket:GetAbsOrigin()-e:GetAbsOrigin()):Length()>5.5 then return false end
    for _,v in ipairs(pocket:GetChildren())do
        if v:GetClassname()=='prop_physics'then return false end
    end
    host:Attribute_SetIntValue(slot,p.index)
    for _,k in ipairs(mechanics.fields)do host:Attribute_SetIntValue(slot..'_'..k,math.floor((s[k]or 0)+.5))end
    local scope=e:GetPrivateScriptScope()
    if scope and scope.WeaponCleanup then scope.WeaponCleanup()end
    e:SetEntityName('arena_stored_'..e:GetEntityIndex())
    UTIL_Remove(e);showWrist(side)
    print('[ARENA_WRIST] STORE',side,p.id)
    return true
end
local function drawWrist(id,h)
    local side=1-id
    local slot='arena_wrist_'..side
    local index=host:Attribute_GetIntValue(slot,0)
    if index==0 then return false end
    if not valid(wristModels[side])then showWrist(side)end
    local preview=wristModels[side]
    if not valid(preview)or (hands.GripOrigin(h)-preview:GetAbsOrigin()):Length()>5.5 then return false end
    local snapshot={}
    for _,k in ipairs(mechanics.fields)do snapshot[k]=host:Attribute_GetIntValue(slot..'_'..k,0)end
    local a=require('arsenal');local _,current=a.Selected();a.Step(index-current)
    if not a.Spawn(snapshot,hands.GripOrigin(h),h)then a.Step(current-index);return false end
    host:Attribute_SetIntValue(slot,0);showWrist(side)
    print('[ARENA_WRIST] DRAW',side,index)
    return true
end
function M.Store(slot,entity,profile,snapshot)
    if not valid(host)or(slot~=1 and slot~=2)or not valid(entity)or profile.kind=='grenade'or
        host:Attribute_GetIntValue('holster_'..slot,0)~=0 then return false end
    host:Attribute_SetIntValue('holster_'..slot,profile.index)
    for _,key in ipairs(mechanics.fields)do host:Attribute_SetIntValue('holster_'..slot..'_'..key,math.floor((snapshot[key]or 0)+.5))end
    local scope=entity:GetPrivateScriptScope();if scope and scope.WeaponCleanup then scope.WeaponCleanup()end
    if entity:Attribute_GetIntValue('weapon_native_owner',0)>0 then require('arsenal_native').Cleanup()end
    EmitSoundOn('Pistol.ClipInsert',host);UTIL_Remove(entity)
    print('[ARSENAL] HOLSTER_STORE',slot,profile.id);return true
end
function M.Draw(slot,position,hand)
    if not valid(host)or(slot~=1 and slot~=2)then return false end
    local index=host:Attribute_GetIntValue('holster_'..slot,0);if index==0 then return false end
    local saved={};for _,key in ipairs(mechanics.fields)do saved[key]=host:Attribute_GetIntValue('holster_'..slot..'_'..key,0)end
    local arsenal=require('arsenal');local _,current=arsenal.Selected();arsenal.Step(index-current)
    local ok=arsenal.Spawn(saved,position,hand)
    if ok then host:Attribute_SetIntValue('holster_'..slot,0);print('[ARSENAL] HOLSTER_DRAW',slot,index)end
    return ok
end
function M.TryStore(entity,profile,snapshot)
    if not valid(host)or profile.kind=='grenade'or hands.HandFor(entity)then return false end
    local positions=centers();if not positions then return false end
    for slot,point in ipairs(positions)do
        local deliberate=profile.kind~='melee'or(atHip[entity]and Time()-atHip[entity]>.32)
        if deliberate and(entity:GetAbsOrigin()-point):Length()<10 and host:Attribute_GetIntValue('holster_'..slot,0)==0 then
            return M.Store(slot,entity,profile,snapshot)
        end
    end
    return false
end
function M.Tick()
    local positions=centers();if not positions or not valid(host)then return end
    local arsenal=require('arsenal')
    local e=arsenal.Weapon()
    local near=valid(e)and hands.HandFor(e)and ((e:GetAbsOrigin()-positions[1]):Length()<10 or (e:GetAbsOrigin()-positions[2]):Length()<10)
    if near then atHip[e]=atHip[e]or Time()elseif next(atHip)then atHip={}end
    for id=0,1 do
        local hand=hands.Hand(id);local down=valid(hand)and hands.GripPressed(hand)
        if down and not previous[id]and not hands.Held(id)and not arsenal.Held()and not drawWrist(id,hand)then
            for slot,point in ipairs(positions)do
                local index=host:Attribute_GetIntValue('holster_'..slot,0)
                if index>0 and(hand:GetAbsOrigin()-point):Length()<11 then
                    M.Draw(slot,hand:GetAbsOrigin(),hand)
                    break
                end
            end
        end
        previous[id]=down
    end
end
return M
