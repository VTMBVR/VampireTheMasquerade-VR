local born=0
local playerCollision=nil
local function valid(e)return e and not e:IsNull()end
local function tip(e)
    local i=e:ScriptLookupAttachment('ammo_tip')
    return i and i>0 and e:GetAttachmentOrigin(i)or e:GetAbsOrigin()
end
function AmmoPickedUp()
    thisEntity:Attribute_SetIntValue('weapon_ammo_held',1)
    playerCollision=playerCollision or require('weapon_hands').IgnorePlayerCollision(thisEntity)
end
function AmmoCleanup()
    if playerCollision then playerCollision:Cleanup();playerCollision=nil end
end
function AmmoDropped()thisEntity:Attribute_SetIntValue('weapon_ammo_held',0);AmmoCleanup()end
function Activate()
    born=Time();playerCollision=nil;AmmoDropped()
    thisEntity:RedirectOutput('OnPlayerPickup','AmmoPickedUp',thisEntity)
    thisEntity:RedirectOutput('OnAttachedToHand','AmmoPickedUp',thisEntity)
    thisEntity:RedirectOutput('OnPhysGunDrop','AmmoDropped',thisEntity)
    thisEntity:RedirectOutput('OnDetachedFromHand','AmmoDropped',thisEntity)
    thisEntity:SetContextThink('PhysicalAmmo',function()
        if Time()-born>.35 then thisEntity:Attribute_SetIntValue('weapon_ammo_insert_ready',1)end
        local kind=thisEntity:Attribute_GetIntValue('weapon_ammo_kind',0)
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
