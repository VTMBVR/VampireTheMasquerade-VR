-- Native world occlusion plus the enemy's animated authored hitboxes.
local sweep=require('melee_sweep')
local boxes=require('enemy_data').regions
local M={}
local function valid(e)return e and not e:IsNull()end
function M.Alive(e)return valid(e) and e:Attribute_GetIntValue('enemy_ready',0)==1 and e:Attribute_GetIntValue('enemy_dead',0)==0 end
-- Only the first map object intersected by the engine trace is eligible.
-- Never turn the player's inventory, a hand, or a static wall into a target.
local propClasses={prop_physics=true,prop_physics_override=true,prop_physics_multiplayer=true,
    func_breakable=true,func_breakable_surf=true,func_physbox=true}
local function prop(e)
    return valid(e)and propClasses[e:GetClassname()]and
        e:Attribute_GetIntValue('melee_weapon',0)==0 and
        e:Attribute_GetIntValue('weapon_part_owner',0)==0 and
        e:Attribute_GetIntValue('weapon_ammo_type',0)==0 and
        e:Attribute_GetIntValue('weapon_index',0)==0
end
function M.Contact(start,finish,source,radius)
    local extent=Vector(radius,radius,radius)
    local t={startpos=start,endpos=finish,min=extent*-1,max=extent,ignore=source,mask=33636363}
    TraceHull(t)
    if t.hit and prop(t.enthit)and t.enthit~=source then return t.enthit,t.fraction or 0 end
end
function M.All()
    local result={}
    for _,actor in ipairs(Entities:FindAllByClassname('prop_dynamic')) do
        if M.Alive(actor) then
            local row={entity=actor,id=actor,boxes={}}
            for _,box in ipairs(boxes) do
                local i=actor:ScriptLookupAttachment(box.attachment)
                if i and i>0 then
                    local a=actor:GetAttachmentAngles(i);local angle=QAngle(a.x,a.y,a.z)
                    row.boxes[#row.boxes+1]={center=actor:GetAttachmentOrigin(i),half=box.half,name=box.name,
                        axes={RotatePosition(Vector(0,0,0),angle,Vector(1,0,0)),
                              RotatePosition(Vector(0,0,0),angle,Vector(0,1,0)),
                              RotatePosition(Vector(0,0,0),angle,Vector(0,0,1))}}
                end
            end
            result[#result+1]=row
        end
    end
    return result
end
function M.Trace(start,finish,ignore,padding)
    local trace={startpos=start,endpos=finish,ignore=ignore,mask=33636363}
    TraceLine(trace)
    if trace.startsolid then return {position=start,fraction=0,blocked=true,entity=nil}end
    local limit=trace.hit and trace.fraction or 1
    local result={position=trace.pos or finish,fraction=limit,blocked=trace.hit==true,
        entity=trace.hit and prop(trace.enthit)and trace.enthit or nil}
    -- Bone followers and broad actor bounds do not replace the precise boxes.
    if M.Alive(trace.enthit) then limit=1;result={position=finish,fraction=1,blocked=false} end
    for _,target in ipairs(M.All()) do
        for _,box in ipairs(target.boxes) do
            local function point(p)
                local v=p-box.center;return Vector(v:Dot(box.axes[1]),v:Dot(box.axes[2]),v:Dot(box.axes[3]))
            end
            local f=sweep.SegmentBox(point(start),point(finish),box.half,padding or 0)
            if f and f<=limit then
                limit=f;result={entity=target.entity,region=box.name,position=start+(finish-start)*f,fraction=f,blocked=true}
            end
        end
    end
    return result
end
function M.Damage(source,owner,target,amount,kind,position,force)
    if target==owner or target==source then return false end
    local isProp=prop(target)
    if not isProp and not M.Alive(target)then return false end
    if isProp and target:GetHealth()<=0 then
        -- Non-breakable dynamic props can still react to the impact.
        if not target.ApplyAbsVelocityImpulse or not force then return false end
        target:ApplyAbsVelocityImpulse(force)
        return true
    end
    local info=CreateDamageInfo(source,owner or source,force or Vector(0,0,0),position,amount,kind)
    source:Attribute_SetIntValue('melee_dispatch',1)
    target:TakeDamage(info);DestroyDamageInfo(info)
    source:Attribute_SetIntValue('melee_dispatch',0)
    source:Attribute_SetIntValue('weapon_hits',source:Attribute_GetIntValue('weapon_hits',0)+1)
    return true
end
return M
