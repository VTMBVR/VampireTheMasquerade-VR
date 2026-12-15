-- Grounded local steering and interruptible melee for an animgraph damage actor.
-- This is arena AI; it does not replace the engine's campaign navigation mesh.
local M={}
local function valid(e) return e and not e:IsNull() end
local function flat(v) return Vector(v.x,v.y,0) end
local function length(v) return math.sqrt(v:Dot(v)) end
local function unit(v) local n=length(v);return n>.001 and v*(1/n) or Vector(0,0,0) end
local function yaw(v) return math.deg(math.atan2(v.y,v.x)) end
local function difference(a,b) return (a-b+180)%360-180 end

function M.New(actor,callbacks)
    local ai={actor=actor,callbacks=callbacks,state='idle',enabled=true,stunned=0,
        cooldown=0,seen=-100,lastTick=Time(),swing=0,attacks=0,landed=0}
    local function stored(key,default) return actor:Attribute_GetIntValue('enemy_'..key,default) end
    local function store(key,value) actor:Attribute_SetIntValue('enemy_'..key,value) end
    if stored('home_set',0)==0 then
        local p=actor:GetAbsOrigin()
        store('home_x',math.floor(p.x*1000));store('home_y',math.floor(p.y*1000));store('home_z',math.floor(p.z*1000))
        store('home_yaw',math.floor(actor:GetAngles().y*1000));store('home_set',1)
    end
    ai.home=Vector(stored('home_x',0)/1000,stored('home_y',0)/1000,stored('home_z',0)/1000)
    ai.enabled=stored('ai_enabled',1)==1
    function ai:Pose(clip)
        if self.pose~=clip then self.pose=clip;callbacks.play(clip) end
    end
    function ai:State(state)
        if self.state~=state then
            self.state=state
            print('[ENEMY_AI] '..actor:GetName()..' '..state)
        end
    end
    function ai:PlayerPoint(player)
        local p=player:EyePosition()
        -- HMD eye position is authoritative in room-scale VR; player origin can
        -- remain at the teleport anchor while the user walks around the room.
        return Vector(p.x,p.y,player:GetAbsOrigin().z)
    end
    function ai:Visible(player)
        local t={startpos=actor:GetAbsOrigin()+Vector(0,0,56),endpos=player:EyePosition(),ignore=actor,mask=33636363}
        TraceLine(t)
        if not t.hit or t.enthit==player then return true end
        -- Player's HMD/hands may be the first collision along the eye ray.
        local e=t.enthit
        for _=1,4 do
            if not valid(e) then break end
            if e==player then return true end
            e=e:GetMoveParent()
        end
        return false
    end
    function ai:Face(point,dt)
        local a=actor:GetAngles().y
        local turn=difference(yaw(flat(point-actor:GetAbsOrigin())),a)
        actor:SetAbsAngles(0,a+math.max(-180*dt,math.min(180*dt,turn)),0)
        return math.abs(turn)<35
    end
    function ai:Step(point,dt)
        local p=actor:GetAbsOrigin();local delta=flat(point-p)
        local distance=length(delta)
        if distance<2 then return false end
        local step=math.min(55*dt,distance)
        local angle=yaw(delta)
        for _,offset in ipairs({0,35,-35,70,-70,110,-110}) do
            local r=math.rad(angle+offset)
            local q=p+Vector(math.cos(r)*step,math.sin(r)*step,0)
            local floor={startpos=q+Vector(0,0,18),endpos=q-Vector(0,0,24),ignore=actor,mask=33636363}
            TraceLine(floor)
            if floor.hit and not floor.startsolid and floor.normal and floor.normal.z>.7 and math.abs(floor.pos.z-p.z)<=16 then
                q=Vector(q.x,q.y,floor.pos.z)
                local sweep={startpos=p,endpos=q,min=Vector(-14,-14,4),max=Vector(14,14,64),ignore=actor,mask=33636363}
                TraceHull(sweep)
                if not sweep.hit and not sweep.startsolid then
                    -- Face the step before moving: afterwards q is the actor's
                    -- own origin and atan2(0,0) incorrectly turns it east.
                    self:Face(q,dt);actor:SetAbsOrigin(q);self:Pose('enemy_walk');return true
                end
            end
        end
        self:Pose('enemy_ready');return false
    end
    function ai:Interrupt(duration)
        self.attack=nil;self.stunned=Time()+duration;self.pose=nil
        self.seen=Time();local p=Entities:GetLocalPlayer()
        if valid(p) then self.lastSeen=self:PlayerPoint(p) end
        self:State('hurt')
    end
    function ai:Stop()
        self.attack=nil;self:State('dead');actor:SetContextThink('EnemyAI',nil,0)
    end
    function ai:Reset()
        self.attack=nil;self.stunned=0;self.cooldown=Time()+.5;self.seen=-100;self.lastSeen=nil
        self.pose=nil;self.attacks=0;self.landed=0
        actor:SetAbsOrigin(self.home);actor:SetAbsAngles(0,stored('home_yaw',0)/1000,0)
        self:State('idle');self:Pose('idle01');self.lastTick=Time()
        actor:SetContextThink('EnemyAI',function() return self:Tick() end,.03)
    end
    function ai:Enable(enabled)
        self.enabled=enabled;store('ai_enabled',enabled and 1 or 0)
        if callbacks.dead() then self:Stop();return end
        self.attack=nil;self.pose=nil;self:Pose('idle01');self:State(enabled and 'idle' or 'disabled')
    end
    function ai:Tick()
        if not valid(actor) then return end
        if callbacks.dead() then self:Stop();return end
        local now=Time();local dt=math.max(0,math.min(.05,now-self.lastTick));self.lastTick=now
        if now<self.stunned then return .02 end
        if not self.enabled then return .1 end
        local player=Entities:GetLocalPlayer()
        if not valid(player) or player:GetHealth()<=0 then self.attack=nil;self:Pose('idle01');self:State('idle');return .1 end
        local target=self:PlayerPoint(player)
        local delta=flat(target-actor:GetAbsOrigin());local distance=length(delta)
        local visible=distance<640 and math.abs(target.z-actor:GetAbsOrigin().z)<80 and self:Visible(player)
        if visible and (now-self.seen<4 or actor:GetForwardVector():Dot(unit(delta))>.4) then
            self.seen=now;self.lastSeen=target
        end
        if self.attack then
            self:Face(target,dt)
            local attack=self.attack
            if not attack.hit and now>=attack.impact then
                attack.hit=true
                if distance<=64 and visible and actor:GetForwardVector():Dot(unit(delta))>.5 then
                    local info=CreateDamageInfo(actor,actor,unit(delta)*80,player:EyePosition(),8,128)
                    player:TakeDamage(info);DestroyDamageInfo(info);self.landed=self.landed+1
                    print('[ENEMY_AI] '..actor:GetName()..' MELEE damage=8')
                end
            end
            if now>=attack.finish then self.attack=nil;self.cooldown=now+.65;self.pose=nil end
            return .02
        end
        if self.lastSeen and now-self.seen<4 then
            if distance<=56 and visible then
                self:State('combat');local facing=self:Face(target,dt)
                if now>=self.cooldown and facing then
                    self.swing=self.swing+1;self.attacks=self.attacks+1
                    local clip=self.swing%2==1 and 'enemy_attack_left' or 'enemy_attack_right'
                    self:Pose(clip);self.attack={impact=now+.28,finish=now+(callbacks.durations[clip] or .6)}
                else self:Pose('enemy_ready') end
            else
                self:State('chase');self:Step(visible and target or self.lastSeen,dt)
            end
        elseif length(flat(actor:GetAbsOrigin()-self.home))>4 then
            self:State('return');self:Step(self.home,dt)
        else
            self:State('idle');self:Face(actor:GetAbsOrigin()+Vector(math.cos(math.rad(stored('home_yaw',0)/1000)),math.sin(math.rad(stored('home_yaw',0)/1000)),0),dt)
            self:Pose('idle01')
        end
        return .02
    end
    return ai
end
return M
