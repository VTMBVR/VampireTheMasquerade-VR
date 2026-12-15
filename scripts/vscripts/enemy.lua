-- Animgraph enemy damage receiver. Bone-bound shells receive native weapon hits.
local data=require('enemy_data')
local lastClip=nil
local ai=nil
local feedback=require('enemy_feedback')
local function valid(e) return e and not e:IsNull() end
local function attr(key,default) return thisEntity:Attribute_GetIntValue('enemy_'..key,default) end
local function store(key,value) thisEntity:Attribute_SetIntValue('enemy_'..key,value) end
local function log(message) print('[ENEMY] '..thisEntity:GetName()..' '..message) end
local function play(clip)
    local choices=data.clips[clip]
    if not choices then return false end
    local previous=attr('clip',0)
    local index=choices[1]
    if index==previous and choices[2] then index=choices[2] end
    thisEntity:SetGraphParameterEnum('enemy_clip',index)
    store('clip',index);lastClip=clip
    return true
end
local function regionAt(position)
    if not position then return 2,'chest' end
    local nearest,distance=2,math.huge
    local name='chest'
    for _,box in ipairs(data.regions) do
        local index=thisEntity:ScriptLookupAttachment(box.attachment)
        if index and index>0 then
            local delta=position-thisEntity:GetAttachmentOrigin(index)
            local a=thisEntity:GetAttachmentAngles(index)
            local angles=QAngle(a.x,a.y,a.z)
            local axes={RotatePosition(Vector(0,0,0),angles,Vector(1,0,0)),
                RotatePosition(Vector(0,0,0),angles,Vector(0,1,0)),
                RotatePosition(Vector(0,0,0),angles,Vector(0,0,1))}
            local d,center=0,0
            for i,axis in ipairs(axes) do
                local coordinate=delta:Dot(axis)
                local gap=math.max(0,math.abs(coordinate)-box.half[i]);d=d+gap*gap
                center=center+(coordinate/box.half[i])^2
            end
            -- Original torso boxes overlap. Break interior ties by proximity
            -- to the animated box centre, rather than whichever was listed first.
            d=d+center*.00001
            if d<distance then nearest,distance,name=box.group,d,box.name end
        end
    end
    return nearest,name
end
local function directionOf(hit)
    local toward
    if valid(hit.attacker) then toward=hit.attacker:GetAbsOrigin()-thisEntity:GetAbsOrigin()
    elseif hit.damage_direction then toward=hit.damage_direction*-1 end
    if not toward then return 'front' end
    local forward=thisEntity:GetForwardVector();local left=Vector(-forward.y,forward.x,0)
    local f,l=toward:Dot(forward),toward:Dot(left)
    if math.abs(l)>math.abs(f) then return l>0 and 'left' or 'right' end
    return f>=0 and 'front' or 'back'
end
function EnemyReset()
    thisEntity:SetContextThink('EnemyRecover',nil,0)
    thisEntity:SetHealth(10000)
    store('health',120);store('dead',0);store('hits',0);store('group',0)
    store('ready',1);play('idle01')
    if ai then ai:Reset() end
    log('READY health=120')
end
function Activate(activationType)
    ai=require('enemy_ai').New(thisEntity,{play=play,durations=data.durations,dead=function() return attr('dead',0)==1 end})
    if attr('ready',0)==0 then EnemyReset()
    elseif attr('dead',0)==1 then play('death01');ai:Stop()
    else
        thisEntity:SetHealth(10000);play('idle01')
        thisEntity:SetContextThink('EnemyAI',function() return ai:Tick() end,.03)
    end
    feedback.Track(thisEntity)
end
function OnTakeDamage(hit)
    if attr('dead',0)==1 or not hit or (tonumber(hit.damage) or 0)<=0 then return end
    -- This weapon supplies speed-gated slash damage itself. Suppress the
    -- engine's independent prop-impact damage, including dropped-weapon hits.
    if valid(hit.inflictor) and hit.inflictor:Attribute_GetIntValue('melee_weapon',0)==1
        and hit.inflictor:Attribute_GetIntValue('melee_dispatch',0)~=1 then return end
    local group,name=regionAt(hit.damage_position)
    local amount=math.max(1,math.floor(hit.damage+.5))
    local health=math.max(0,attr('health',120)-amount)
    store('health',health);store('hits',attr('hits',0)+1);store('group',group)
    feedback.Hit(thisEntity,amount,group)
    -- The scripted death pose must finish before the native NPC dies/ragdolls.
    thisEntity:SetHealth(10000)
    local clip
    if health==0 then
        store('dead',1);thisEntity:SetContextThink('EnemyRecover',nil,0);clip='death01'
        if ai then ai:Stop() end
    elseif group==1 then clip='hit_head_'..directionOf(hit)
    elseif group==6 or group==7 then clip='hit_stepback'
    else clip='hit_torso_'..directionOf(hit) end
    if health>0 and ai then ai:Interrupt(data.durations[clip] or .6) end
    play(clip)
    log('HIT region='..name..' group='..group..' damage='..hit.damage..' health='..health..' clip='..clip)
    if health>0 then
        thisEntity:SetContextThink('EnemyRecover',function()
            if attr('dead',0)==0 then
                if ai then ai.pose=nil end
                play('idle01')
            end
        end,data.durations[clip] or .6)
    end
end
function EnemyStatus()
    log('STATUS health='..attr('health',120)..' hits='..attr('hits',0)..' group='..attr('group',0)..' clip='..tostring(lastClip))
    if ai then log('AI state='..ai.state..' enabled='..tostring(ai.enabled)..' attacks='..ai.attacks..' landed='..ai.landed) end
end
function EnemyGetState()
    return {health=attr('health',120),dead=attr('dead',0)==1,clip=lastClip,
        state=ai and ai.state or 'idle',enabled=ai and ai.enabled or false,
        attacking=ai and ai.attack~=nil or false,attacks=ai and ai.attacks or 0,landed=ai and ai.landed or 0}
end
function EnemyAIEnable() if ai then ai:Enable(true) end end
function EnemyAIDisable() if ai then ai:Enable(false) end end
