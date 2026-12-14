local catalog=require('weapon_data')
local ballistics=require('weapon_ballistics')
local targets=require('weapon_targets')
local projectiles=require('weapon_projectiles')
local sweep=require('melee_sweep')
local input=require('npc_dialog_vr_input')
local mechanics=require('weapon_mechanics')
local componentFactory=require('weapon_parts')
local effects=require('weapon_effects')
local impacts=require('weapon_impacts')
local hands=require('weapon_hands')
local backpack=require('arsenal_backpack')
local opticFactory=require('weapon_optics')
local profile,magazine=nil,nil
local components=nil
local optic=nil
local guide=nil
local playerCollision=nil
local held,owner,hand,handId=false,nil,nil,nil
local previousDown=false
local detector=sweep.New({radius=.8})
local strikes={}
local ownerPosition=nil
local flame=nil
local lastEmpty=-10
local lastFire=-10
local reader=nil
local torch=nil
local heatHits={}
local supported=false
local lastEject,lastRelease=false,false
local function valid(e)return e and not e:IsNull()end
local function attr(k,v)
    local key='weapon_'..k
    local old=thisEntity:Attribute_GetIntValue(key,0)
    if v==nil then return old end
    if old~=v then thisEntity:Attribute_SetIntValue(key,v)end
    return v
end
local function sound(event)
    local name=profile and profile.sounds[event];if name then EmitSoundOn(name,thisEntity)end
end
local function attachment(name)
    local i=thisEntity:ScriptLookupAttachment(name)
    if i and i>0 then return thisEntity:GetAttachmentOrigin(i),thisEntity:GetAttachmentForward(i)end
    return thisEntity:GetAbsOrigin(),thisEntity:GetForwardVector()
end
local function particle(path,position,finish)
    -- The visual is parented to the glove. Render point effects in world
    -- space so the parent transform is not applied again by the client.
    local p=ParticleManager:CreateParticle(path,PATTACH_CUSTOMORIGIN,thisEntity)
    ParticleManager:SetParticleControl(p,0,position)
    if finish then ParticleManager:SetParticleControl(p,1,finish)end
    ParticleManager:ReleaseParticleIndex(p)
end
-- Three overlapping, independently animated spans share one occlusion
-- trace. The near end stays narrow and the outer cloud lifts and disperses.
local spans={
    {'arena_flare_core',0,.23},
    {'arena_flare',.14,.61},
    {'arena_flare_cloud',.46,1}
}
local function stopFlame()
    if not flame or not flame.playing then return end
    for _,pair in ipairs(flame)do
        if valid(pair.emitter)then DoEntFireByInstanceHandle(pair.emitter,'Stop','',0,nil,nil)end
    end
    flame.playing=false
end
local function updateFlame()
    local start,dir=attachment('muzzle')
    local t={startpos=start,endpos=start+dir*profile.reach,ignore=thisEntity,mask=33636363}
    TraceLine(t)
    if t.startsolid then stopFlame();return end
    local delta=(t.hit and t.pos or t.endpos)-start
    local width=math.min(1,delta:Length()/80)
    local key='fightbox_flare_'..thisEntity:GetEntityIndex()
    flame=flame or {}
    for j,def in ipairs(spans)do
        local from=start+delta*def[2]
        local scale=(j-1)*width
        local wave=Vector(0,0,math.sin(Time()*14+j)*.8+.65)*scale
        local to=start+delta*def[3]+wave
        local pair=flame[j]
        if not pair then
            local tag=key..'_'..j
            local tip=SpawnEntityFromTableSynchronous('info_target',{targetname=tag..'_end',origin=to,spawnflags='1'})
            if not valid(tip)then stopFlame();return end
            local emitter=SpawnEntityFromTableSynchronous('info_particle_system',{
                targetname=tag,origin=from,start_active=0,effect_name='particles/vtmbvr/'..def[1]..'.vpcf',
                cpoint1=tip:GetName()})
            if not valid(emitter)then UTIL_Remove(tip);stopFlame();return end
            pair={tip=tip,emitter=emitter};flame[j]=pair
        end
        if valid(pair.emitter)and valid(pair.tip)then
            pair.tip:SetAbsOrigin(to);pair.emitter:SetAbsOrigin(from)
            if not flame.playing then DoEntFireByInstanceHandle(pair.emitter,'Start','',0,nil,nil)end
        end
    end
    flame.playing=true
