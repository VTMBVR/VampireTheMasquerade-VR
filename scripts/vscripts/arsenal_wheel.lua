-- Inventory pages are sets of real hand attachments. Alyx creates and owns
-- the selector, its four buttons, the center hand and all ammo counters.
local M={}
local data=require('weapon_data')
local fields=require('weapon_mechanics').fields
local hands=require('weapon_hands')
local host,active,attachedHand=nil,nil,nil
local original,items,byIndex={}, {}, {}
local page,heldMenu,heldGrip,turn=0,false,false,false
local observing=false
local nextHandCheck,lastHandId=nil,nil
local special={'hlvr_prop_renderable_glove','hand_use_controller','worldui_interact_controller','hlvr_weaponswitch_controller'}
local directions={8,9,1,4}
local function valid(e)return e and not e:IsNull()end
local function kept(e)return valid(e)and e:GetClassname()=='hlvr_weapon_generic_pistol'and e:GetName():find('^bloodlines_arsenal_')~=nil end
local function number(e,key)return e:Attribute_GetIntValue('armory_'..key,0)end
local function stamp(e,key,v)e:Attribute_SetIntValue('armory_'..key,math.floor(v+.5))end
local function primary()
    local id=Convars:GetBool('hlvr_left_hand_primary')and 0 or 1
    return hands.Hand(id),id
end
function M.Name(p)return 'bloodlines_arsenal_'..p.id end
function M.Icon(p)return 'models/weapons/arsenal/inventory/'..p.id..'.vmdl'end
function M.Entry(i)return byIndex[i]end
function M.Page()return page end
function M.Pages()
    local n=0
    for slot,r in pairs(items)do if valid(r.entity)then n=math.max(n,math.ceil(slot/4))end end
    return n
end
function M.Active()return active end
function M.Owns(e)return kept(e)end
function M.Snapshot(r)
    if not r then return nil end
    if r.snapshot then return r.snapshot end
    if not valid(r.entity)or number(r.entity,'saved')==0 then return nil end
    local t={}
    for _,k in ipairs(fields)do t[k]=number(r.entity,k)end
    return t
end
function M.Save(e,s)
    if not kept(e)or not s then return end
    local r=byIndex[number(e,'index')]
    if not r or r.entity~=e then return end
    for _,k in ipairs(fields)do
        if not r.snapshot or r.snapshot[k]~=s[k]then stamp(e,k,s[k]or 0)end
    end
    r.snapshot=s
    stamp(e,'saved',1)
