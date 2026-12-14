-- Alyx handles the shoulder, reserve, haptics and the actual pickup. The
-- adapter never dispenses supplies. It marks a clip which the engine issued
-- so the armory can use its existing geometry and accept a partial last clip.
local M={}
local wheel=require('arsenal_wheel')
local hands=require('weapon_hands')
local catalog=require('weapon_data')
local class='item_hlvr_clip_generic_pistol'
local kinds={magazine=1,round=2,bolt=3,tank=4}
local drop,withdraw,controller
local listening=false
local guards={}
local function valid(e)return e and not e:IsNull()end
local function protect(e)
    if not guards[e]and e:GetName()~=''then guards[e]=hands.IgnorePlayerCollision(e,true)end
end
function M.Tick()
    for e,guard in pairs(guards)do
        if not valid(e)then guard:Cleanup();guards[e]=nil end
    end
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
    withdraw=p and {profile=p,when=Time()}or nil
end
function M.Init(host)
    controller=host;drop=nil;withdraw=nil
    if listening then return end
    listening=true
    ListenToGameEvent('player_drop_ammo_in_backpack',onDrop,nil)
    ListenToGameEvent('player_retrieved_backpack_clip',onDraw,nil)
end
function M.Picked(e)
    if not valid(controller)or not valid(e)or e:GetClassname()~=class then return end
    if withdraw and Time()-withdraw.when<.8 then
        local p=withdraw.profile;withdraw=nil
        local available=attr(controller,'observed')
        local qty=math.min(available,p.capacity)
        if qty<=0 then return end
        attr(controller,'observed',available-qty)
        local kind=kinds[p.mechanics.ammoKind]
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
            print('[BACKPACK] RETRIEVED',p.id,qty,available-qty)
        end
    end
end
function M.Released(e)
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
function M.Remainder(p,k,quantity,position)
    if quantity<=0 then return end
    local remainderKind=k==1 and 2 or k
    local first=position+Vector(0,0,1)
    -- Materialize any unconsumed units at the point of interaction. A
    -- partially consumed engine entity cannot be returned as a full clip.
    if remainderKind==2 then
        for i=1,quantity do
            local e=M.Create(p,2,1,first+Vector(0,0,(i-1)*.7),QAngle(0,0,0),'')
            if valid(e)then e:SetEntityName('arsenal_round_'..e:GetEntityIndex())end
        end
    else
        local e=M.Create(p,k,quantity,first,QAngle(0,0,0),'')
        if valid(e)then e:SetEntityName('arsenal_remainder_'..e:GetEntityIndex())end
    end
end
return M