end
function WeaponCleanup()
    stopFlame()
    if flame then
        for _,pair in ipairs(flame)do
            if valid(pair.emitter)then UTIL_Remove(pair.emitter)end
            if valid(pair.tip)then UTIL_Remove(pair.tip)end
        end
        flame=nil
    end
    if playerCollision then playerCollision:Cleanup();playerCollision=nil end
    if components then components:Cleanup();components=nil end
    if optic then optic:Cleanup();optic=nil end
    if guide then guide:Cleanup();guide=nil end
    if torch then ParticleManager:DestroyParticle(torch,false);ParticleManager:ReleaseParticleIndex(torch);torch=nil end
end
local function host()return Entities:FindByName(nil,'fightbox_controller')or thisEntity end
local function record(bit)
    local controller=host();local scope=valid(controller)and controller:GetPrivateScriptScope()
    if scope and scope.ArsenalRecord then scope.ArsenalRecord(profile.index,bit)end
end
local function persist()
    if not magazine then return end
    for key,value in pairs(magazine:Snapshot())do attr('m_'..key,math.floor(value+.5))end
    attr('mechanics_version',2);attr('ammo',magazine.ammo);attr('rounds',magazine.rounds);attr('chamber',magazine.chamber)
    attr('mode',magazine.mode);attr('hint',magazine:Hint());attr('reloading',(magazine.open==1 or magazine.interacting)and 1 or 0)
    attr('armed',magazine.spoonReleased);attr('fuse',math.max(0,magazine.fuseMs));attr('supported',supported and 1 or 0)
end
local function configureAmmo(e,kind,quantity,capacity)
    e:Attribute_SetIntValue('weapon_ammo_type',profile.ammoIndex)
    e:Attribute_SetIntValue('weapon_ammo_quantity',quantity)
    e:Attribute_SetIntValue('weapon_ammo_capacity',capacity)
    e:Attribute_SetIntValue('weapon_ammo_kind',kind)
    e:Attribute_SetIntValue('weapon_ammo_caliber',profile.mechanics.caliberId or 0)
    e:Attribute_SetIntValue('weapon_ammo_insert_ready',0)
    if kind==1 or kind==4 then e:Attribute_SetIntValue('weapon_ammo_reinsert_ready',0)end
    e:Attribute_SetIntValue('melee_weapon',1)
end
local function liveRound(position,direction)
    local model=profile.mechanics.looseRoundModel or profile.ammoModel
    if not model then return end
    local e=SpawnEntityFromTableSynchronous('prop_physics',{model=model,origin=position,angles=QAngle(0,0,0),
        vscripts='arsenal_ammo.lua',physdamagescale=0,carrytype_override='CARRY_TYPE_1H_RIGID',candepositinitemholder=true})
    if valid(e)then configureAmmo(e,2,1,1);e:ApplyAbsVelocityImpulse(direction*45+Vector(0,0,25))end