end
local function insert(list,e)
    for _,v in ipairs(list)do if v==e then return end end
    list[#list+1]=e
end
local function belongs(e)
    local c=e:GetClassname()
    return c=='hlvr_weapon_rapidfire'or c=='hlvr_weapon_energygun'or c=='hlvr_weapon_shotgun'or
        c=='hlvr_multitool'or c=='hlvr_weapon_generic_pistol'
end
-- Reinstall the four special attachments in Alyx order before adding items.
-- Only detach handles. Never delete or reconstruct a stock item on a page turn.
local function apply(n,selected,omit)
    local h=primary()
    if not valid(h)or not valid(h:GetHandAttachment())then return false end
    local found,other={},{}
    -- On a hand swap the selector can precede the weapons in the stack.
    -- Unregister known entries while it can still remove their panels.
    for _,r in pairs(items)do
        if valid(r.entity)then h:RemoveHandAttachmentByHandle(r.entity)end
    end
    for _,stock in ipairs(original)do
        if valid(stock)then h:RemoveHandAttachmentByHandle(stock)end
    end
    local e=h:GetHandAttachment()
    while valid(e)do
        local class=e:GetClassname();local reserved=false
        for _,k in ipairs(special)do if class==k then found[k]=e;reserved=true;break end end
        if not reserved and not kept(e)then
            if belongs(e)then
                insert(original,e)
                e:Attribute_SetIntValue('armory_original',1)
            else insert(other,e)end
        end
        h:RemoveHandAttachmentByHandle(e)
        e=h:GetHandAttachment()
    end
    for _,k in ipairs(special)do if valid(found[k])then h:AddHandAttachment(found[k])end end
    for i=#other,1,-1 do h:AddHandAttachment(other[i])end
    if n==0 then
        for i=#original,1,-1 do if valid(original[i])then h:AddHandAttachment(original[i])end end
    else
        for i=(n-1)*4+1,n*4 do
            local r=items[i]
            if r and valid(r.entity)and r.entity~=selected and r.entity~=omit then h:AddHandAttachment(r.entity)end
        end
    end
    if valid(selected)then h:AddHandAttachment(selected)
    elseif valid(found.hand_use_controller)then
        h:AddHandAttachment(found.hand_use_controller);h:AddHandAttachment(found.hand_use_controller)
    end
    active=selected;page=n;attachedHand=h
    if valid(host)then stamp(host,'page',n)end
    print('[WHEEL] PAGE',n,M.Pages())
    return true
end
function M.Empty()
    local h=primary()
    if not valid(h)or not valid(h:GetHandAttachment())then return false end
    local t={};Entities:GetLocalPlayer():GatherCriteria(t)
    if t.primaryhand_active_attachment~='hand_use_controller'then return apply(page,nil)end
    return true
end
function M.Prepare(profile)
    local row=byIndex[profile.index]
    if row and valid(row.entity)then
        local target=math.ceil(row.slot/4)
        -- A replacement taken from the bench keeps the slot and state.
        -- Do not briefly equip the previous handle before acquiring it.
        if target~=page and not apply(target,nil,row.entity)then return nil end
        return row.slot,row.entity
    end
    local slot=1
    while items[slot]and valid(items[slot].entity)do slot=slot+1 end
    local target=math.ceil(slot/4)
    if page~=target and not apply(target,nil)then return nil end
    return slot,nil
end
function M.Direction(slot)return directions[(slot-1)%4+1]end
function M.Add(e,p,slot,grip)
    local row={entity=e,profile=p,slot=slot,grip=grip or 0}
    stamp(e,'slot',slot);stamp(e,'index',p.index);stamp(e,'pose',row.grip)
    items[slot]=row;byIndex[p.index]=row;active=e
    return row
end
-- Changing the dominant controller can recreate all the native handles,
-- including items on inactive pages. Resolve the replacements by their
-- unique inventory names and keep the last committed pose and counters.
local function remap(id)
    local replacements,retired={},{}
    for _,e in ipairs(Entities:FindAllByClassname('hlvr_weapon_generic_pistol'))do
        if kept(e)and (e:GetModelName():find('_lhand',1,true)~=nil)==(id==0)then
            local name=e:GetName()
            if not replacements[name]or number(e,'index')==0 then replacements[name]=e end
        end
    end
    local rebuilt=false
    for slot,r in pairs(items)do
        local nextEntity=replacements[M.Name(r.profile)]
        if valid(nextEntity)and nextEntity~=r.entity then
            local old=r.entity
            local saved=M.Snapshot(r)
            r.entity=nextEntity
            stamp(nextEntity,'slot',slot);stamp(nextEntity,'index',r.profile.index)
            stamp(nextEntity,'pose',r.grip)
            if saved then
                r.snapshot=nil;M.Save(nextEntity,saved)
                stamp(nextEntity,'display',(saved.rounds or 0)+(saved.chamber or 0))
            end
            if valid(old)then retired[#retired+1]=old end
            rebuilt=true
        end
    end
    if rebuilt or attachedHand then apply(page,nil)end
    for _,e in ipairs(retired)do
        if valid(e)then e:SetEntityName('retired_carrier_'..e:GetEntityIndex());UTIL_Remove(e)end
    end
    print('[WHEEL] HAND',id,page)
end
function M.Forget(e)
    if not kept(e)then return end
    local slot=number(e,'slot')
    if items[slot]and items[slot].entity==e then
        byIndex[items[slot].profile.index]=nil;items[slot]=nil
    end
    if active==e then active=nil end
    local target=math.min(page,M.Pages())
    apply(target,nil)
    UTIL_Remove(e)
end
function M.Init(controller)
    host=controller;active=nil;attachedHand=nil
    items={};byIndex={};original={}
    heldMenu=false;heldGrip=false;turn=false;nextHandCheck=nil
    local _,id=primary();lastHandId=id
    for _,c in ipairs({'hlvr_weapon_rapidfire','hlvr_weapon_energygun','hlvr_weapon_shotgun','hlvr_multitool','hlvr_weapon_generic_pistol'})do
        for _,e in ipairs(Entities:FindAllByClassname(c))do
            local index=number(e,'index');local slot=number(e,'slot')
            if kept(e)and slot>0 and data.order[index]then
                M.Add(e,data.weapons[data.order[index]],slot,number(e,'pose'))
            elseif number(e,'original')==1 then insert(original,e)end
        end
    end
    page=math.min(number(host,'page'),M.Pages());active=nil
    if not observing then
        observing=true
        ListenToGameEvent('player_shoot_weapon',function()
            if valid(active)then stamp(active,'display',math.max(0,number(active,'display')-1))end
        end,nil)
    end
end
function M.Tick(hand,id,player)
    local off=hands.Hand(1-id)
    local menu=hands.Button(hand,5)
    local grip=valid(off)and hands.GripPressed(off)
    if lastHandId~=id then
        lastHandId=id;nextHandCheck=Time()+.3;active=nil;turn=false
    end
    if nextHandCheck then
        if Time()<nextHandCheck or menu then return nil end
        nextHandCheck=nil;remap(id)
    end
    if menu and grip and not heldGrip and not hands.Held(1-id)and M.Pages()>0 then
        turn=true
        if off.FireHapticPulse then pcall(off.FireHapticPulse,off,1)end
    end
    if turn and not menu and heldMenu then
        turn=false
        apply((page+1)%(M.Pages()+1),nil)
    end
    heldGrip=grip;heldMenu=menu
    if attachedHand and attachedHand~=hand and not menu then apply(page,nil)end
    if menu or page==0 then active=nil;return nil end
    local t={};player:GatherCriteria(t)
    if t.primaryhand_active_attachment~='hlvr_weapon_generic_pistol'then active=nil;return nil end
    if valid(active)then return byIndex[number(active,'index')]end
    -- GetHandAttachment returns the top of the registration stack even after
    -- a switch. Only the selected native model follows the current hand.
    local anchor=hand:GetAbsOrigin()+hand:GetUpVector()*2
    local nearest,score=nil,math.huge
    for slot=(page-1)*4+1,page*4 do
        local r=items[slot]
        if r and valid(r.entity)then
            local delta=(r.entity:GetAbsOrigin()-anchor):Length()
            if delta<score then nearest=r;score=delta end
        end
    end
    if score>.65 then return nil end
    active=nearest and nearest.entity or nil
    return nearest
end
return M
