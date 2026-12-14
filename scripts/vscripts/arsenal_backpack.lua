-- Alyx still owns the shoulder gesture, deposits and native pickup.
-- The arena lends a fresh item on every empty-pack reach.
local M={}
local wheel=require('arsenal_wheel')
local hands=require('weapon_hands')
local catalog=require('weapon_data')
local class='item_hlvr_clip_generic_pistol'
local kinds={magazine=1,round=2,bolt=3,tank=4}
local drop,withdraw,controller
local listening=false
local guards={}
local displays={}
local function valid(e)return e and not e:IsNull()end
local function protect(e)
    if not guards[e]and e:GetName()~=''then guards[e]=hands.IgnorePlayerCollision(e,true)end
end
local function attr(e,key,value)
    if value~=nil then e:Attribute_SetIntValue('weapon_ammo_'..key,value)end
    return e:Attribute_GetIntValue('weapon_ammo_'..key,0)
end
local function current()
    local e=wheel.Active()
    if not valid(e)then return nil end
    local k=e:Attribute_GetIntValue('armory_index',0)
    return catalog.weapons[catalog.order[k]]
end
local lending=false
local arena=false
local function finishLoan()
    if lending then
        Convars:SetInt('sv_infinite_clips',0)
        lending=false
    end
end
function M.Unlimited(p)
    return arena and valid(controller)and p and p.ammoModel and p.nativeModel and true or false
end
function M.Quantity(p,k)
    -- An individual pickup must never unpack a full bundle at the hand.
    if k==1 then return math.max(1,p.capacity-1)end
    return k==4 and p.capacity or 1
end
-- A native backpack item uses the palm transform even for tiny props.
-- Leave the held physics and shoulder transaction to Alyx. Render loose
-- units between the two tracked fingertips and use that same point for UI.
local function restore(id)
    local r=displays[id]
    if not r then return end
    if valid(r.item)then r.item:RemoveEffects(32)end
    if valid(r.model)then UTIL_Remove(r.model)end
    displays[id]=nil
end
function M.Display(e)
    for _,r in pairs(displays)do
        if r.item==e and valid(r.model)then return r.model end
    end
    return e
end
local function fingers(id)
    local e=hands.Held(id)
    local r=displays[id]
    if not valid(e)or attr(e,'kind')~=2 or attr(e,'held')~=1 or
       (valid(e:GetMoveParent())and e:GetMoveParent():GetClassname()=='hlvr_weapon_generic_pistol')then
        restore(id);return
    end
    if r and (r.item~=e or not valid(r.model)or not valid(r.glove))then restore(id);r=nil end
    if not r then
        local glove=require('weapon_grip_pose').Pinch(id)
        if not valid(glove)then return end
        local a,b=glove:ScriptLookupAttachment('thumb_tip'),glove:ScriptLookupAttachment('index_finger_tip')
        if not a or not b or a<=0 or b<=0 then return end
        local proxy=SpawnEntityFromTableSynchronous('prop_dynamic_override',{
            targetname='arena_pinch_'..id,model=e:GetModelName(),solid=0,origin=e:GetAbsOrigin()})
        if not valid(proxy)then return end
        proxy:SetParent(glove,'')
        r={model=proxy,item=e,glove=glove,a=a,b=b};displays[id]=r
    end
    local a,b=r.glove:GetAttachmentOrigin(r.a),r.glove:GetAttachmentOrigin(r.b)
    local mid=(a+b)*.5
    if (mid-e:GetAbsOrigin()):Length()>8 then restore(id);return end
    local axis=e:GetUpVector()
    local span=(a-b):Normalized()
    local flat=axis-span*axis:Dot(span)
    if flat:Length()>.15 then axis=flat:Normalized()end
    local angle=RotateOrientation(VectorToAngles(axis),QAngle(90,0,0))
    r.model:SetAbsOrigin(mid);r.model:SetAbsAngles(angle.x,angle.y,angle.z)
    e:AddEffects(32)
