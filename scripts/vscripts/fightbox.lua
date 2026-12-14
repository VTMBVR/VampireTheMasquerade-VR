-- World-space arena controls. Map entities keep the panel and spawn points editable in Hammer.
local vrInput=require('npc_dialog_vr_input')
local geometry=require('npc_dialog_panel')
local arsenal=require('arsenal')
local impacts=require('weapon_impacts')
local feedback=require('enemy_feedback')
local MODEL='models/character/npc/common/sabbat_henchman/sabbat_henchman.vmdl'
local KATANA='models/weapons/vr_katana/katana.vmdl'
local MAX=4
local actors={}
local panel=nil
local helpPanel=nil
local signals={}
local signalBits={}
local pressing={}
local lastAction=-100
local serial=0
local combat=false
local pose=nil
local hover=nil
local function valid(e) return e and not e:IsNull() end
local pointer=nil
local function ray(origin,tip)
    if not origin then
        if valid(pointer)then pointer:AddEffects(32)end
        return
    end
    if not valid(pointer)then
        pointer=Entities:FindByName(nil,'fightbox_ui_ray')
        if not valid(pointer)then
            pointer=SpawnEntityFromTableSynchronous('prop_dynamic_override',{
                targetname='fightbox_ui_ray',solid=0,disableshadows=true,
                model='models/weapons/arsenal/inventory/ui_ray.vmdl',origin=origin})
        end
        if not valid(pointer)then return end
    end
    local delta=tip-origin
    local a=VectorToAngles(delta)
    pointer:SetAbsOrigin(origin)
    pointer:SetAbsAngles(a.x+90,a.y,0)
    pointer:SetAbsScale(delta:Length()/64)
    pointer:RemoveEffects(32)
end
local pending=false
local clickSequence=0
local buttons={{96,228,928,332,'Spawn'},{96,356,498,452,'Clear'},
               {526,356,928,452,'Combat'},{240,476,784,556,'Weapon'},
               {96,476,216,556,'Previous'},{808,476,928,556,'Next'},
               {96,632,498,696,'Ammo'},{526,632,928,696,'Mode'},{688,42,928,146,'Grip'}}
local classes={}
local progressDirty=true
local function class(name,on)
    on=on==true
    if classes[name]==on then return end
    classes[name]=on
    for _,p in pairs({panel,helpPanel})do
        if valid(p)then if on then p:AddCSSClasses(name)else p:RemoveCSSClasses(name)end end
    end
end
local function number(name,value,bits)
    if not valid(panel) then return end
    local old=signals[name] or 0
    if signals[name]==value then return end
    for i=0,bits-1 do
        local a=math.floor(old/2^i)%2;local b=math.floor(value/2^i)%2
        if a~=b then class(name..i,b==1) end
    end
    signals[name]=value
    signalBits[name]=bits
end
local function alive(e) return valid(e) and e:Attribute_GetIntValue('enemy_dead',0)==0 end
local function prune()
    for i=#actors,1,-1 do if not valid(actors[i]) then table.remove(actors,i) end end
