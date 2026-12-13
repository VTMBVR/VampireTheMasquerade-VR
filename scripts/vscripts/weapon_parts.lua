-- Animated mechanisms follow the tracked off hand in receiver space.
-- The host owns ammunition/state; this module owns only entities and motion.
local M={}
local hands=require('weapon_hands')
local motion=require('weapon_part_motion')
local function valid(e)return e and not e:IsNull()end
local function vec(p)return Vector(p[1],p[2],p[3])end
local function modelSpace(p)return Vector(-p[2],p[1],p[3])end -- SMD importer rotates Z by90
local function tracked(role)
    return role=='slide'or role=='cylinder'or role=='pump'or role=='hinge'
end
local function fire(e,input,value)
    if valid(e)then DoEntFireByInstanceHandle(e,input,tostring(value or ''),0,nil,nil)end
end
function M.New(host,profile,state,callbacks)
    local self={parts={},host=host,profile=profile,state=state,dead=false,pickupBlocked=false,previousUse={},pressUntil={}}
    local definitions={};for i,p in ipairs(profile.mechanics.parts)do definitions[p.role]=p;p.index=i end
    local prefix=host:GetName()..'_mechanic_'
    local function visible(p)
        if p.role=='magazine'or p.role=='tank'then return state.attached==1 end
        if p.role=='pin'then return state.pinPresent==1 end
        if p.role=='spoon'then return state.spoonReleased==0 end
        if p.role=='loaded_bolt'then return state.chamber==1 end
        return true
    end
    local function begin(role)
        local p=self.parts[role];if not p then return end
        p.active=true;self.active=p;host:Attribute_SetIntValue('weapon_part_busy',1)
        host:Attribute_SetIntValue('weapon_part_progress',math.floor(p.entity:GetCycle()*1000+.5))
        host:Attribute_SetIntValue('weapon_part_active',p.definition.index)
        fire(p.entity,'DisableReturnToCompletion')
        if callbacks.begin then callbacks.begin(role)end
    end
    local function endpoint(p,cycle)
        local role=p.definition.role
        if cycle>=.98 and not p.fullReached then
            p.fullReached=true
            callbacks.full(role)
        elseif cycle<=.02 and p.fullReached then
            p.fullReached=false
            callbacks.closed(role)
        end
    end
    local function stop(role)
        local p=self.parts[role];if p then p.active=false end
        if self.active==p then self.active=nil end
        if p and valid(p.entity)then
            -- The animation can trail a quick release by one server frame.
            -- A completed pump stroke returns on release. A short drag
            -- returns to its last confirmed end without advancing the state.
            local spring=p.definition['return']or(role=='pump'and p.fullReached and p.pulled)
            local target=not spring and p.fullReached and 1 or 0
            p.requested=target;p.pulled=nil
            fire(p.entity,'SetCompletionValue',target)
            if p.definition['return']then fire(p.entity,'EnableReturnToCompletion')end
            host:Attribute_SetIntValue('weapon_part_progress',target*1000)
            endpoint(p,target)
        end
        local busy=false;for _,part in pairs(self.parts)do if part.active then busy=true end end
        host:Attribute_SetIntValue('weapon_part_busy',busy and 1 or 0)
        if not busy then host:Attribute_SetIntValue('weapon_part_active',0)end
        if callbacks.stop then callbacks.stop(role)end
    end
    local function spawn(def)
        local name=prefix..def.role
        local e=Entities:FindByName(nil,name)
        local visual=def.visualOnly
        if not valid(e)then
            e=SpawnEntityFromTableSynchronous('prop_animinteractable',{
                targetname=name,model=def.model,origin=host:GetAbsOrigin(),angles=host:GetAngles(),
                solid=0,interactionbonename='interact',initialcompletionamount=0,
                animationduration=.12,returntocompletionstyle=4,returntocompletion=def['return'],
                returntocompletionamount=0,ignorehandrotation=true,ignorehandposition=true,allowgravitygunpull=false,
                addtospatialpartition=true,targetcompletionvaluea=1,targetcompletionvalueb=0,
                updatechildmodels=false})
            if not valid(e)then return nil end
        end
        e:SetParent(host,'');e:SetLocalOrigin(modelSpace(def.pivot));e:SetLocalAngles(0,0,0)
        if e.SetOwner then e:SetOwner(host)end
        hands.SetPhysicsMass(e,.025)
        e:Attribute_SetIntValue('weapon_part_owner',host:GetEntityIndex())
        local p={entity=e,definition=def,last=0,active=false,programmaticUntil=Time()+.15};self.parts[def.role]=p
        p.playerCollision=hands.IgnorePlayerCollision(e)
        -- A magazine/slide lives inside the receiver hull. Its kinematic hull
        -- must not push the carried weapon (or another attached part) away.
        p.collisionPair=SpawnEntityFromTableSynchronous('logic_collision_pair',{
            targetname=name..'_collision',attach1=host:GetName(),attach2=name,
            include_hierarchy=true,startdisabled=true})
        host:SetContextThink('PartCollision'..def.index,function()
            fire(p.collisionPair,'DisableCollisions');return nil
        end,.05)
        -- Let the actual controller drive the authored path. Native automatic
        -- selection/solving of overlapping receiver parts is inconsistent.
        fire(e,'DisableInteraction',1)
        local cycle=(def.role=='cocking'and state.cocked==1)and 1 or
            ((tracked(def.role)or def.role=='bolt')and state.open==1 and 1 or 0)
        fire(e,'SetCompletionValue',cycle)
        p.last=cycle
        p.fullReached=cycle>=.98
        return p
    end
    function self:Build()
        if self.dead then return end
        for _,def in ipairs(profile.mechanics.parts)do
            local p=self.parts[def.role]
            if visible(def)then
                if not p or not valid(p.entity)then p=spawn(def)end
            elseif p then
                if p.playerCollision then p.playerCollision:Cleanup()end
                if valid(p.collisionPair)then UTIL_Remove(p.collisionPair)end
                if valid(p.entity)then UTIL_Remove(p.entity)end
                self.parts[def.role]=nil
            end
        end
    end
    function self:Animate(role,value,duration)
        local p=self.parts[role];if not p or not valid(p.entity)then return end
        p.programmaticUntil=Time()+(duration or .12)+.04;p.last=value;p.requested=value
        p.fullReached=value>=.98 and state.open==1
        fire(p.entity,'DisableReturnToCompletion');fire(p.entity,'SetCompletionValue',value)
    end
    function self:Shot()
        local p=self.parts.slide
        if p and state.kind=='magazine'and not profile.mechanics.independentHandle then
            self:Animate('slide',1,.1)
            if state.open==0 then
                host:SetContextThink('SlideRecoil',function()self:Animate('slide',0,.02);return nil end,.07)
            end
        end
        if self.parts.cocking then self:Animate('cocking',0,.02)end
        if self.parts.hammer then
            self:Animate('hammer',1,.08)
            host:SetContextThink('HammerReturn',function()self:Animate('hammer',0,.02)end,.06)
        end
        self:Build()
    end
    function self:Interaction()
        -- A carried receiver and its small handles overlap. Native broad-phase
        -- selection otherwise often transfers the whole gun to the off hand.
        -- Pick the nearest authored handle and match its animation to the hand.
        -- A timer never substitutes for movement of the controller.
        local holding=hands.HandFor(host)
        local hover=nil;local hoverHand=nil;local distance=1.4
        for id=0,1 do
            local hand=hands.Hand(id)
            if valid(holding)and valid(hand)and hand~=holding and not hands.Held(id)then
                local palm=hands.GripOrigin(hand)
                for _,p in pairs(self.parts)do
                    if valid(p.entity)and not p.definition.visualOnly and
                        not(p.definition.role=='ejector'and state.open==0)and
                        not(p.definition.role=='cocking'and state.cocked==1)then
                        local i=p.entity:ScriptLookupAttachment('part_grip')
                        local point=p.entity:GetAttachmentOrigin(i)
                        if p.definition.role=='magazine'then
                            -- The centre can be inside the primary fist. Let the
                            -- exposed end of the animated magazine be grabbed too.
                            local axis=RotatePosition(Vector(0,0,0),host:GetAngles(),modelSpace(p.definition.base))
                            point=point+axis*math.max(0,math.min(1,(palm-point):Dot(axis)/math.max(.0001,axis:Dot(axis))))
                        end
                        local d=motion.Distance(host,p.definition,p.entity:GetCycle(),point,palm)
                        -- The open cylinder overlaps the little button in
                        -- projection. A press on the indicated button wins
                        -- only within the original contact radius.
                        if p.definition.role=='ejector'and state.spent>0 and d<1.4 then d=d-1.4 end
                        if d<distance then distance=d;hover=p;hoverHand=hand end
                    end
                end
            end
        end
        local dragging=false
        for _,p in pairs(self.parts)do
            if p.drag then
                local hand=p.drag.hand
                if not valid(holding)or not valid(hand)or not(hands.Button(hand,3)or hands.Button(hand,4))then
                    p.drag=nil;stop(p.definition.role)
                elseif valid(p.entity)then
                    dragging=true
                    local value,error=motion.Update(host,p.drag)
                    local role=p.definition.role
                    if error>10 then p.drag=nil;stop(role)
                    else
                        -- Snap only the ends of the gesture on the short
                        -- controls. Keep the middle continuous and reversible.
                        if tracked(role)then
                            if value>=.8 then value=1 elseif value<=.2 then value=0 end
                        end
                        host:Attribute_SetIntValue('weapon_part_progress',math.floor(value*1000+.5))
                        if not p.requested or math.abs(value-p.requested)>.0001 then
                            fire(p.entity,'SetCompletionValue',value);p.requested=value
                            if tracked(role)then
                                if value==1 and p.drag.cycle<.8 then p.pulled=true end
                                endpoint(p,value)
                            end
                        end
                    end
                end
            end
        end
        local blocked=hover~=nil or dragging
        self.hover=hover
        host:Attribute_SetIntValue('weapon_part_hover',hover and hover.definition.index or 0)
        if blocked~=self.pickupBlocked then
            fire(host,blocked and 'DisablePickup'or'EnablePickup');self.pickupBlocked=blocked
        end
        for id=0,1 do
            local hand=hands.Hand(id);local down=valid(hand)and(hands.Button(hand,3)or hands.Button(hand,4))
            -- Physics hands can separate on contact, then settle several frames
            -- after the press. Only a fresh squeeze can start one interaction.
            if not down or not valid(holding)or hand==holding or hands.Held(id)then
                self.pressUntil[id]=nil
            elseif not self.previousUse[id]then self.pressUntil[id]=Time()+.18 end
            if hover and not self.active and hoverHand==hand and self.pressUntil[id]and Time()<=self.pressUntil[id]and not hover.active then
                self.pressUntil[id]=nil
                hover.drag=motion.Begin(host,hand,hover.definition,hover.entity:GetCycle())
                hover.requested=nil;hover.pulled=nil;hover.programmaticUntil=0
                begin(hover.definition.role)
            end
            self.previousUse[id]=down
        end
    end
    function self:Tick()
        if self.dead then return end
        self:Build();self:Interaction();local moving=false
        for role,p in pairs(self.parts)do
            if valid(p.entity)and not p.definition.visualOnly then
                local cycle=p.entity:GetCycle()
                if Time()>p.programmaticUntil then
                    if p.drag and cycle>.05 and cycle<.95 and role~='pin'and role~='magazine'and role~='tank'then moving=true end
                    -- Do not let the previous frame's GetCycle undo a
                    -- confirmed input while SetCompletionValue is queued.
                    if not tracked(role)then endpoint(p,cycle)end
                end
                p.last=cycle
            end
        end
        state.interacting=moving
    end
    function self:Socket()
        local hinge=self.parts.hinge
        if hinge and valid(hinge.entity)then
            local e=hinge.entity
            local a=e:GetAttachmentOrigin(e:ScriptLookupAttachment('part_socket'))
            local b=e:GetAttachmentOrigin(e:ScriptLookupAttachment('part_axis'))
            return a,(b-a):Normalized()
        end
        -- Open cylinders have a moving loading face; other ports are authored
        -- on the receiver and do not drift when a magazine is detached.
        local cylinder=self.parts.cylinder
        if state.kind=='revolver'and cylinder and valid(cylinder.entity)then
            local e=cylinder.entity;local point=e:GetAttachmentOrigin(e:ScriptLookupAttachment('part_grip'))
            local direction=host:GetAttachmentForward(host:ScriptLookupAttachment('muzzle'))
            return point-direction*1.2,direction
        end
        local i=host:ScriptLookupAttachment('reload');local j=host:ScriptLookupAttachment('reload_front')
        local point=host:GetAttachmentOrigin(i);return point,(host:GetAttachmentOrigin(j)-point):Normalized()
    end
    function self:Detach(role,configure)
        local p=self.parts[role];if not p or not valid(p.entity)then return false end
        local e=p.entity;local def=p.definition
        local index=e:ScriptLookupAttachment('part_grip');local position=e:GetAttachmentOrigin(index);local angle=e:GetAngles()
        local takingHand=not def.visualOnly and(p.drag and p.drag.hand or hands.HandFor(e))or nil
        -- Button ejection must not snap a loose magazine to a passing hand.
        if not takingHand and not def.visualOnly and role~='magazine'then
            takingHand=hands.Nearest(position,10,host)
        end
        local cycle=e:GetCycle()
        if cycle<.98 then
            position=position+RotatePosition(Vector(0,0,0),angle,modelSpace(def.travel))*(1-cycle)
        end
        -- Preserve the exact pulled position. A fresh static physics model
        -- avoids carrying an animated collision bone into the loose item.
        if p.playerCollision then p.playerCollision:Cleanup()end
        if valid(p.collisionPair)then UTIL_Remove(p.collisionPair)end
        self.parts[role]=nil;UTIL_Remove(e)
        host:SetContextThink('DetachPart'..def.index,function()
            local converted=SpawnEntityFromTableSynchronous('prop_physics',{model=def.looseModel,
                origin=position,angles=angle,physdamagescale=0,carrytype_override='CARRY_TYPE_1H_RIGID',
                candepositinitemholder=role~='magazine',
                vscripts='arsenal_ammo.lua'})
            if valid(converted)then
                hands.SetPhysicsMass(converted,role=='pin'and .005 or .06)
                converted:Attribute_SetIntValue('weapon_part_owner',0)
                converted:SetEntityName('arsenal_loose_'..converted:GetEntityIndex())
                converted:Attribute_SetIntValue('melee_weapon',1)
                configure(converted,def)
                if takingHand then
                    host:SetContextThink('GrabDetached'..def.index,function()
                        if valid(takingHand)and(role~='magazine'or hands.Button(takingHand,3))then
                            hands.Grab(converted,takingHand)
                        end
                    end,.05)
                end
            end
            return nil
        end,.025)
        if self.active==p then self.active=nil end
        if self.hover==p then self.hover=nil end
        host:Attribute_SetIntValue('weapon_part_hover',0)
        host:Attribute_SetIntValue('weapon_part_busy',0)
        host:Attribute_SetIntValue('weapon_part_active',0)
        return true
    end
    function self:Cleanup()
        self.dead=true
        if self.pickupBlocked then fire(host,'EnablePickup');self.pickupBlocked=false end
        for _,p in pairs(self.parts)do
            if p.playerCollision then p.playerCollision:Cleanup()end
            if valid(p.collisionPair)then UTIL_Remove(p.collisionPair)end
            if valid(p.entity)then UTIL_Remove(p.entity)end
        end
        self.parts={};host:Attribute_SetIntValue('weapon_part_busy',0)
    end
    self:Build();return self
end
return M
