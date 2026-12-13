local sweep=require('melee_sweep')
local boxes=require('enemy_data').regions
local detector=sweep.New()
local held=false
local owner=nil
local ownerOrigin=nil
local function valid(e) return e and not e:IsNull() end
local function targets()
    local result={}
    for _,actor in ipairs(Entities:FindAllByClassname('prop_dynamic')) do
        if actor:Attribute_GetIntValue('enemy_ready',0)==1 and actor:Attribute_GetIntValue('enemy_dead',0)==0 then
            local row={entity=actor,id=actor,boxes={}}
            for _,box in ipairs(boxes) do
                local index=actor:ScriptLookupAttachment(box.attachment)
                if index and index>0 then
                    local a=actor:GetAttachmentAngles(index);local angle=QAngle(a.x,a.y,a.z)
                    row.boxes[#row.boxes+1]={center=actor:GetAttachmentOrigin(index),half=box.half,name=box.name,
                        axes={RotatePosition(Vector(0,0,0),angle,Vector(1,0,0)),
                              RotatePosition(Vector(0,0,0),angle,Vector(0,1,0)),
                              RotatePosition(Vector(0,0,0),angle,Vector(0,0,1))}}
                end
            end
            result[#result+1]=row
        end
    end
    return result
end
function MeleePickedUp()
    held=true;owner=Entities:GetLocalPlayer();ownerOrigin=nil;detector:Reset()
    thisEntity:Attribute_SetIntValue('melee_held',1)
end
function MeleeDropped()
    held=false;ownerOrigin=nil;detector:Reset();thisEntity:Attribute_SetIntValue('melee_held',0)
end
function MeleeResetTracking() detector:Reset() end
function MeleeStatus()
    return {held=held,threshold=sweep.minSpeed,hits=thisEntity:Attribute_GetIntValue('melee_hits',0)}
end
local function think()
    if held and not valid(owner) then MeleeDropped() end
    if held then
        local anchor=owner.GetHMDAnchor and owner:GetHMDAnchor()
        local p=valid(anchor) and anchor:GetAbsOrigin() or owner:GetAbsOrigin()
        if ownerOrigin and (p-ownerOrigin):Length()>16 then detector:Reset() end
        ownerOrigin=p
    end
    local base=thisEntity:ScriptLookupAttachment('blade_base')
    local tip=thisEntity:ScriptLookupAttachment('blade_tip')
    if not base or base<=0 or not tip or tip<=0 then return .1 end
    local points=sweep.Points(thisEntity:GetAttachmentOrigin(base),thisEntity:GetAttachmentOrigin(tip))
    local hits=detector:Step(points,Time(),held,held and targets() or {})
    for _,hit in ipairs(hits) do
        if valid(hit.target) and hit.target~=owner then
            local info=CreateDamageInfo(thisEntity,owner,hit.velocity*.25,hit.position,hit.damage,4)
            thisEntity:Attribute_SetIntValue('melee_dispatch',1)
            hit.target:TakeDamage(info);DestroyDamageInfo(info)
            thisEntity:Attribute_SetIntValue('melee_dispatch',0)
            thisEntity:Attribute_SetIntValue('melee_hits',thisEntity:Attribute_GetIntValue('melee_hits',0)+1)
            print('[MELEE] HIT target='..hit.target:GetName()..' speed='..math.floor(hit.speed)..' damage='..hit.damage..' region='..hit.region)
        end
    end
    return held and .016 or .05
end
function Activate(activationType)
    thisEntity:Attribute_SetIntValue('melee_weapon',1)
    require('weapon_hands').SetPhysicsMass(thisEntity,.28)
    thisEntity:RedirectOutput('OnPlayerPickup','MeleePickedUp',thisEntity)
    thisEntity:RedirectOutput('OnAttachedToHand','MeleePickedUp',thisEntity)
    thisEntity:RedirectOutput('OnPhysGunDrop','MeleeDropped',thisEntity)
    thisEntity:RedirectOutput('OnDetachedFromHand','MeleeDropped',thisEntity)
    MeleeDropped();thisEntity:SetContextThink('MeleeBlade',think,.05)
end