end
local function refresh()
    prune();local count=0
    if not arsenal.Held()then class('WeaponHeld',false)end
    for _,e in ipairs(actors) do if alive(e) then count=count+1 end end
    number('FCount',count,3);class('Full',count>=MAX);class('CombatOn',combat)
    local profile,index=arsenal.Selected();number('WSelected',index-1,5)
    local e=arsenal.Weapon();number('WAmmo',valid(e)and e:Attribute_GetIntValue('weapon_ammo',0)or 0,8)
    number('WMode',valid(e)and e:Attribute_GetIntValue('weapon_mode',1)or 1,2)
    class('Reloading',valid(e)and e:Attribute_GetIntValue('weapon_reloading',0)==1)
    class('WeaponSelected',valid(e)and e:Attribute_GetIntValue('weapon_index',0)==index)
    number('WHint',valid(e)and e:Attribute_GetIntValue('weapon_hint',0)or 0,5)
    number('WRounds',valid(e)and e:Attribute_GetIntValue('weapon_rounds',0)or 0,8)
    number('WChamber',valid(e)and e:Attribute_GetIntValue('weapon_chamber',0)or 0,1)
    number('WGrip',arsenal.Grip(),2);number('WProgress',thisEntity:Attribute_GetIntValue('arsenal_test_'..index,0),8)
    local wheel=require('arsenal_wheel')
    number('WBank',wheel.Page(),3);number('WBanks',wheel.Pages(),3)
    class('LeftPrimary',Convars:GetBool('hlvr_left_hand_primary'))
    class('UnlimitedSupply',require('arsenal_backpack').Unlimited(profile))
    number('WReserve',math.min(999,thisEntity:Attribute_GetIntValue('weapon_ammo_observed',0)),10)
    number('WHipL',thisEntity:Attribute_GetIntValue('holster_1',0),5);number('WHipR',thisEntity:Attribute_GetIntValue('holster_2',0),5)
    if not progressDirty then return end
    progressDirty=false
    local completed=0;local data=require('weapon_data')
    for i,id in ipairs(data.order)do
        local p=data.weapons[id];local bits=thisEntity:Attribute_GetIntValue('arsenal_test_'..i,0)
        local required=p.kind=='melee'and 49 or(p.kind=='grenade'and 241 or(p.mechanics.kind=='tank'and 23 or 31))
        local ready=true
        for bit=0,7 do if math.floor(required/2^bit)%2==1 and math.floor(bits/2^bit)%2==0 then ready=false end end
        if ready then completed=completed+1 end
    end
    number('WCompleted',completed,5)
end
function ArsenalRecord(index,bit)
    local key='arsenal_test_'..index;local old=thisEntity:Attribute_GetIntValue(key,0)
    if math.floor(old/bit)%2==0 then thisEntity:Attribute_SetIntValue(key,old+bit);progressDirty=true end
end
function Precache(context)
    PrecacheModel(MODEL,context);PrecacheModel(KATANA,context)
    PrecacheModel('models/weapons/arsenal/inventory/ui_ray.vmdl',context)
    arsenal.Precache(context)
end
local function setCombat(actor)
    local scope=actor:GetPrivateScriptScope()
    if scope and scope.Activate and actor:Attribute_GetIntValue('enemy_ready',0)==0 then scope.Activate(0) end
    local fn=scope and scope[combat and 'EnemyAIEnable' or 'EnemyAIDisable']
    if fn then fn() end
