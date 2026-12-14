-- Match the tracked off hand to the authored path in receiver space. A moving
-- receiver must not be mistaken for movement of its magazine or bolt handle.
local M={}
local hands=require('weapon_hands')
local zero=Vector(0,0,0)
local function detent(c)
    -- Small endpoint capture absorbs tracking/physics drift at the hard stops.
    if c<=.06 then return 0 end
    if c>=.94 then return 1 end
    return c
end
local function model(v)return Vector(-v[2],v[1],v[3])end
local function source(v)return Vector(v.y,-v.x,v.z)end
local function imported(v)return Vector(-v.y,v.x,v.z)end
local function rotated(def,cycle,v)
    local turn=def.role=='bolt'and math.min(1,cycle*3)or cycle
    local r=def.rotation
    if def.bindRoll then
        local q=RotatePosition(zero,QAngle(0,0,def.bindRoll),source(v))
        q=RotatePosition(zero,QAngle(r[2]*turn,0,0),q)
        return imported(RotatePosition(zero,QAngle(0,0,-def.bindRoll),q))
    end
    return imported(RotatePosition(zero,QAngle(r[2]*turn,r[3]*turn,r[1]*turn),source(v)))
end
local function unrotated(def,cycle,v)
    -- Inverse by transposing the orthonormal basis, not by negating Euler angles.
    local x=rotated(def,cycle,Vector(1,0,0));local y=rotated(def,cycle,Vector(0,1,0));local z=rotated(def,cycle,Vector(0,0,1))
    return Vector(v:Dot(x),v:Dot(y),v:Dot(z))
end
local function position(def,cycle)
    local move=def.role=='bolt'and math.max(0,(cycle-1/3)/(2/3))or cycle
    return model(def.pivot)+model(def.travel)*move
end
local function localFrame(host)
    local a=host:GetAngles()
    return {origin=host:GetAbsOrigin(),x=RotatePosition(zero,a,Vector(1,0,0)),
        y=RotatePosition(zero,a,Vector(0,1,0)),z=RotatePosition(zero,a,Vector(0,0,1))}
end
local function localVector(frame,v)return Vector(v:Dot(frame.x),v:Dot(frame.y),v:Dot(frame.z))end
-- Distance to the part's authored bounds in its current animation frame.
-- The selector stays local even for a long mesh whose pivot is recessed way
-- inside the model. Leave the thin, detachable items to their own hit tests.
function M.Distance(host,definition,cycle,point,palm)
    local delta=palm-point
    local role=definition.role
    if role=='hinge'then
        local v=source(unrotated(definition,cycle,localVector(localFrame(host),delta)))
        return Vector(math.max(0,math.abs(v.x)-2.5),v.y,v.z):Length()
    end
    if (role~='slide'and role~='pump'and role~='cylinder'and role~='bolt')or
        not definition.minimum or not definition.maximum then return delta:Length()end
    local v=localVector(localFrame(host),delta)
    if role=='cylinder'or role=='bolt'then v=unrotated(definition,cycle,v)end
    local raw=source(v)
    local function outside(x,index)
        return math.max(0,definition.minimum[index]-x,x-definition.maximum[index])
    end
    -- Score overlapping regions by distance from their center as a tiebreaker.
    return math.sqrt(outside(raw.x,1)^2+outside(raw.y,2)^2+outside(raw.z,3)^2)+.035*delta:Length()
end
local function handFrame(frame,hand)
    return localVector(frame,hands.GripOrigin(hand)-frame.origin),
        localVector(frame,hand:GetForwardVector()),localVector(frame,hand:GetUpVector())
end
function M.Begin(host,hand,definition,cycle)
    local frame=localFrame(host);local p,f,u=handFrame(frame,hand)
    local drag={hand=hand,definition=definition,cycle=cycle,start=p,startForward=f,startUp=u,
        offset=unrotated(definition,cycle,p-position(definition,cycle)),
        forward=unrotated(definition,cycle,f),up=unrotated(definition,cycle,u)}
    local r=definition.rotation
    if math.abs(r[1])+math.abs(r[2])+math.abs(r[3])>.001 then
        drag.samples={}
        for i=0,30 do
            local c=i/30
            drag.samples[#drag.samples+1]={point=position(definition,c)+rotated(definition,c,drag.offset),
                forward=rotated(definition,c,drag.forward),up=rotated(definition,c,drag.up)}
        end
    end
    return drag
end
function M.Update(host,drag)
    local def=drag.definition;local p,f,u=handFrame(localFrame(host),drag.hand)
    local rotating=math.abs(def.rotation[1])+math.abs(def.rotation[2])+math.abs(def.rotation[3])>.001
    if not rotating then
        local travel=model(def.travel);local length=travel:Dot(travel)
        if length<.000001 then return drag.cycle,0 end
        local delta=p-position(def,0)-drag.offset
        local value=math.max(0,math.min(1,delta:Dot(travel)/length))
        return detent(value),(delta-travel*value):Length()
    end
    -- Cache the authored path at grab time. Project onto its segments in a
    -- combined position/orientation space, avoiding hundreds of native Euler
    -- rotations and allocations on every VR frame.
    local best,cost=0,math.huge
    for i=1,30 do
        local a,b=drag.samples[i],drag.samples[i+1]
        local dp,df,du=b.point-a.point,b.forward-a.forward,b.up-a.up
        local p0,f0,u0=p-a.point,f-a.forward,u-a.up
        -- Four inches gives the unlocking turn of a bolt useful weight.
        local weight=def.role=='hinge'and 0 or 16
        local denominator=dp:Dot(dp)+weight*(df:Dot(df)+du:Dot(du))
        local t=denominator>.000001 and math.max(0,math.min(1,(p0:Dot(dp)+weight*(f0:Dot(df)+u0:Dot(du)))/denominator))or 0
        local ep,ef,eu=p0-dp*t,f0-df*t,u0-du*t
        local error=ep:Dot(ep)+weight*(ef:Dot(ef)+eu:Dot(eu))
        if error<cost then cost=error;best=(i-1+t)/30 end
    end
    -- Also accept a straight controller gesture on a curved animation.
    -- Preserve the authored angular path when the player follows it.
    if def.role=='bolt'then
        local travel=model(def.travel)
        local delta=p-drag.start
        local displacement=delta:Dot(travel)/math.max(.0001,travel:Dot(travel))
        local projected=math.max(0,math.min(1,drag.cycle+displacement))
        local error=(delta-travel*displacement):Length()
        if math.abs(displacement)>.10 and error<3.5 then
            if drag.cycle<.2 then best=math.max(best,projected)
            elseif drag.cycle>.8 then best=math.min(best,projected)end
            cost=math.min(cost,error*error)
        end
    end
    if def.role=='cylinder'then
        -- The on-screen rotation is authored. A player can trace the path
        -- with a steady wrist, or follow its rotation. Use the closer fit.
        local travel=model(def.travel)
        local delta=p-drag.start
        local f0,u0=f-drag.startForward,u-drag.startUp
        local t=math.max(0,math.min(1,drag.cycle+delta:Dot(travel)/math.max(travel:Dot(travel),.000001)))
        local ep=delta-travel*(t-drag.cycle)
        local error=ep:Dot(ep)+16*(f0:Dot(f0)+u0:Dot(u0))
        if error<cost then cost=error;best=t end
    end
    return detent(best),math.sqrt(cost)
end
return M
