local born=0
function DebrisPicked()thisEntity:Attribute_SetIntValue('debris_held',1)end
function DebrisDropped()thisEntity:Attribute_SetIntValue('debris_held',0)end
function Activate()
    born=Time();DebrisDropped()
    thisEntity:RedirectOutput('OnPlayerPickup','DebrisPicked',thisEntity)
    thisEntity:RedirectOutput('OnPhysGunDrop','DebrisDropped',thisEntity)
    thisEntity:SetContextThink('CaseLifetime',function()
        if Time()-born>12 and thisEntity:Attribute_GetIntValue('debris_held',0)==0 then UTIL_Remove(thisEntity);return nil end
        return 1
    end,1)
end
