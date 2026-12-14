-- Ammunition and mechanism state. Native interactable outputs drive these
-- actions; a timer never turns an untouched ammo package into a loaded gun.
local M={}
local fields={'rounds','chamber','spent','attached','open','needsCycle','cocked','mode',
              'pinPresent','spoonReleased','fuseMs','shots','cycles','loads','ejects'}
local function clamp(n,lo,hi)return math.max(lo,math.min(hi,tonumber(n)or lo))end
function M.New(profile,saved)
    local kind=assert(profile.mechanics and profile.mechanics.kind,'Missing weapon mechanism')
    local independent=kind=='magazine'and profile.mechanics.independentHandle
    local cap=profile.capacity
    local s={kind=kind,rounds=0,chamber=0,spent=0,attached=1,open=0,needsCycle=0,cocked=1,
        mode=1,pinPresent=1,spoonReleased=0,fuseMs=-1,shots=0,cycles=0,loads=0,ejects=0,
        nextShot=0,previous=false,armedInput=false,lastTick=nil,interacting=false}
    if kind=='magazine'or kind=='pump'or kind=='bolt'then s.rounds=math.max(0,cap-1);s.chamber=1
    elseif kind=='crossbow'then s.chamber=1
    elseif kind=='revolver'or kind=='tank'or kind=='hinge'then s.rounds=cap end
    if saved then
        for _,key in ipairs(fields)do if type(saved[key])=='number'then s[key]=saved[key]end end
        s.rounds=clamp(s.rounds,0,kind=='magazine'and cap-1 or cap)
        s.chamber=clamp(s.chamber,0,1);s.spent=clamp(s.spent,0,cap)
        for _,k in ipairs({'attached','open','needsCycle','cocked','pinPresent','spoonReleased'})do s[k]=clamp(s[k],0,1)end
        s.mode=clamp(s.mode,1,2);s.fuseMs=clamp(s.fuseMs,-1,3500)
    end
    -- Older saves placed independent controls at their end frame. Restore
    -- their idle pose without authorising an unperformed interaction.
    if independent and s.open==1 then s.open=0;s.needsCycle=1 end
    if kind=='hinge'then
        -- Preserve the total in saves made with the earlier two-counter rig.
        s.rounds=math.min(cap,s.rounds+s.chamber);s.chamber=0;s.needsCycle=0
        s.spent=math.min(cap-s.rounds,s.spent)
    end
    function s:Sync()
        self.ammo=self.rounds+self.chamber;return self.ammo
    end
    function s:Snapshot()
        local out={}
        for _,key in ipairs(fields)do out[key]=self[key]end
        return out
    end
    function s:Release()self.previous=false;self.armedInput=false;self.interacting=false end
    function s:Tick(now)
        if self.lastTick and self.fuseMs>=0 then self.fuseMs=math.max(0,self.fuseMs-(now-self.lastTick)*1000)end
        self.lastTick=now
        return kind=='grenade'and self.fuseMs==0
    end
    function s:BeginCycle()
        if kind=='grenade'or kind=='melee'then return false end
        self.interacting=true;return true
    end
    function s:PullBack()
        if kind=='hinge'then
            if self.open==1 then return false end
            local count=self.spent;self.spent=0;self.open=1
            self.ejects=self.ejects+count
            return true,count
        end
        if kind=='revolver'then self.open=1;return true end
        if kind=='crossbow'then self.cocked=1;self.needsCycle=0;self.cycles=self.cycles+1;return true end
        if kind=='magazine'or kind=='pump'or kind=='bolt'then
            self.open=1
            local ejected=self.chamber+self.spent
            self.chamber=0;self.spent=0;self.ejects=self.ejects+ejected;self:Sync()
            return true,ejected
        end
        return false
    end
    function s:Close()
        self.interacting=false
        if kind=='revolver'or kind=='hinge'then
            if self.open==0 then return false end
            self.open=0;self.cycles=self.cycles+1;return true
        end
        if kind=='crossbow'then return true end
        if kind=='magazine'or kind=='pump'or kind=='bolt'then
            self.open=0;self.needsCycle=0
            if self.chamber==0 and self.rounds>0 and(kind~='magazine'or self.attached==1)then
                self.chamber=1;self.rounds=self.rounds-1
            end
            self.cycles=self.cycles+1;self:Sync();return true
        end
        return false
    end
    function s:RemoveMagazine()
        if(kind~='magazine'and kind~='tank')or self.attached==0 then return false end
        local quantity=self.rounds;self.attached=0;self.rounds=0;self:Sync();return true,quantity
    end
    function s:EjectCases()
        if kind~='revolver'or self.open==0 then return false end
        local count=self.spent;self.spent=0;self.ejects=self.ejects+count;return true,count
    end
    function s:Insert(quantity)
        quantity=math.max(0,math.floor(quantity or 0))
        if kind=='magazine'or kind=='tank'then
            if self.attached==1 then return 0,false end
            local max=kind=='magazine'and cap-1 or cap
            local n=math.min(max,quantity);self.rounds=n;self.attached=1;self.loads=self.loads+1;self:Sync();return n,true
        end
        if kind=='revolver'or kind=='hinge'then
            if self.open==0 or self.rounds+self.spent>=cap or quantity==0 then return 0,false end
            self.rounds=self.rounds+1;self.loads=self.loads+1;self:Sync();return 1,true
        end
        if kind=='bolt'or kind=='pump'then
            if kind=='bolt'and self.open==0 then return 0,false end
            if self.rounds>=cap-1 or quantity==0 then
                -- Single-shot Bach rifle loads directly into an open chamber.
                if self.open==1 and self.chamber==0 and quantity>0 then
                    self.chamber=1;self.loads=self.loads+1;self:Sync();return 1,true
                end
                return 0,false
            end
            self.rounds=self.rounds+1;self.loads=self.loads+1;self:Sync();return 1,true
        end
        if kind=='crossbow'and self.chamber==0 and quantity>0 then
            self.chamber=1;self.loads=self.loads+1;self:Sync();return 1,true
        end
        return 0,false
    end
    function s:PullPin()
        if kind~='grenade'or self.pinPresent==0 then return false end
        self.pinPresent=0;return true
    end
    function s:InsertPin()
        if kind~='grenade'or self.pinPresent==1 or self.spoonReleased==1 then return false end
        self.pinPresent=1;return true
    end
    function s:LetGo(now)
        self:Release()
        if kind=='grenade'and self.pinPresent==0 and self.spoonReleased==0 then
            self.spoonReleased=1;self.fuseMs=3500;self.lastTick=now;return true
        end
        return false
    end
    function s:Trigger(down,now,held)
        if not held then self:Release();return false,'not_held'end
        if not down then self.armedInput=true end
        local rising=down and not self.previous;self.previous=down
        local alternate=profile.secondary and profile.secondary[1]
        local p=self.mode==2 and alternate and alternate.tag=='PrimaryMode2'and alternate or nil
        local automatic=p and p.allow_autofire=='1'or(not p and profile.automatic)
        local interval=p and tonumber(p.attack_rate)or profile.interval
        if not self.armedInput or not down or(not automatic and not rising)or now<self.nextShot then return false end
        if self.interacting or self.open==1 then return false,'open'end
        if self.needsCycle==1 then return false,'cycle'end
        if kind=='revolver'or kind=='hinge'then
            if self.rounds==0 then return false,'empty'end
            self.rounds=self.rounds-1;self.spent=self.spent+1
        elseif kind=='tank'then
            if self.attached==0 or self.rounds==0 then return false,'empty'end
            self.rounds=self.rounds-1
        elseif kind=='crossbow'then
            if self.cocked==0 then return false,'cycle'end
            if self.chamber==0 then return false,'empty'end
            self.chamber=0;self.cocked=0;self.needsCycle=1
        elseif kind=='magazine'or kind=='pump'or kind=='bolt'then
            if self.chamber==0 then return false,'empty'end
            self.chamber=0
            if kind=='magazine'then
                if self.attached==1 and self.rounds>0 then self.rounds=self.rounds-1;self.chamber=1
                elseif independent then self.needsCycle=1
                else self.open=1 end -- empty slide lock
            else self.spent=1;self.needsCycle=1 end
        else return false,'not_firearm'end
        -- Blocked input must not restart the visible recovery timer.
        self.nextShot=now+interval;self.cooldown=interval
        self.shots=self.shots+1;self:Sync();return true
    end
    function s:Hint()
        if kind=='hinge'then
            if self.open==1 then return self.rounds<cap and 6 or 23 end
            return self.rounds==0 and 22 or 0
        end
        if kind=='melee'then return 1 end
        if kind=='grenade'then return self.pinPresent==1 and 2 or(self.spoonReleased==0 and 3 or 4)end
        if kind=='revolver'then
            if self.open==1 then return self.spent>0 and 5 or(self.rounds<cap and 6 or 7)end
            return self.rounds>0 and 0 or 8
        end
        if(kind=='magazine'or kind=='tank')and self.attached==0 then return kind=='tank'and 10 or 9 end
        if kind=='magazine'and self.chamber==0 and self.rounds==0 then return 19 end
        if kind=='tank'then return self.rounds>0 and 0 or 11 end
        if kind=='crossbow'then return self.cocked==0 and 12 or(self.chamber==0 and 13 or 0)end
        if self.open==1 then return kind=='bolt'and(self.ammo==0 and 6 or 14)or(kind=='pump'and(self.ammo==0 and 6 or 20)or 15)end
        if self.needsCycle==1 then return independent and 18 or(kind=='pump'and 16 or 17)end
        if self.chamber==0 then return kind=='magazine'and 18 or(kind=='bolt'and 17 or(self.rounds==0 and 21 or 16))end
        return 0
    end
    s:Sync();return s
end
M.fields=fields
return M
