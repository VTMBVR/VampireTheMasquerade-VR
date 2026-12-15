-- Read-only, world-space damage feedback for the training arena.
local M={}
local bars,popups={},{}
local serial,nextUpdate=0,0
local function valid(e)return e and not e:IsNull()end
local function signal(entry,prefix,value,bits)
    value=math.max(0,math.floor(value))
    local old=entry.values[prefix]or 0
    for i=0,bits-1 do
        local a=math.floor(old/2^i)%2;local b=math.floor(value/2^i)%2
        if a~=b then
            if b==1 then entry.panel:AddCSSClasses(prefix..i)else entry.panel:RemoveCSSClasses(prefix..i)end
        end
    end
    entry.values[prefix]=value
end
local function panel(name,position)
    local e=Entities:FindByName(nil,name)or SpawnEntityFromTableSynchronous('point_clientui_world_panel',{
        targetname=name,origin=position,angles=QAngle(0,0,0),
        dialog_layout_name='file://{resources}/layout/custom_game/enemy_feedback.xml',
        width=20,height=5,panel_dpi=12.8,horizontal_align='1',vertical_align='1',
        orientation='2',enabled=1,ignore_input=1,ignore_depth=true,interact_distance=0})
    if not valid(e)then return nil end
    -- A restored panel can outlive the Lua module that last set its bits.
    for _,p in ipairs({{'EH',8},{'ED',16}})do
        for i=0,p[2]-1 do e:RemoveCSSClasses(p[1]..i)end
    end
    e:RemoveCSSClasses('DamageFloat');e:RemoveCSSClasses('HeadHit')
    e:IgnoreUserInput();return{panel=e,values={}}
end
local function head(actor)
    local i=actor.ScriptLookupAttachment and actor:ScriptLookupAttachment('enemy_bip01_head')
    if i and i>0 then return actor:GetAttachmentOrigin(i)+Vector(0,0,10)end
    return actor:GetAbsOrigin()+Vector(0,0,82)
end
function M.Track(actor)
    if not valid(actor)or actor:Attribute_GetIntValue('fightbox_enemy',0)~=1 then return end
    local entry=bars[actor]
    if not entry or not valid(entry.panel)then
        entry=panel(actor:GetName()..'_health',head(actor));bars[actor]=entry
    end
    if entry then signal(entry,'EH',actor:Attribute_GetIntValue('enemy_health',120),8)end
end
function M.Hit(actor,amount,group)
    M.Track(actor)
    if not valid(actor)or actor:Attribute_GetIntValue('fightbox_enemy',0)~=1 then return end
    local now=Time();local last=popups[#popups]
    if last and last.actor==actor and now-last.start<.1 and valid(last.panel)then
        last.amount=last.amount+amount;signal(last,'ED',last.amount,16)
        if group==1 then last.panel:AddCSSClasses('HeadHit')end
        return
    end
    while #popups>=24 do local old=table.remove(popups,1);if valid(old.panel)then UTIL_Remove(old.panel)end end
    serial=serial+1;local at=head(actor)+Vector((serial%3-1)*3,0,4)
    local entry=panel('enemy_damage_'..serial,at)
    if not entry then return end
    entry.panel:AddCSSClasses('DamageFloat');if group==1 then entry.panel:AddCSSClasses('HeadHit')end
    entry.actor=actor;entry.amount=amount;entry.start=now;entry.position=at
    signal(entry,'ED',amount,16);popups[#popups+1]=entry
end
function M.ClearTransient()
    for _,e in ipairs(Entities:FindAllByClassname('point_clientui_world_panel'))do
        if e:GetName():match('^enemy_damage_')then UTIL_Remove(e)end
    end
    popups={}
end
function M.Tick()
    local now=Time();if now<nextUpdate then return end;nextUpdate=now+.03
    local player=Entities:GetLocalPlayer()
    local eye=valid(player)and(player.EyePosition and player:EyePosition()or player:GetAbsOrigin())
    local function face(entry,position)
        entry.panel:SetAbsOrigin(position)
        if eye then local a=VectorToAngles(eye-position);entry.panel:SetAbsAngles(0,a.y,0)end
    end
    for actor,entry in pairs(bars)do
        if not valid(actor)or not entry or not valid(entry.panel)then
            if entry and valid(entry.panel)then UTIL_Remove(entry.panel)end;bars[actor]=nil
        else
            signal(entry,'EH',actor:Attribute_GetIntValue('enemy_health',120),8)
            face(entry,head(actor))
        end
    end
    for i=#popups,1,-1 do
        local entry=popups[i];local age=now-entry.start
        if age>1.05 or not valid(entry.panel)then
            if valid(entry.panel)then UTIL_Remove(entry.panel)end;table.remove(popups,i)
        else face(entry,entry.position+Vector(0,0,age*13))end
    end
end
return M
