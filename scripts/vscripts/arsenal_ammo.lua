local born=0
local playerCollision=nil
local hands=require('weapon_hands')
local function valid(e)return e and not e:IsNull()end
local function tip(e)
    local i=e:ScriptLookupAttachment('ammo_tip')
    return i and i>0 and e:GetAttachmentOrigin(i)or e:GetAbsOrigin()
end
function AmmoPickedUp()
    thisEntity:Attribute_SetIntValue('weapon_ammo_held',1)
    if playerCollision then playerCollision:HandsOnly(false)
    else playerCollision=hands.IgnorePlayerCollision(thisEntity)end
end
function AmmoCleanup()
    if playerCollision then playerCollision:Cleanup();playerCollision=nil end
end
function AmmoDropped()
    thisEntity:Attribute_SetIntValue('weapon_ammo_held',0)
    -- A bare hand can knock a thin magazine through the work surface just
    -- before the pickup input arrives. Keep world/prop collisions on release.
    if thisEntity:Attribute_GetIntValue('weapon_ammo_kind',0)==1 then
        if playerCollision then playerCollision:HandsOnly(true)
        else playerCollision=hands.IgnorePlayerCollision(thisEntity,true)end
    else AmmoCleanup()end
end
function Activate()
    born=Time();playerCollision=nil;AmmoDropped()
    if thisEntity:Attribute_GetIntValue('arena_pickup_blocked',0)==1 then
        DoEntFireByInstanceHandle(thisEntity,'EnablePickup','',0,nil,nil)
        thisEntity:Attribute_SetIntValue('arena_pickup_blocked',0)
    end
    thisEntity:RedirectOutput('OnPlayerPickup','AmmoPickedUp',thisEntity)
    thisEntity:RedirectOutput('OnAttachedToHand','AmmoPickedUp',thisEntity)
    thisEntity:RedirectOutput('OnPhysGunDrop','AmmoDropped',thisEntity)
    thisEntity:RedirectOutput('OnDetachedFromHand','AmmoDropped',thisEntity)
    thisEntity:SetContextThink('PhysicalAmmo',function()
        if Time()-born>.35 then thisEntity:Attribute_SetIntValue('weapon_ammo_insert_ready',1)end
        local kind=thisEntity:Attribute_GetIntValue('weapon_ammo_kind',0)
        -- The factory assigns the kind after Activate, once the item exists.
        if kind==1 and not playerCollision then
            playerCollision=hands.IgnorePlayerCollision(thisEntity,thisEntity:Attribute_GetIntValue('weapon_ammo_held',0)==0)
        end
        local quantity=thisEntity:Attribute_GetIntValue('weapon_ammo_quantity',0)
        local capacity=thisEntity:Attribute_GetIntValue('weapon_ammo_capacity',0)
        if kind~=1 or quantity>=capacity or thisEntity:Attribute_GetIntValue('weapon_ammo_held',0)==0 then return .08 end
        local port=tip(thisEntity)
        for _,round in ipairs(Entities:FindAllByClassnameWithin('prop_physics',port,5))do
            if round~=thisEntity and valid(round)and round:Attribute_GetIntValue('weapon_ammo_kind',0)==2 and
                round:Attribute_GetIntValue('weapon_ammo_held',0)==1 and round:Attribute_GetIntValue('weapon_ammo_quantity',0)>0 and
                round:Attribute_GetIntValue('weapon_ammo_caliber',0)==thisEntity:Attribute_GetIntValue('weapon_ammo_caliber',-1)and
                (tip(round)-port):Length()<2.5 then
                local left=round:Attribute_GetIntValue('weapon_ammo_quantity',0)-1
                round:Attribute_SetIntValue('weapon_ammo_quantity',left)
                thisEntity:Attribute_SetIntValue('weapon_ammo_quantity',quantity+1)
                if left==0 then require('weapon_hands').ConsumeAmmo(round)end
                EmitSoundOn('Pistol.ClipInsert',thisEntity);break
            end
        end
        return .05
    end,.05)
end
