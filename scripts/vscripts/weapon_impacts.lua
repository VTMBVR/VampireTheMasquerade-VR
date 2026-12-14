-- All resources here are resolved by the running Alyx installation.
-- This module only draws contacts already accepted by weapon_targets.
local M={}
local function valid(e)return e and not e:IsNull()end
local function material(name)return 'materials/decals/'..name..'.vmat'end
local function particle(name)return 'particles/impact_fx/'..name..'.vpcf'end

-- The numbered concrete materials have different silhouettes. The fifth
-- is a small pit, the first a wide chip and the third a long fracture.
local styles={
    single={tiles={2,4,5},bursts=1},
    heavy={tiles={1,4,1,3},bursts=1,dust=true},
    rapid={tiles={5,2,5},bursts=1,light=true},
    long={tiles={3,1,3,4},bursts=1,dust=true},
    cluster={tiles={5,2,5,5,4},bursts=3},
    ember={tiles={2,5,4,5},bursts=4,glow=true}
}
local byName={
    colt_anaconda='heavy',deserteagle='heavy',remington_m_700='long',rem_m_700_bach='long',
    steyr_aug='long',crossbow_flaming='ember'
}
local surfaces={
    concrete={name='concrete',count=5},
    metal={name='metal/metal',count=3,thin=true},
    wood={name='wood',count=4},
    glass={name='glass/glass',count=2,suffix='_safety'},
    cardboard={name='cardboard/cardboard',count=2},
    tile={name='tile',count=5},
    plaster={name='plaster/plaster',count=2},
    plastic={name='rubber/rubber',count=2}
}
local function decal(s,n,small)
    local suffix=s.thin and small and '_thin'or s.suffix or ''
    return material(s.name..n..suffix)
end
function M.Precache(context)
    PrecacheResource('particle','particles/vtmbvr/arena_impact_dust.vpcf',context)
    for _,name in ipairs({'impact_concrete_model','impact_concrete_child_base','impact_metal_child_base',
            'impact_light_flash'})do
        PrecacheResource('particle',particle(name),context)
    end
    for name in pairs(surfaces)do
        PrecacheResource('particle',particle('impact_'..name),context)
        PrecacheResource('particle',particle('impact_'..name..'_cheap'),context)
    end
    PrecacheResource('particle','particles/vtmbvr/arena_sparks.vpcf',context)
    for _,name in ipairs({'impact_particulates','impact_physics_sparks_glow'})do
        PrecacheResource('particle',particle(name),context)
    end
end

-- The map compiler merges prop_static meshes into worldent. Register the
-- exceptions when the map starts. Dynamic props retain their own model.
local regions={}
function M.Reset()
    regions={}
