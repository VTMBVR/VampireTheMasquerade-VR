-- Swept blade points against animated enemy hitboxes, including wrist rotation.
local M={minSpeed=90,maxSpeed=280,minDamage=12,maxDamage=50,cooldown=.45,radius=1.2}
local function length(v) return math.sqrt(v:Dot(v)) end
function M.Points(base,tip)
    local points={}
    for i=0,12 do points[#points+1]=base+(tip-base)*(i/12) end
    return points
end
function M.SegmentBox(a,b,half,padding)
    local lo,hi=0,1
    for i,key in ipairs({'x','y','z'}) do
        local start,delta=a[key],b[key]-a[key]
        local extent=half[i]+padding
        if math.abs(delta)<.000001 then
            if math.abs(start)>extent then return nil end
        else
            local x,y=(-extent-start)/delta,(extent-start)/delta
            if x>y then x,y=y,x end
            lo=math.max(lo,x);hi=math.min(hi,y)
            if lo>hi then return nil end
        end
    end
    return lo
end
function M.New(options)
    local radius=options and options.radius or M.radius
    local state={previous=nil,lastTime=nil,lastHits={}}
    function state:Reset() self.previous=nil;self.lastTime=nil;self.lastHits={} end
    function state:Step(points,now,held,targets,contact,source)
        local previous,dt=self.previous,self.lastTime and now-self.lastTime
        self.previous=points;self.lastTime=now
        if not held or not previous or not dt or dt<=0 or dt>.12 then return {} end
        local speeds,maxSpeed={},0
        for i,p in ipairs(points) do
            speeds[i]=length(p-previous[i])/dt;maxSpeed=math.max(maxSpeed,speeds[i])
            if length(p-previous[i])>96 then return {} end -- teleport/reset, not a swing
        end
        if maxSpeed<M.minSpeed then return {} end
        local hits={}
        if contact then
            local contacts={}
            for i,p in ipairs(points)do
                if speeds[i]>=M.minSpeed then
                    local e,f=contact(previous[i],p,source,radius)
                    if e and now-(self.lastHits[e]or -100)>=M.cooldown and
                        (not contacts[e]or contacts[e].fraction>f)then
                        local delta=p-previous[i]
                        contacts[e]={target=e,position=previous[i]+delta*f,velocity=delta*(1/dt),
                            speed=speeds[i],fraction=f,region='prop'}
                    end
                end
            end
            for e,hit in pairs(contacts)do
                self.lastHits[e]=now;hits[#hits+1]=hit
            end
        end
        for _,target in ipairs(targets) do
            if now-(self.lastHits[target.id] or -100)>=M.cooldown then
                local best
                for _,box in ipairs(target.boxes) do
                    local function localPoint(p)
                        local v=p-box.center
                        return Vector(v:Dot(box.axes[1]),v:Dot(box.axes[2]),v:Dot(box.axes[3]))
                    end
                    for i,p in ipairs(points) do
                        if speeds[i]>=M.minSpeed then
                            local fraction=M.SegmentBox(localPoint(previous[i]),localPoint(p),box.half,radius)
                            if fraction and (not best or fraction<best.fraction) then
                                best={target=target.entity,position=previous[i]+(p-previous[i])*fraction,
                                    velocity=(p-previous[i])*(1/dt),speed=speeds[i],fraction=fraction,region=box.name}
                            end
                        end
                    end
                end
                if best then
                    self.lastHits[target.id]=now;hits[#hits+1]=best
                end
            end
        end
        for _,hit in ipairs(hits)do
            local gain=math.min(1,(hit.speed-M.minSpeed)/(M.maxSpeed-M.minSpeed))
            hit.damage=math.floor(M.minDamage+(M.maxDamage-M.minDamage)*gain+.5)
        end
        return hits
    end
    return state
end
return M