end
function FightboxSpawn()
    if Time()-lastAction<.3 then return false end
    lastAction=Time();prune()
    if #actors>=MAX then
        for i,e in ipairs(actors) do
            if not alive(e) then UTIL_Remove(e);table.remove(actors,i);break end
        end
    end
    if #actors>=MAX then refresh();return false end
    local marker=Entities:FindByName(nil,'fightbox_enemy_spawn')
    if not valid(marker) then return false end
    local p=marker:GetAbsOrigin();local position=nil
    for _,delta in ipairs({Vector(0,0,0),Vector(100,0,0),Vector(-100,0,0),Vector(0,100,0)}) do
        local q=p+delta;local clear=true;local player=Entities:GetLocalPlayer()
        if valid(player) and (player:GetAbsOrigin()-q):Length()<72 then clear=false end
        for _,e in ipairs(actors) do if (e:GetAbsOrigin()-q):Length()<64 then clear=false end end
        local trace={startpos=q+Vector(0,0,1),endpos=q+Vector(0,0,1),min=Vector(-15,-15,0),max=Vector(15,15,72),mask=33636363}
        TraceHull(trace)
        if clear and not trace.startsolid and not trace.hit then position=q;break end
    end
    if not position then return false end
    serial=serial+1
    -- Runtime spawn keys are the cooked, lower-case names. In particular,
    -- defaultanim starts the prop's animation update; Hammer's DefaultAnim
    -- spelling here leaves the graph parameter set but its skeleton frozen.
    local actor=SpawnEntityFromTableSynchronous('prop_dynamic',{targetname='fightbox_enemy_'..serial,
        model=MODEL,origin=position,angles=QAngle(0,270,0),vscripts='enemy.lua',health=10000,
        solid=6,disablebonefollowers=false,use_animgraph=true,animateonserver=true,scriptedmovement=true,
        defaultanim='idle01',spawnflags='64'})
    if not valid(actor) then return false end
    actor:Attribute_SetIntValue('fightbox_enemy',1);actors[#actors+1]=actor;setCombat(actor);refresh()
    feedback.Track(actor)
    print('[FIGHTBOX] SPAWN '..actor:GetName()..' count='..#actors)
    return true
end
function FightboxClear()
    for _,actor in ipairs(actors) do if valid(actor) then UTIL_Remove(actor) end end
    actors={};feedback.ClearTransient();refresh();print('[FIGHTBOX] CLEAR')
    arsenal.ClearAmmo();require('weapon_projectiles').Clear();impacts.Clear()
end
function FightboxToggleCombat()
    combat=not combat;thisEntity:Attribute_SetIntValue('fightbox_combat',combat and 1 or 0)
    for _,actor in ipairs(actors) do if alive(actor) then setCombat(actor) end end
    refresh();print('[FIGHTBOX] COMBAT '..tostring(combat))
end
function FightboxResetWeapon()
    if arsenal.Held()then class('WeaponHeld',true);return false end
    local ok=arsenal.Spawn();class('WeaponHeld',false);return ok
end
local function stepWeapon(delta)
    if arsenal.Held()then class('WeaponHeld',true);return false end
    arsenal.Step(delta);class('WeaponHeld',false);refresh();return true
end
function FightboxPreviousWeapon()return stepWeapon(-1)end
function FightboxNextWeapon()return stepWeapon(1)end
function FightboxAmmo()return arsenal.Ammo()end
function FightboxWeaponMode()return arsenal.Mode()end
function FightboxGrip()
    if arsenal.Held()then class('WeaponHeld',true);return false end
    return arsenal.CycleGrip()
end
function FightboxStatus()
    refresh();return {count=#actors,combat=combat,actors=actors,panel=panel,limit=MAX}
end
function FightboxButtonAt(x,y)
    if not x or not y then return nil end
    for i,b in ipairs(buttons) do if x>=b[1] and y>=b[2] and x<=b[3] and y<=b[4] then return i end end
end
function FightboxClick(index)
    local actions={FightboxSpawn,FightboxClear,FightboxToggleCombat,FightboxResetWeapon,
        FightboxPreviousWeapon,FightboxNextWeapon,FightboxAmmo,FightboxWeaponMode,FightboxGrip}
    if actions[index] then return actions[index]() end
end
function FightboxPointerAck()
    pending=false;class('ClickReady',false)
end
function FightboxPointerClick(downX,downY,upX,upY)
    if pending or not valid(panel) then return false end
    for _,v in ipairs({downX,downY,upX,upY}) do
        if type(v)~='number' or v~=v or v<0 or v>1024 then return false end
    end
    number('FDownX',math.floor(downX)+32,11);number('FDownY',math.floor(downY)+32,11)
    number('FUpX',math.floor(upX)+32,11);number('FUpY',math.floor(upY)+32,11)
    clickSequence=(clickSequence+1)%256;number('FSequence',clickSequence,8)
    pending=true;class('ClickReady',true);return true
end
local function think()
    feedback.Tick()
    arsenal.Tick()
    if not valid(panel) then
        panel=Entities:FindByName(nil,'fightbox_ui')
        if not valid(panel) then return .1 end
        pose=geometry.New(panel:GetAbsOrigin(),180,1024/48);signals={};signalBits={};classes={};progressDirty=true;panel:AcceptUserInput()
        refresh();print('[FIGHTBOX] UI_READY')
    end
    if not valid(helpPanel)then
        helpPanel=Entities:FindByName(nil,'fightbox_weapon_help')
        if valid(helpPanel)then
            for name,on in pairs(classes)do if on then helpPanel:AddCSSClasses(name)end end
            for prefix,value in pairs(signals)do
                for i=0,(signalBits[prefix]or 0)-1 do
                    if math.floor(value/2^i)%2==1 then helpPanel:AddCSSClasses(prefix..i)else helpPanel:RemoveCSSClasses(prefix..i)end
                end
            end
        end
    end
    refresh()
    local player=Entities:GetLocalPlayer();local hmd=valid(player) and player:GetHMDAvatar()
    if not valid(hmd) then
        ray();panel:AcceptUserInput();class('PointerVisible',false);vrInput.Reset();pressing={}
        if hover then class('Hover'..buttons[hover][5],false);hover=nil end
        return .05
    end
    panel:IgnoreUserInput();local active=false;local chosen=nil
    local start,finish
    for _,id in ipairs({1,0}) do
        local hand=hmd:GetVRHand(id)
        if valid(hand) and not arsenal.HandOccupied(hand)then
            local down,first,_,_,pressed,released=vrInput.Read(player,hand,id)
            local attachment=hand:ScriptLookupAttachment('vr_hand_origin')
            local origin=attachment and attachment>0 and hand:GetAttachmentOrigin(attachment) or hand:GetAbsOrigin()
            local direction=attachment and attachment>0 and hand:GetAttachmentForward(attachment) or hand:GetForwardVector()
            local x,y,distance=pose:Hit(origin,direction);local button=FightboxButtonAt(x,y)
            if distance and not chosen and (not active or button)then
                number('FX',x,11);number('FY',y,11);chosen=button;active=true
                start=origin+direction*math.min(1.5,distance*.25)
                finish=origin+direction*distance
            end
            if first then pressing[id]=nil
            elseif pressed then pressing[id]=button and {button,x,y} or nil
            elseif released then
                local press=pressing[id]
                if button and press and press[1]==button then FightboxPointerClick(press[2],press[3],x,y) end
                pressing[id]=nil
            end
        else vrInput.Forget(id);pressing[id]=nil end
    end
    if hover~=chosen then
        if hover then class('Hover'..buttons[hover][5],false) end
        hover=chosen;if hover then class('Hover'..buttons[hover][5],true) end
    end
    ray(start,finish)
    class('PointerVisible',active)
    return .016
end
function Activate(activationType)
    pointer=Entities:FindByName(nil,'fightbox_ui_ray');ray();feedback.ClearTransient()
    -- Match the button-operated gravity gloves already used in Asylum.
    -- This is a session convar, so a fresh game otherwise restores gesture mode.
    Convars:SetInt('vr_gg_gesture_pull',0)
    Convars:SetInt('sv_cheats',1)
    thisEntity:SetContextThink('ArenaInvulnerability',function()
        local p=Entities:GetLocalPlayer();if not valid(p)then return .1 end
        SendToServerConsole('god 1');return nil
    end,.2)
    -- Compiled static props have no separate trace handles. These two
    -- volumes follow the bench dimensions and the Hammer desk placement.
    -- Exclude the floor underneath both and use the actual contact point.
    impacts.Reset()
    local marker=Entities:FindByName(nil,'fightbox_weapon_spawn')
    if valid(marker)then impacts.Region('metal',marker:GetAbsOrigin()-Vector(0,0,24),Vector(32.1,64.1,18.95))end
    impacts.Region('wood',Vector(320,192,18),Vector(21.5,49,17.95))
    arsenal.Init(thisEntity,activationType,true)
    actors={};serial=0;combat=thisEntity:Attribute_GetIntValue('fightbox_combat',0)==1
    for _,e in ipairs(Entities:FindAllByClassname('prop_dynamic')) do
        if e:Attribute_GetIntValue('fightbox_enemy',0)==1 then
            actors[#actors+1]=e
            serial=math.max(serial,tonumber(e:GetName():match('fightbox_enemy_(%d+)$'))or 0)
            feedback.Track(e)
        end
    end
    panel=nil;pending=false;vrInput.Reset();pressing={};thisEntity:SetContextThink('FightboxUI',think,.1)
end
