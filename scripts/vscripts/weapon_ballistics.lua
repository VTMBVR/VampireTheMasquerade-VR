-- Shared geometry/state, independent of native input and rendering.
local M={}
function M.Unit(v)
    local n=v:Length();if n<.00001 then return nil end
    return v*(1/n)
end
function M.NewMagazine(profile,ammo)
    local state={ammo=ammo or profile.capacity,nextShot=0,reloadEnd=nil,previous=false,armedInput=false,mode=1}
    function state:Release()self.previous=false;self.armedInput=false end
    function state:Reload(now,quantity)
        if self.reloadEnd or self.ammo>=profile.capacity or quantity<=0 then return 0 end
        local accepted=math.min(quantity,profile.capacity-self.ammo)
        self.reloadEnd=now+profile.reloadTime;self.pending=accepted;return accepted
    end
    function state:Tick(now)
        if self.reloadEnd and now>=self.reloadEnd then
            self.ammo=math.min(profile.capacity,self.ammo+self.pending);self.reloadEnd=nil;self.pending=0;return true
        end
        return false
    end
    function state:Trigger(down,now,held)
        self:Tick(now)
        if not held then self:Release();return false end
        -- Picking up a gun with a squeezed trigger must not fire it.
        if not down then self.armedInput=true end
        local rising=down and not self.previous;self.previous=down
        local alternate=profile.secondary and profile.secondary[1]
        local p=self.mode==2 and alternate and alternate.tag=='PrimaryMode2' and alternate or nil
        local automatic=p and p.allow_autofire=='1' or (not p and profile.automatic)
        local interval=p and tonumber(p.attack_rate) or profile.interval
        if not self.armedInput or not down or (not automatic and not rising) or now<self.nextShot or self.reloadEnd then return false end
        self.nextShot=now+interval
        if self.ammo<=0 then return false,'empty' end
        self.ammo=self.ammo-1;return true
    end
    return state
end
function M.Spread(direction,degrees,index,count)
    direction=M.Unit(direction);if not direction then return nil end
    -- VR single projectiles follow the bore. The old one-point disk always
    -- chose the same offset, pulling every pistol/rifle shot to one side.
    if count==1 then return direction end
    local up=math.abs(direction.z)>.98 and Vector(0,1,0) or Vector(0,0,1)
    local side=M.Unit(direction:Cross(up));up=M.Unit(side:Cross(direction))
    -- Even pellet disk, rotated between shots by the caller. No tight single
    -- centre ray multiplied eight times and no random roll causing test drift.
    local angle=index*2.39996322973
    local radius=math.sqrt((index-.5)/count)*math.tan(math.rad(degrees))
    return M.Unit(direction+side*(math.cos(angle)*radius)+up*(math.sin(angle)*radius))
end
function M.Advance(position,velocity,dt,gravity)
    return position+velocity*dt+Vector(0,0,-gravity*.5*dt*dt),velocity+Vector(0,0,-gravity*dt)
end
return M