end
function M.Region(kind,center,half)
    assert(surfaces[kind])
    regions[#regions+1]={kind=kind,center=center,half=half}
end
local aliases={
    {'glass','glass'},{'bottle','glass'},{'cardboard','cardboard'},
    {'metal','metal'},{'steel','metal'},{'vent','metal'},{'pipe','metal'},
    {'wood','wood'},{'desk','wood'},{'crate','wood'},{'plank','wood'},
    {'tile','tile'},{'plastic','plastic'},{'plaster','plaster'},{'drywall','plaster'}
}
function M.Surface(point,entity,isProp)
    if not valid(entity)then return end
    local class=entity:GetClassname()
    if class=='worldent'then
        for _,r in ipairs(regions)do
            local d=point-r.center
            if math.abs(d.x)<=r.half.x and math.abs(d.y)<=r.half.y and math.abs(d.z)<=r.half.z then
                return r.kind,true
            end
        end
        return 'concrete',true
    end
    if not isProp then return end
    local model=(entity:GetModelName()or ''):lower()
    if class=='item_item_crate'then return 'wood',false end
    if class=='func_breakable_surf'then return 'glass',false end
    for _,pair in ipairs(aliases)do
        if model:find(pair[1],1,true)then return pair[2],false end
    end
    return 'concrete',false
end

local serial=0
function M.Begin(profile)
    local key=byName[profile.id]or ((profile.pellets or 1)>1 and 'cluster')or
        (profile.automatic and 'rapid')or 'single'
    serial=serial+1
    return {style=styles[key],index=serial,count=0}
end
local function emit(name,origin,normal,owner)
    local pm=ParticleManager
    local id=pm:CreateParticle(particle(name),PATTACH_CUSTOMORIGIN,owner)
    pm:SetParticleControl(id,0,origin)
    pm:SetParticleControlForward(id,0,normal)
    -- CP1 is a world position for several children (not a unit vector).
    -- Give direction through its basis, never a point near the map origin.
    pm:SetParticleControl(id,1,origin+normal)
    pm:SetParticleControlForward(id,1,normal)
    pm:ReleaseParticleIndex(id)
end
-- Keep the local system independent of the moving hand. Only one short-lived
-- emitter per batch, even when multiple pellets leave separate marks.
local function contactCloud(origin,normal,sparks)
    local name=sparks and 'arena_sparks'or 'arena_impact_dust'
    local e=SpawnEntityFromTableSynchronous('info_particle_system',{
        targetname='fightbox_contact_cloud',origin=origin,angles=VectorToAngles(normal),
        effect_name='particles/vtmbvr/'..name..'.vpcf',start_active=0})
    if valid(e)then
        DoEntFireByInstanceHandle(e,'Start','',0,nil,nil)
        DoEntFireByInstanceHandle(e,'Stop','',.115,nil,nil)
        DoEntFireByInstanceHandle(e,'Kill','',.7,nil,nil)
    end
end
local function project(path,origin,normal,roll)
    -- A short projection keeps a mark off adjacent geometry and the far
    -- side of thin surfaces. Alyx releases the projector after activation.
    local angle=VectorToAngles(normal*-1)
    local e=SpawnEntityFromTableSynchronous('info_projecteddecal',{
        targetname='fightbox_impact',origin=origin,angles=QAngle(angle.x,angle.y,roll),
        texture=path,distance=.6})
    if valid(e)then DoEntFireByInstanceHandle(e,'Activate','',0,nil,nil)end
end
function M.Draw(batch,hit,owner)
    local surface=surfaces[hit.surface]
    local n=hit.normal
    if not surface or not n or hit.fraction<=0 or n:Length()<.5 then return end
    batch.count=batch.count+1
    local i=batch.count
    local art=batch.style
    local origin=hit.position+n*.18
    if hit.project then
        local tiles=art.tiles
        local pick=batch.index+i-2
        local v=hit.surface=='concrete'and tiles[pick%#tiles+1]or (pick%surface.count+1)
        local small=art.light or art.bursts>1
        project(decal(surface,v,small),origin,n,(batch.index*103+i*137)%360)
    end
    -- A dense group still has a separate decal at every contact. Share
    -- the expensive smoke and debris systems across that one visual event.
    if i>art.bursts then return end
    local light=i>1 or (art.light and batch.index%3~=1)
    -- The stock combined concrete/metal systems include directional
    -- children. Use separate chip and dust emitters rooted at the contact.
    if hit.surface=='concrete' or hit.surface=='metal'then
        local metal=hit.surface=='metal'
        emit(metal and 'impact_metal_child_base'or(light and 'impact_concrete_child_base'or 'impact_concrete_model'),origin,n,owner)
        if i==1 then
            contactCloud(origin,n,metal and not light)
            if not metal and not light and not art.glow then emit('impact_light_flash',origin,n,owner)end
        end
    else
        emit('impact_'..hit.surface..(light and '_cheap'or ''),origin,n,owner)
    end
    if art.glow and i==1 then
        emit('impact_physics_sparks_glow',origin,n,owner)
    elseif art.dust and (hit.surface=='concrete'or hit.surface=='plaster')then
        emit('impact_particulates',origin,n,owner)
    end
end
function M.Clear()
    -- Clear is an explicit arena reset. This leaves the engine's normal
    -- decal budget and fade settings untouched.
    SendToServerConsole('r_cleardecals')
end
return M