end
-- Use a neutral physics prop for the arena's magazine handoff. The real
-- engine clip must remain available for the native shoulder transaction,
-- but must never attach to the invisible selector item on the way back.
local function handoff(id,e)
    local h=hands.Hand(id)
    if not valid(h)or not valid(e)or e:GetClassname()~=class or attr(e,'kind')~=1 or
        attr(e,'held')==0 or attr(e,'handoff')~=0 then return end
    local w=require('arsenal').Weapon()
    if not valid(w)or w:Attribute_GetIntValue('weapon_native_owner',0)==0 then return end
    local p=current()
    if not M.Unlimited(p)or p.ammoIndex~=attr(e,'type')then return end
    local a=hands.GripOrigin(h)
    if (w:GetAbsOrigin()-a):Length()>16 then return end
    if valid(e:GetMoveParent())then return end
    attr(e,'handoff',1)
    local proxy=SpawnEntityFromTableSynchronous('prop_physics',{
        model=p.ammoModel,origin=e:GetAbsOrigin(),angles=e:GetAngles(),vscripts='arsenal_ammo.lua',
        physdamagescale=0,carrytype_override='CARRY_TYPE_1H_RIGID',candepositinitemholder=false})
    if not valid(proxy)then attr(e,'handoff',0);return end
    proxy:SetEntityName('arsenal_transfer_'..proxy:GetEntityIndex())
    for _,key in ipairs({'type','kind','quantity','capacity','caliber'})do attr(proxy,key,attr(e,key))end
    proxy:Attribute_SetIntValue('melee_weapon',1)
    hands.SetPhysicsMass(proxy,.06)
    attr(proxy,'insert_ready',0)
    hands.ConsumeAmmo(e)
    local attempts=0
    proxy:SetContextThink('CarryTransfer',function()
        if not valid(proxy)or not valid(h)then return nil end
        if hands.Held(id)==proxy then attr(proxy,'insert_ready',1);return nil end
        if hands.Held(id)or attempts>=3 or not (hands.Button(h,3)or hands.Button(h,4))then return nil end
        attempts=attempts+1
        proxy:SetAbsOrigin(hands.GripOrigin(h))
        hands.Grab(proxy,h)
        return .055
    end,.025)
end
function M.Tick()
    fingers(0);fingers(1)
    if arena then
        local id=Convars:GetBool('hlvr_left_hand_primary')and 1 or 0
        handoff(id,hands.Held(id))
    end
    for e,guard in pairs(guards)do
        if not valid(e)then guard:Cleanup();guards[e]=nil end
    end
    -- Never leave the session-wide option on when the hand is away.
    local p=current()
    if M.Unlimited(p)and attr(controller,'observed')==0 then
        local id=Convars:GetBool('hlvr_left_hand_primary')and 1 or 0
        local h=hands.Hand(id)
        local player=Entities:GetLocalPlayer()
        local head=valid(player)and player:GetHMDAvatar()
        if valid(h)and valid(head)and not hands.Held(id)then
            local delta=hands.GripOrigin(h)-head:GetAbsOrigin()
            local yaw=math.rad(head:GetAngles().y)
            if delta.x*math.cos(yaw)+delta.y*math.sin(yaw)<0 and delta:Length()<26 then
                if not lending and not Convars:GetBool('sv_infinite_clips')then
                    Convars:SetInt('sv_infinite_clips',1)
                    lending=true
                end
                return
            end
        end
    end
    finishLoan()
end
local function mark(e,p,k,q)
    attr(e,'type',p.ammoIndex);attr(e,'kind',k);attr(e,'quantity',q)
    attr(e,'capacity',q);attr(e,'caliber',p.mechanics.caliberId or 0)
    attr(e,'insert_ready',1);e:Attribute_SetIntValue('melee_weapon',1)
end
local function onDrop(event)
    if not valid(controller)or (event.ammotype or event.ammoType)~='AlyxGun'then return end
    if not drop or Time()-drop.when>1.5 then return end
    -- No quantity is included with the native pickup event. Only account for
    -- confirmed engine transactions, never a throw or a rejected deposit.
    local count=attr(controller,'observed')+drop.quantity
    attr(controller,'observed',count)
    print('[BACKPACK] STORED',drop.quantity,count)
    drop=nil