end
function WeaponConfigure(identifier,snapshot)
    if optic then optic:Cleanup();optic=nil end
    if components and components.Cleanup then components:Cleanup()end
    if guide then guide:Cleanup();guide=nil end
    profile=catalog.weapons[identifier];assert(profile,'Unknown weapon '..tostring(identifier))
    if not snapshot and attr('mechanics_version')==2 and attr('index')==profile.index then
        snapshot={};for _,key in ipairs(mechanics.fields)do snapshot[key]=attr('m_'..key)end
    end
    attr('index',profile.index);magazine=mechanics.New(profile,snapshot)
    attr('shots',magazine.shots)
    if thisEntity:GetName()==''then thisEntity:SetEntityName('arsenal_weapon_'..thisEntity:GetEntityIndex())end
    components=componentFactory.New(thisEntity,profile,magazine,{full=WeaponOperate,closed=WeaponClose,
        begin=function()end,stop=function()end})
    optic=opticFactory.New(thisEntity,profile)
    guide=require('weapon_guide').New(thisEntity,profile,components,magazine)
    strikes={}
    for i=1,profile.strikeCount or 0 do
        local attachment=thisEntity:ScriptLookupAttachment('strike_'..i)
        if attachment and attachment>0 then strikes[#strikes+1]=attachment end
    end
    attr('held',0);persist()
    thisEntity:Attribute_SetIntValue('melee_weapon',1) -- reject untrusted physics impact duplicates
    -- These are hand-controlled training props, not simulated heavy lifting.
    -- Large original meshes otherwise develop excessive grip lag/torque.
    if thisEntity:GetClassname()=='prop_physics'then
        hands.SetPhysicsMass(thisEntity,profile.twoHand and .28 or .18)
    end
    if thisEntity:GetClassname()=='prop_physics'then playerCollision=playerCollision or hands.IgnorePlayerCollision(thisEntity)end
    return true
end
function WeaponPickedUp()
    if require('arsenal_native').WorldPickedUp(thisEntity,WeaponGetSnapshot())then return end
    if held then return end
    held=true;owner=Entities:GetLocalPlayer();hand=nil;handId=nil;ownerPosition=nil;previousDown=true
    detector:Reset();if magazine then magazine:Release()end
    reader=input.New and input.New() or nil;attr('held',1)
    if thisEntity:GetClassname()=='prop_physics'then playerCollision=playerCollision or hands.IgnorePlayerCollision(thisEntity)end
    lastEject,lastRelease=true,true
    if profile then sound('pickup')end
    record(1)
end
function WeaponDropped()
    if not held then return end
    held=false;attr('held',0)
    thisEntity:SetContextThink('ConfirmWeaponDrop',function()
        local remaining,id=hands.HandFor(thisEntity)
        if valid(remaining)then held=true;hand=remaining;handId=id;attr('held',1);return nil end
        WeaponFinishDrop();return nil
    end,.035)
end
function WeaponFinishDrop()
    if profile and profile.kind=='grenade'and magazine and
        require('weapon_holsters').StashWrist(thisEntity,profile,magazine:Snapshot(),handId)then return end
    if playerCollision then playerCollision:Cleanup();playerCollision=nil end
    if magazine and magazine:LetGo(Time())then
        if components then components:Detach('spoon',function(e)
            e:Attribute_SetIntValue('melee_weapon',1);e:ApplyAbsVelocityImpulse(Vector(30,0,55))
            DoEntFireByInstanceHandle(e,'RunScriptFile','weapon_debris',0,nil,nil)
            DoEntFireByInstanceHandle(e,'CallScriptFunction','Activate',0,nil,nil)
        end)end
        sound('fire')
    end
    held=false;hand=nil;handId=nil;ownerPosition=nil;detector:Reset()
    if magazine then magazine:Release()end
    attr('held',0)
    stopFlame()
    record(32);persist()
    return require('weapon_holsters').TryStore(thisEntity,profile,magazine:Snapshot())
end
local function resolveHand()
    local actual,id=hands.HandFor(thisEntity)
    if valid(actual)then handId=id;return actual end
    local hmd=valid(owner) and owner:GetHMDAvatar()
    if not valid(hmd)then return nil end
    local grip=attachment('hand_attachment');local best=nil;local distance=14
    for id=0,1 do
        local h=hmd:GetVRHand(id)
        if valid(h)then
            local d=(h:GetAbsOrigin()-grip):Length()
            if d<distance then distance=d;best=h;handId=id end
        end
    end
    return best
end
function WeaponReload(ammo)
    if not profile or profile.kind~='gun' or not valid(ammo)then return false end
    local kind=ammo:Attribute_GetIntValue('weapon_ammo_kind',0)
    local wanted=profile.mechanics.ammoKind
    local expected=({magazine=1,round=2,bolt=3,tank=4})[wanted]
    if kind~=expected then return false end
    local compatible=ammo:Attribute_GetIntValue('weapon_ammo_type',0)==profile.ammoIndex or
        (kind==2 and ammo:Attribute_GetIntValue('weapon_ammo_caliber',0)==profile.mechanics.caliberId)
    local quantity=ammo:Attribute_GetIntValue('weapon_ammo_quantity',0)
    if not compatible or quantity<0 or ammo:Attribute_GetIntValue('weapon_ammo_held',0)==0 then return false end
    local socket,direction=components:Socket()
    local display=backpack.Display(ammo)
    local i=display:ScriptLookupAttachment('ammo_tip');local j=display:ScriptLookupAttachment('ammo_base')
    local tip=i and i>0 and display:GetAttachmentOrigin(i)or display:GetAbsOrigin()
    local delta=tip-socket
    -- A newly detached part first snaps from its animated bone into the
    -- physics-hand mount. Only arm reinsertion after that pickup has settled;
    -- its temporary spawn position must not count as moving away from the well.
    if ammo:Attribute_GetIntValue('weapon_ammo_insert_ready',0)==0 then return false end
    -- Use a short reach from the *visible* object. PS VR2 keeps native
    -- small props palm-centred and their axes can face either direction.
    -- Accept a close contact with the marked socket, never loose world items.
    local near=math.min(delta:Length(),(display:GetAbsOrigin()-socket):Length())
    if kind==1 then near=delta:Length()end
    if (kind==1 or kind==4)and ammo:Attribute_GetIntValue('weapon_ammo_reinsert_ready',1)==0 then
        -- Use the same geometry for exit and entry, with a wider exit
        -- boundary. A freshly detached item cannot return in this frame.
        if near>3.75 then ammo:Attribute_SetIntValue('weapon_ammo_reinsert_ready',1)end
        return false
    end
    if kind==1 then
        if near>2.1 then return false end
    elseif kind==2 then
        if near>3 then return false end
    elseif kind==3 then
        if near>3.1 then return false end
    elseif delta:Length()>2.5 then return false end
    if kind==4 and i and i>0 and j and j>0 and
        (tip-display:GetAttachmentOrigin(j)):Normalized():Dot(direction)<.25 then return false end
    if kind==2 and magazine.kind=='revolver'and magazine.open==1 and magazine.spent>0 and quantity>0 then
        WeaponOperate('ejector')
    end
    local accepted,inserted=magazine:Insert(quantity)
    if not inserted then return false end
    -- A locked control is already at the last animation frame. Reset its
    -- travel on a new insert, without granting a cycle or a ready state.
    if kind==1 and accepted>0 and magazine.open==1 then
        magazine.open=0;magazine.needsCycle=1;components:Animate('slide',0,.04)
    end
    ammo:Attribute_SetIntValue('weapon_ammo_quantity',quantity-accepted)
    if backpack.Native(ammo)then
        if quantity>accepted then backpack.Remainder(profile,kind,quantity-accepted,ammo:GetAbsOrigin())end
        hands.ConsumeAmmo(ammo)
    elseif kind==1 or kind==4 or quantity==accepted then hands.ConsumeAmmo(ammo)end
    components:Inserted();EmitSoundOn('Pistol.ClipInsert',thisEntity);record(4);persist();return true
end
function WeaponOperate(role)
    if not magazine or not components then return false end
    if role=='magazine'or role=='tank'then
        local ok,quantity=magazine:RemoveMagazine();if not ok then return false end
        components:Detach(role,function(e)configureAmmo(e,role=='tank'and 4 or 1,quantity,role=='tank'and profile.capacity or profile.capacity-1)end)
        EmitSoundOn('Pistol.ClipRelease',thisEntity)
    elseif role=='pin'then
        if not magazine:PullPin()then return false end
        components:Detach('pin',function(e)
            e:Attribute_SetIntValue('weapon_pin_item',1);e:Attribute_SetIntValue('weapon_ammo_quantity',1)
            e:Attribute_SetIntValue('weapon_ammo_insert_ready',0)
            e:Attribute_SetIntValue('weapon_pin_reinsert_ready',0)
        end);sound('arm');record(64)
    elseif role=='ejector'then
        local ok,count=magazine:EjectCases();if not ok then return false end
        local point,direction=components:Socket()
        for _=1,count do effects.Case(thisEntity,point,direction*-1)end
    else
        local live=magazine.chamber;local ok,count=magazine:PullBack();if not ok then return false end
        local point,direction=components:Socket()
        if(count or 0)>0 then
            if live>0 then liveRound(point,thisEntity:GetRightVector())else effects.Case(thisEntity,point,thisEntity:GetRightVector())end
        end
        EmitSoundOn('AlyxPistol.Slideback',thisEntity);record(8)
    end
    persist();return true
end
function WeaponClose(role)
    if role=='slide'or role=='bolt'or role=='pump'or role=='cylinder'or role=='cocking'or role=='hinge'then
        magazine:Close();EmitSoundOn('Pistol.CloseSlide',thisEntity);persist()
    end
end
function WeaponGetSnapshot()return magazine and magazine:Snapshot()end
function WeaponPort()return components:Socket()end
function WeaponMode()
    if not magazine or profile.kind~='gun' or not profile.secondary or #profile.secondary==0 then return false end
    magazine.mode=3-magazine.mode;attr('mode',magazine.mode);sound('pickup');return true
end
local function haptic()
    if valid(hand) and hand.FireHapticPulse then pcall(hand.FireHapticPulse,hand,1)end
end
local function shot()
    local position,direction=attachment('muzzle')
    local flashOrigin=position
    local grip=attachment('hand_attachment')
    -- A barrel pushed into a wall must not start its trace beyond that wall.
    local obstruction={startpos=grip,endpos=position,ignore=thisEntity,mask=33636363};TraceLine(obstruction)
    local blocker=obstruction.enthit
    local handBlocker=valid(blocker)and(blocker==owner or blocker:GetClassname()=='hl_prop_vr_hand'
        or blocker:GetClassname()=='hlvr_hand_item_holder')
    if obstruction.hit and not handBlocker and not targets.Alive(blocker)then position=obstruction.pos end
    if profile.mechanism=='bolt'then
        projectiles.Bolt(host(),thisEntity,owner,position,direction,profile)
    else
        local pellets=profile.mechanism=='flame'and 5 or profile.pellets
        local damage=profile.damage/pellets
        local reach=profile.reach
        local spread=profile.mechanism=='flame'and 10 or profile.spread
        if supported then spread=spread*.55 end
        if magazine.mode==2 and profile.secondary[1] and profile.secondary[1].type=='Zoom_Out_Loop'then spread=spread*.25 end
        local batch=profile.mechanism~='flame'and impacts.Begin(profile)
        for i=1,pellets do
            local aim=ballistics.Spread(direction,spread,i,pellets)
            local hit=targets.Trace(position,position+aim*reach,thisEntity,profile.mechanism=='flame' and 3 or 0)
            if hit.entity then targets.Damage(thisEntity,owner,hit.entity,damage,profile.damageType,hit.position,aim*damage)end
            if batch then
                particle('particles/tracer_fx/pistol_tracer.vpcf',position,hit.position)
                impacts.Draw(batch,hit,thisEntity)
            end
        end
        if profile.mechanism=='flame'then
            updateFlame()
        else
            local fx=ParticleManager:CreateParticle('particles/weapon_fx/muzzleflash_pistol_small.vpcf',PATTACH_POINT_FOLLOW,thisEntity)
            ParticleManager:SetParticleControlEnt(fx,0,thisEntity,PATTACH_POINT_FOLLOW,'muzzle',flashOrigin,true)
            ParticleManager:ReleaseParticleIndex(fx)
        end
    end
    if magazine.kind=='magazine'then effects.Case(thisEntity,position-direction*4,thisEntity:GetRightVector())end
    components:Shot();lastFire=Time();attr('shots',attr('shots')+1);persist();record(2);sound('fire');haptic()
end
function WeaponTrigger(down)
    if not profile or profile.kind~='gun'then return false end
    local fire,reason=magazine:Trigger(down,Time(),held)
    if fire then shot()
    elseif reason=='empty'and Time()-lastEmpty>.4 then sound('empty');lastEmpty=Time()end
    return fire
end
function WeaponArm()
    if not profile or profile.kind~='grenade'then return false end
    return WeaponOperate('pin')
end
local function explode()
    local p=thisEntity:GetAbsOrigin()
    for _,row in ipairs(targets.All())do
        local center=row.entity:GetAbsOrigin()+Vector(0,0,36);local distance=(center-p):Length()
        if distance<180 then
            local trace={startpos=p,endpos=center,ignore=thisEntity,mask=33636363};TraceLine(trace)
            if not trace.hit or trace.enthit==row.entity or targets.Alive(trace.enthit)then
                targets.Damage(thisEntity,owner,row.entity,120*(1-distance/180),64,p,ballistics.Unit(center-p)*250)
            end
        end
    end
    if attr('hits')>0 then record(16)end
    record(128);particle('particles/entity/env_explosion/explosion_grenade.vpcf',p);sound('explode');WeaponCleanup();UTIL_Remove(thisEntity)
end
local function melee()
    local points={}
    for _,i in ipairs(strikes)do points[#points+1]=thisEntity:GetAttachmentOrigin(i)end
    if #points==0 then local base=attachment('blade_base');local tip=attachment('blade_tip');points=sweep.Points(base,tip)end
    for _,hit in ipairs(detector:Step(points,Time(),held,held and targets.All()or{},targets.Contact,thisEntity))do
        local damage=hit.damage*profile.damage/24
        targets.Damage(thisEntity,owner,hit.target,damage,profile.damageType,hit.position,hit.velocity*.25);haptic();sound('fire')
    end
end
function WeaponStatus()
    return {id=profile and profile.id,held=held,ammo=magazine and magazine.ammo,mode=magazine and magazine.mode,
        reloading=magazine and(magazine.open==1 or magazine.interacting),shots=attr('shots'),hits=attr('hits'),hand=handId,
        armed=magazine and magazine.spoonReleased==1,mechanics=magazine and magazine:Snapshot(),hint=magazine and magazine:Hint()}
end
function WeaponThink()
    if attr('native_owner')>0 then require('arsenal_native').Follow(thisEntity)end
    if not profile or not magazine or not components then
        local index=attr('index');local id=catalog.order[index]
        if not id then
            local model=thisEntity:GetModelName():gsub('_c$','')
            for key,p in pairs(catalog.weapons)do
                for _,candidate in ipairs(p.gripModels or{p.model})do if candidate==model then id=key;break end end
                if id then break end
            end
        end
        if id then WeaponConfigure(id)else return .1 end
    end
    if magazine:Tick(Time())then explode();return nil end
    components:Tick()
    if guide then guide:Tick(held)end
    if optic then optic:Tick(owner,held,magazine.mode)end
    if flame and flame.playing then
        if not held or Time()-lastFire>profile.interval+.08 then stopFlame()else updateFlame()end
    end
    if profile.id=='torch'then
        if not torch then torch=ParticleManager:CreateParticle('particles/fire_01/env_fire_tiny.vpcf',0,thisEntity)end
        local tip=attachment('blade_tip')
        ParticleManager:SetParticleControl(torch,0,tip)
        if held then
            -- The burning basket is a small heat volume, not the whole shaft.
            -- Unlike a cold blade it can burn while held against a target.
            local center=tip-thisEntity:GetUpVector()*3
            local hit=targets.Trace(center,tip,thisEntity,3.5)
            if hit.entity and Time()-(heatHits[hit.entity]or -10)>.5 then
                targets.Damage(thisEntity,owner,hit.entity,8,8,hit.position,Vector(0,0,0))
                heatHits[hit.entity]=Time()
            end
        end
    end
    if held and not valid(owner)then WeaponDropped()end
    if held then
        local p=owner:GetAbsOrigin()
        if ownerPosition and (p-ownerPosition):Length()>16 then detector:Reset()end
        ownerPosition=p
        local actual,id=hands.HandFor(thisEntity)
        if valid(actual)and actual~=hand then
            hand=actual;handId=id;reader=input.New();magazine:Release()
            if playerCollision then playerCollision:Refresh()end
            detector:Reset();ownerPosition=nil;previousDown=true;lastEject,lastRelease=true,true
        elseif not valid(hand)then hand=resolveHand()end
        if valid(hand)then
            local down=reader and reader.Read(owner,hand,handId) or input.Read(owner,hand,handId)
            -- A physical table prop in the support hand has no inventory
            -- slot. Only the equipped model can process controller actions.
            if profile.kind=='gun'and (not profile.nativeModel or attr('native_owner')>0)then WeaponTrigger(down)
            end
            if flame and not down then stopFlame()end
            previousDown=down
            local eject=hands.Button(hand,10);local release=hands.Button(hand,11)
            if not components.active then
                -- Controller profiles can report either action, or both for
                -- the same press. Treat the two as a single edge here.
                if magazine.kind=='revolver'then
                    if (eject or release)and not(lastEject or lastRelease)then
                        if magazine.open==1 then WeaponClose('cylinder')
                        else WeaponOperate('cylinder')end
                        components:Animate('cylinder',magazine.open,.08)
                    end
                elseif (eject or release)and not(lastEject or lastRelease)then
                    if magazine.kind=='magazine'and magazine.attached==1 and magazine.rounds>0 and
                        (magazine.open==1 or magazine.needsCycle==1)then
                        components:Animate('slide',0,.03);WeaponClose('slide')
                    elseif magazine.kind=='tank'or magazine.kind=='magazine'then
                        WeaponOperate(magazine.kind)
                    end
                end
            end
            lastEject,lastRelease=eject,release
        end
    end
    supported=false
    if held and valid(hand)and profile.mechanics.support then
        local avatar=owner:GetHMDAvatar();local other=valid(avatar)and avatar:GetVRHand(1-handId)
        local point=attachment('support_grip')
        local carried=hands.Held(1-handId)
        supported=valid(other)and(other:GetAbsOrigin()-point):Length()<6 and
            (carried==thisEntity or(not carried and(hands.Button(other,3)or hands.Button(other,4))))
    end
    if attr('hits')>0 then record(16)end
    if profile.kind=='melee'then melee()
    elseif profile.kind=='gun'then
        if held and handId~=nil then
            local offered=hands.Held(1-handId)
            if valid(offered)and offered:Attribute_GetIntValue('weapon_ammo_kind',0)>0 then
                WeaponReload(offered)
            end
        end
    end
    if profile.kind=='grenade'and magazine.pinPresent==0 and magazine.spoonReleased==0 then
        local i=thisEntity:ScriptLookupAttachment('pin_socket');local point=i and i>0 and thisEntity:GetAttachmentOrigin(i)or thisEntity:GetAbsOrigin()
        for _,pin in ipairs(Entities:FindAllByClassnameWithin('prop_physics',point,12))do
            if pin:Attribute_GetIntValue('weapon_pin_item',0)==1 and pin:Attribute_GetIntValue('weapon_ammo_held',0)==1 and
                pin:Attribute_GetIntValue('weapon_ammo_insert_ready',0)==1 then
                local distance=(pin:GetAbsOrigin()-point):Length()
                -- A freshly pulled pin must leave the socket and then return.
                -- Otherwise its held grip offset could instantly make it safe
                -- again while the user was only finishing the pull gesture.
                if distance>2.5 then pin:Attribute_SetIntValue('weapon_pin_reinsert_ready',1)end
                if distance<1.25 and pin:Attribute_GetIntValue('weapon_pin_reinsert_ready',0)==1 and magazine:InsertPin()then
                    hands.ConsumeAmmo(pin);components:Build();break
                end
            end
        end
    end
    persist()
    return held and .016 or .05
end
function Activate()
    -- Lua closures/upvalues are not restored like the native entity attributes.
    -- Rebuild the state and native-part callbacks from those attributes.
    profile=nil;magazine=nil;components=nil;optic=nil;guide=nil;playerCollision=nil;owner=nil;hand=nil;handId=nil;strikes={}
    flame=nil;torch=nil;supported=false
    if thisEntity:GetClassname()~='item_hlvr_weapon_generic_pistol'then
        thisEntity:RedirectOutput('OnPlayerPickup','WeaponPickedUp',thisEntity)
        thisEntity:RedirectOutput('OnAttachedToHand','WeaponPickedUp',thisEntity)
        thisEntity:RedirectOutput('OnPhysGunDrop','WeaponDropped',thisEntity)
        thisEntity:RedirectOutput('OnDetachedFromHand','WeaponDropped',thisEntity)
    end
    held=false
    -- Save/restore can revive the scheduled closure separately from its local
    -- upvalues. Resolve the current entity function at execution time.
    thisEntity:SetContextThink('ArsenalWeapon',function()
        return thisEntity:GetPrivateScriptScope().WeaponThink()
    end,.05)
end
