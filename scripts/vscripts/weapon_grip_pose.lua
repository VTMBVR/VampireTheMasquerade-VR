-- The tracked physics hand remains native. A matching stock skin supplies the
-- fitted held pose, without changing controller tracking or physics bone data.
local M={}
local states={}
-- Sampled from the two calibrated idle curves. This places the index
-- fingertip about 0.6 units from the thumb without closing the whole fist.
local pinch={sequence='idle',curls={thumb=.60,index=.50,middle=.48,ring=.58,pinky=.65}}
local magazineGrip={sequence='cylinder_idle',curls={thumb=.72,index=.60,middle=.69,ring=.71,pinky=.69}}
function M.Pinch(id)
    local state=states[id]
    return state and state.fit==pinch and state.proxy or nil
end
local data=require('weapon_grip_data')
local function valid(e)return e and not e:IsNull()end
local function glove(hand)
    for _,e in ipairs(hand:GetChildren())do
        if e:GetClassname()=='hlvr_prop_renderable_glove'then return e end
    end
end
local function remove(id)
    local state=states[id];if not state then return end
    if valid(state.skin)and state.hidden then
        state.skin:RemoveEffects(32);state.skin:Attribute_SetIntValue('bloodlines_grip_hidden',0)
    end
    if valid(state.proxy)then UTIL_Remove(state.proxy)end
    states[id]=nil
end
function M.Init()
    for id=0,1 do remove(id)end
    for _,e in ipairs(Entities:FindAllByClassname('prop_dynamic'))do
        if e:GetName():find('^bloodlines_grip_skin_')then UTIL_Remove(e)end
    end
    for _,e in ipairs(Entities:FindAllByClassname('hlvr_prop_renderable_glove'))do
        if e:Attribute_GetIntValue('bloodlines_grip_hidden',0)==1 then
            e:RemoveEffects(32);e:Attribute_SetIntValue('bloodlines_grip_hidden',0)
        end
    end
end
function M.Precache(context)
    for _,side in ipairs({'right','left'})do PrecacheModel(data.hands[side].model,context)end
end
function M.Tick()
    local hands=require('weapon_hands')
    for id=0,1 do
        local hand=hands.Hand(id);local held=hands.Held(id)
        local model=valid(held)and held:GetModelName():gsub('_c$','')
        local record=model and data.models[model]
        local side=id==0 and'left'or'right'
        local kind=valid(held)and held:Attribute_GetIntValue('weapon_ammo_held',0)==1 and
            held:Attribute_GetIntValue('weapon_ammo_kind',0)
        local fit=kind==2 and pinch or (record and record[side])or(kind==1 and magazineGrip)
        local state=states[id]
        if not valid(hand)or not valid(held)or not fit then remove(id)
        else
            if not state or state.entity~=held or state.fit~=fit then
                remove(id)
                local proxy=SpawnEntityFromTableSynchronous('prop_dynamic',{
                    targetname='bloodlines_grip_skin_'..id,model=data.hands[side].model,
                    solid=0,defaultanim=fit.sequence,animateonserver=true,use_animgraph=false,
                    origin=hand:GetAbsOrigin()})
                if valid(proxy)then
                    proxy:SetSequence(fit.sequence)
                    for name,curl in pairs(fit.curls)do proxy:SetPoseParameter('finger_'..name,curl)end
                    state={entity=held,fit=fit,proxy=proxy,skin=glove(hand)};states[id]=state
                    -- Alyx's retail renderable glove exposes Add/RemoveEffects,
                    -- but not IsEffectActive. This skin belongs to the physical
                    -- hand; only our marker is used to restore it below.
                    if valid(state.skin)then
                        state.skin:AddEffects(32);state.skin:Attribute_SetIntValue('bloodlines_grip_hidden',1)
                        state.hidden=true
                    end
                end
            end
            state=states[id]
            if state and valid(state.proxy)and not state.bound then
                -- The carried prop can be held above the tracked controller
                -- by table contact. Match its solved pose, like the wrist rig.
                local socket='vr_controller_held_'..side
                local index=held:ScriptLookupAttachment(socket)
                local parent=held
                if fit==pinch or not index or index<=0 then parent=hand;socket='vr_controller_hold'end
                local rotation=QAngle(0,0,0)
                -- The stock left rendered palm is yawed 180 degrees relative
                -- to its physics-hand hold frame. Preserve that native rig
                -- registration before applying the model-local palm inverse.
                local registration=data.hands[side].palmRotation or{0,0,0}
                rotation=RotateOrientation(rotation,QAngle(registration[1],registration[2],registration[3]))
                local frame=data.hands[side].frames[fit.sequence]
                local p,a=frame.position,frame.angles
                local angles=RotateOrientation(rotation,QAngle(a[1],a[2],a[3]))
                state.proxy:SetParent(parent,socket)
                local coord=RotatePosition(Vector(0,0,0),rotation,Vector(p[1],p[2],p[3]))
                if held:Attribute_GetIntValue('weapon_support_side',0)==id+1 then
                    local a=held:GetAttachmentAngles(index)
                    local frame=QAngle(a.x,a.y,a.z)
                    local z=held:GetUpVector()
                    local function projected(axis)return z:Dot(RotatePosition(Vector(0,0,0),frame,axis))end
                    coord=coord-Vector(projected(Vector(1,0,0)),projected(Vector(0,1,0)),projected(Vector(0,0,1)))*7.5
                end
                state.proxy:SetLocalOrigin(coord)
                state.proxy:SetLocalAngles(angles.x,angles.y,angles.z)
                state.bound=true
            end
        end
    end
end
function M.Cleanup()for id=0,1 do remove(id)end end
return M