end
local function onDraw()
    local p=current()
    withdraw=p and {profile=p,when=Time(),training=Convars:GetBool('sv_infinite_clips')}or nil
    finishLoan()
end
function M.Init(host,training)
    finishLoan()
    arena=training==true
    controller=host;drop=nil;withdraw=nil
    for id=0,1 do
        restore(id)
        local stale=Entities:FindByName(nil,'arena_pinch_'..id)
        if valid(stale)then UTIL_Remove(stale)end
    end
    if listening then return end
    listening=true
    ListenToGameEvent('player_drop_ammo_in_backpack',onDrop,nil)
    ListenToGameEvent('player_retrieved_backpack_clip',onDraw,nil)
    ListenToGameEvent('game_newmap',finishLoan,nil)
    ListenToGameEvent('player_disconnect',finishLoan,nil)
end
function M.Picked(e)
    if not valid(controller)or not valid(e)or e:GetClassname()~=class then return end
    if attr(e,'type')>0 then e:RemoveEffects(32)end
    if withdraw and Time()-withdraw.when<.8 then
        local p=withdraw.profile;local training=withdraw.training;withdraw=nil
        local available=attr(controller,'observed')
        -- The genuine pickup event is authoritative if Alyx has other
        -- supplies (e.g. restored games predating our observed counter).
        local kind=kinds[p.mechanics.ammoKind]
        local size=M.Quantity(p,kind)
        local qty=available>0 and not training and math.min(available,size)or size
        local remaining=training and available or math.max(0,available-qty)
        attr(controller,'observed',remaining)
        if p.ammoModel and kind then
            mark(e,p,kind,qty)
            e:SetEntityName('arsenal_retrieved_'..e:GetEntityIndex())
            if kind==1 or kind==2 then protect(e)end
            -- Alyx constructs the clip with its model from the native weapon.
            -- Swapping a live physics model here breaks its hand constraint.
            attr(e,'insert_ready',0)
            e:SetContextThink('ReadyAfterPickup',function()
                if valid(e)then attr(e,'insert_ready',1)end
                return nil
            end,.22)
            print('[BACKPACK] RETRIEVED',p.id,qty,remaining,training and 'training'or 'stock')
        end
    end
end
function M.Released(e)
    for id=0,1 do if displays[id]and displays[id].item==e then restore(id)end end
    if valid(e)and e:GetClassname()==class and attr(e,'type')>0 then
        drop={when=Time(),quantity=attr(e,'quantity')}
    end
end
function M.Create(p,kind,qty,position,angles,name)
    local model=kind==2 and p.mechanics.ammoKind=='magazine'and p.mechanics.looseRoundModel or p.ammoModel
    if not model or qty<1 then return nil end
    local e=SpawnEntityFromTableSynchronous(class,{
        targetname=name,origin=position,angles=angles,ammo_per_clip=qty,
        model=model,model_right_handed=model,model_left_handed=model,
        glow_effect='models/weapons/vr_alyxgun/vr_alyxgun_clip_glow.vpcf',
        physdamagescale=0,carrytype_override='CARRY_TYPE_1H_RIGID',
        candepositinitemholder=false})
    if valid(e)then
        mark(e,p,kind,qty)
        if kind==1 or kind==2 then protect(e)end
    end
    return e
end
function M.Items()
    local t={}
    for _,name in ipairs({'prop_physics',class})do
        for _,item in ipairs(Entities:FindAllByClassname(name))do
            if attr(item,'type')>0 then t[#t+1]=item end
        end
    end
    return t
end
function M.Native(e)return valid(e)and e:GetClassname()==class end
-- An engine clip is indivisible. An overfull legacy clip in the unlimited
-- arena must not scatter its surplus into the other hand or onto the floor.
function M.Remainder(p,k,quantity,position)
    if quantity<=0 or M.Unlimited(p)then return end
    local e=M.Create(p,k,quantity,position+Vector(0,0,1),QAngle(0,0,0),'')
    if valid(e)then e:SetEntityName('arsenal_remainder_'..e:GetEntityIndex())end
end
return M
