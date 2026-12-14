-- Inventory pages are sets of real hand attachments. Alyx creates and owns
-- the selector, its four buttons, the center hand and all ammo counters.
local M={}
local data=require('weapon_data')
local fields=require('weapon_mechanics').fields
local hands=require('weapon_hands')
local host,active,attachedHand=nil,nil,nil
local original,items,byIndex={}, {}, {}
local page,heldMenu,heldGrip=0,false,false
local observing=false
local nextHandCheck,lastHandId=nil,nil
local dirty=false
local previousTrigger=false
local untilTime=0
local special={'hlvr_prop_renderable_glove','hand_use_controller','worldui_interact_controller','hlvr_weaponswitch_controller'}
local directions={8,9,1,4}
local function valid(e)return e and not e:IsNull()end
local function kept(e)return valid(e)and e:GetClassname()=='hlvr_weapon_generic_pistol'and e:GetName():find('^bloodlines_arsenal_')~=nil end
local function number(e,key)return e:Attribute_GetIntValue('armory_'..key,0)end
local function stamp(e,key,v)e:Attribute_SetIntValue('armory_'..key,math.floor(v+.5))end
local labels={}
local preview,choice=nil,nil
local hidden={}
local function restoreLayers()
    for e in pairs(hidden)do if valid(e)then e:RemoveEffects(32)end end
    hidden={}
end
local function clearLabels()
    for _,e in pairs(labels)do if valid(e)then UTIL_Remove(e)end end
    labels={}
end
local function bits(e,key,n,width)
    for i=0,width-1 do
        if math.floor(n/2^i)%2==1 then e:AddCSSClasses(key..i)end
    end
