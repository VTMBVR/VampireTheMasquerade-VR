-- Two body slots. Stored weapons have no hidden physics collider on the player;
-- their mechanism snapshot is recreated through the normal arsenal factory.
local M={}
local hands=require('weapon_hands')
local mechanics=require('weapon_mechanics')
local host=nil
local previous={}
local function valid(e)return e and not e:IsNull()end
local function centers()
    local player=Entities:GetLocalPlayer();local avatar=valid(player)and player:GetHMDAvatar()
    if not valid(avatar)then return nil end
    local head=avatar:GetAbsOrigin();local yaw=math.rad(avatar:GetAngles().y)
    local forward=Vector(math.cos(yaw),math.sin(yaw),0);local right=Vector(math.sin(yaw),-math.cos(yaw),0)
    local base=head-forward*6-Vector(0,0,33)
    return {base-right*12,base+right*12}
end
function M.Init(controller)host=controller;previous={}end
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
        if(entity:GetAbsOrigin()-point):Length()<10 and host:Attribute_GetIntValue('holster_'..slot,0)==0 then
            return M.Store(slot,entity,profile,snapshot)
        end
    end
    return false
end
function M.Tick()
    local positions=centers();if not positions or not valid(host)then return end
    local arsenal=require('arsenal')
    for id=0,1 do
        local hand=hands.Hand(id);local down=valid(hand)and hands.GripPressed(hand)
        if down and not previous[id]and not hands.Held(id)and not arsenal.Held()then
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