end
-- Non-interactive captions on the stock selector only. The empty carrier's
-- counter cannot represent the script state, and it must stay inert.
local function label(k,origin,value,total,slot)
    local e=labels[k]
    if not valid(e)then
        e=SpawnEntityFromTableSynchronous('point_clientui_world_panel',{
            targetname='fightbox_wheel_readout_'..k,origin=origin,orientation='1',
            dialog_layout_name='file://{resources}/layout/custom_game/weapon_readout.xml',
            width=k==0 and 13 or(slot and 5.95 or 3.65),height=k==0 and 1.75 or(slot and 3.3 or 1.25),panel_dpi=64,
            horizontal_align='1',vertical_align='1',ignore_input=1,enabled=1,ignore_depth=true,interact_distance=0})
        if not valid(e)then return end
        labels[k]=e;e:IgnoreUserInput()
        if k==0 then e:AddCSSClasses('Pages')end
        if slot then
            e:AddCSSClasses('Slot')
            bits(e,'Item',slot,6)
        end
        if k>0 and (slot and slot<=#data.order or not slot and require('arsenal_backpack').Unlimited(M.OnPage(k).profile))then e:AddCSSClasses('Unlimited')end
        bits(e,'Value',value,8);bits(e,'Total',total,10)
    end
    if slot and choice==k then e:AddCSSClasses('Focused')end
    e:SetAbsOrigin(origin)
end
local function panel(name)
    local icon=Entities:FindByName(nil,'wpnswitch_'..name)
    local base=valid(icon)and icon:GetMoveParent()
    if valid(base)then return base end
end
local function captions()
    local center=panel('hand_use_controller')
    if not center or M.Pages()==0 then return end
    label(0,center:GetAbsOrigin()+Vector(0,0,10.7),page,M.Pages())
    if page==0 then return end
    local reserve=valid(host)and host:Attribute_GetIntValue('weapon_ammo_observed',0)or 0
    for i=1,4 do
        local r=M.OnPage(i)
        local button=r and panel(M.Name(r.profile))
        if button then
            -- Valve separates each button into an icon layer and a text
            -- layer 0.7 units in front. Keep both native highlight targets,
            -- replacing only their dummy count, never an Alyx slot.
            if not valid(labels[i])then
                local group=button:GetMoveParent()
                if valid(group)then
                    for _,layer in ipairs(group:GetChildren())do
                        if layer:GetClassname()=='hl_vr_weapon_switch_panel'and
                           (button:GetAbsOrigin()-layer:GetAbsOrigin()):Length()<1 then
                            layer:AddCSSClasses('AmmoContainHidden')
                        end
                    end
                end
            end
            local s=M.Snapshot(r)
            local count=s and (s.rounds or 0)+(s.chamber or 0)or r.profile.capacity
            label(i,button:GetAbsOrigin()+button:GetRightVector()*1.28+button:GetUpVector()*.86,count,math.min(reserve,999))
        end
    end
end
local function primary()
    local id=Convars:GetBool('hlvr_left_hand_primary')and 0 or 1
    return hands.Hand(id),id
end
function M.Name(p)return 'bloodlines_arsenal_'..p.id end
function M.Icon(p)return 'models/weapons/arsenal/inventory/'..p.id..'.vmdl'end
function M.Entry(i)return byIndex[i]end
function M.OnPage(position)
    return page>0 and items[(page-1)*4+position]or nil
end
function M.Page()return preview or page end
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
    if not r.snapshot then stamp(e,'saved',1)end
    r.snapshot=s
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
    items[slot]=row;byIndex[p.index]=row;active=e;dirty=false;untilTime=0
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
    preview=nil;choice=nil;restoreLayers();clearLabels()
    for i=0,4 do
        local e=Entities:FindByName(nil,'fightbox_wheel_readout_'..i)
        if valid(e)then UTIL_Remove(e)end
    end
    host=controller;active=nil;attachedHand=nil
    items={};byIndex={};original={}
    heldMenu=false;heldGrip=false;previousTrigger=false;nextHandCheck=nil;dirty=false;untilTime=0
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
        -- Native menu bindings do not all expose the same digital action.
        -- A switch can arrive without us ever sampling the menu as held.
        ListenToGameEvent('weapon_switch',function()
            dirty=true
        end,nil)
    end
end
-- Alyx constructs its panels once, on open. Changing the attachment list
-- mid-gesture makes new icons parentless. Keep the selector and centre hand
-- live, preview each bank on its existing axes and commit only on release.
local stockIndex={hlvr_weapon_rapidfire=1,hlvr_weapon_shotgun=2,hlvr_weapon_energygun=3,hlvr_multitool=4}
local function option(pageNumber,i)
    if pageNumber==0 then
        for _,e in ipairs(original)do
            if valid(e)and stockIndex[e:GetClassname()]==i then return e,32+i,0 end
        end
    else
        local r=items[(pageNumber-1)*4+i]
        if r and valid(r.entity)then
            local s=M.Snapshot(r)
            return r.entity,r.profile.index,s and ((s.rounds or 0)+(s.chamber or 0))or r.profile.capacity
        end
    end
end
local function changePage(n)
    local base=panel('hand_use_controller')
    if not base then return end
    clearLabels()
    if not preview then
        local group=base:GetMoveParent()
        if not valid(group)then return end
        for _,e in ipairs(group:GetChildren())do
            if e:GetClassname()=='hl_vr_weapon_switch_panel'and (e:GetAbsOrigin()-base:GetAbsOrigin()):Length()>2 then
                hidden[e]=true;e:AddEffects(32)
                for _,child in ipairs(e:GetChildren())do hidden[child]=true;child:AddEffects(32)end
            end
        end
    end
    choice=nil;preview=n
    print('[WHEEL] PREVIEW',n,M.Pages())
end
local function previewSlots(hand)
    local base=panel('hand_use_controller')
    if not base then return end
    local center=base:GetAbsOrigin()
    local right,down=base:GetForwardVector(),base:GetRightVector()
    local axes={right,right*-1,down*-1,down}
    local offset=hands.GripOrigin(hand)-center
    local previous=choice
    choice=nil
    local score=2.8
    for i,axis in ipairs(axes)do
        local d=offset:Dot(axis)
        if d>score then choice=i;score=d end
    end
    if choice and not option(preview,choice)then choice=nil end
    if previous and previous~=choice and valid(labels[previous])then labels[previous]:RemoveCSSClasses('Focused')end
    if choice and previous~=choice and hand.FireHapticPulse then pcall(hand.FireHapticPulse,hand,1)end
    label(0,center+Vector(0,0,10.7),preview,M.Pages())
    for i,axis in ipairs(axes)do
        local e,k,n=option(preview,i)
        if e then label(i,center+axis*6.5+base:GetUpVector()*.85,n,0,k)end
    end
end
function M.Tick(hand,id,player)
    local off=hands.Hand(1-id)
    local menu=hands.Button(hand,5)
    local grip=valid(off)and hands.GripPressed(off)
    if lastHandId~=id then
        lastHandId=id;nextHandCheck=Time()+.3;active=nil
    end
    if nextHandCheck then
        if Time()<nextHandCheck or menu then return nil end
        nextHandCheck=nil;remap(id)
    end
    local trigger=valid(off)and hands.Button(off,3)and not grip
    if menu and heldMenu and not hands.Held(1-id)and M.Pages()>0 and
        ((grip and not heldGrip)or(trigger and not previousTrigger))then
        changePage((M.Page()+(grip and 1 or -1))%(M.Pages()+1))
        if off.FireHapticPulse then pcall(off.FireHapticPulse,off,1)end
    end
    if menu then
        if preview then previewSlots(hand)else captions()end
    elseif heldMenu then
        clearLabels();restoreLayers()
        if preview then
            local selected=choice and option(preview,choice)or nil
            apply(preview,selected)
            preview=nil;choice=nil
        end
        dirty=true
    end
    heldGrip=grip;heldMenu=menu;previousTrigger=trigger
    if attachedHand and attachedHand~=hand and not menu then apply(page,nil)end
    if menu or page==0 then active=nil;dirty=false;return nil end
    local t={};player:GatherCriteria(t)
    if t.primaryhand_active_attachment~='hlvr_weapon_generic_pistol'then active=nil;return nil end
    -- Registered attachments retain their last pose. An old slot can be
    -- closer than the equipped one during fast tracking or a dropped frame.
    -- Only resolve after a real switch, menu release or initial equip.
    local last=valid(active)and byIndex[number(active,'index')]
    if last and (last.entity~=active or math.ceil(last.slot/4)~=page)then last=nil end
    if dirty then untilTime=Time()+.22;dirty=false end
    if last and Time()>=untilTime then return last end
    local anchor=hand:GetAbsOrigin()+hand:GetUpVector()*2
    local nearest,score=nil,math.huge
    for slot=(page-1)*4+1,page*4 do
        local r=items[slot]
        if r and valid(r.entity)then
            local delta=(r.entity:GetAbsOrigin()-anchor):Length()
            if delta<score or(delta==score and r.entity==active)then nearest=r;score=delta end
        end
    end
    if not nearest then active=nil;return nil end
    if score>.65 and Time()<untilTime then return last end
    -- Unresolved frames keep the last known selection, including during
    -- a fast menu release. Never keep polling by proximity once selected.
    if last and score>.65 then return last end
    active=nearest.entity
    untilTime=0
    return nearest
end
return M
