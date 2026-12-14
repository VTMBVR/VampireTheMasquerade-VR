-- Native monitor/camera rendering: no global FOV changes or desktop zoom.
local M={}
local function valid(e)return e and not e:IsNull()end
local function fire(e,input,value)if valid(e)then DoEntFireByInstanceHandle(e,input,tostring(value or''),0,nil,nil)end end
local cameraName='fightbox_scope_runtime_camera'
local screenName='fightbox_scope_runtime_surface'
function M.Reset(owner)
    local screen=Entities:FindByName(nil,screenName)
    if valid(screen)then
        local attached=screen:GetMoveParent()
        if owner and valid(attached)and attached~=owner then return end
        fire(screen,'Disable')
        screen:SetParent(nil,'');screen:SetAbsOrigin(Vector(0,0,-4096))
    end
    -- In Alyx a camera that has received SetOff can keep its last client
    -- transform even after SetOn. Retain the monitor texture, but retire its
    -- camera when the lens leaves view. Release the name before queued removal.
    local camera=Entities:FindByName(nil,cameraName)
    if valid(camera)then
        camera:SetEntityName('retired_scope_'..camera:GetEntityIndex())
        UTIL_Remove(camera)
    end
end
function M.New(weapon,profile)
    if not profile.mechanics.optic then return nil end
    local config=profile.mechanics.optic
    local prefix=weapon:GetName()..'_optic_'
    -- The compiled brush binds the actual camera render target. Setting a VMDL
    -- on a runtime brush entity only shows the material's environment reflection.
    local camera,screen=nil,nil
    local function ensureTarget()
        if valid(camera)and valid(screen)then return true,false end
        local player=Entities:GetLocalPlayer()
        -- The desktop debug renderer can lose its auxiliary target. Keep the
        -- physical optic visible there, and allocate camera views only in VR.
        if not valid(player)or not valid(player:GetHMDAvatar())then return false end
        camera=Entities:FindByName(nil,cameraName)
        if not valid(camera)then camera=SpawnEntityFromTableSynchronous('point_camera',{
            targetname=cameraName,origin=weapon:GetAbsOrigin(),angles=weapon:GetAngles(),
            -- The camera sits at the eye. Keep the near plane beyond the
            -- displayed lens so it cannot render the monitor into itself.
            FOV=math.min(3.5,config.fov),ZNear=24.5,ZFar=8192.,aspectRatio=1.,UseScreenAspectRatio=false})end
        screen=Entities:FindByName(nil,screenName)
        if not valid(screen)then screen=SpawnEntityFromTableSynchronous('func_monitor',{
            targetname=screenName,model='maps/fight_box/entities/fightbox_scope_surface_21003.vmdl',
            target=cameraName,origin=Vector(0,0,-4096),angles=QAngle(0,0,0),
            resolution=2,start_enabled=false,unique_target=true,render_shadows=false,draw_3dskybox=false,solidity=1})end
        if not valid(camera)or not valid(screen)then return false end
        if screen.SetAbsScale then screen:SetAbsScale(config.lens:find('lens_small',1,true)and .72 or 1)end
        return true,true
    end
    local reticle=Entities:FindByName(nil,prefix..'reticle')
    if not valid(reticle)then reticle=SpawnEntityFromTableSynchronous('prop_dynamic',{
        targetname=prefix..'reticle',model=config.lens,solid=0,origin=weapon:GetAbsOrigin()})end
    local housing=Entities:FindByName(nil,prefix..'housing')
    if config.showHousing and not valid(housing)then housing=SpawnEntityFromTableSynchronous('prop_dynamic',{
        targetname=prefix..'housing',model=config.housing,origin=weapon:GetAbsOrigin(),angles=weapon:GetAngles(),solid=0})end
    if not valid(reticle)or(config.showHousing and not valid(housing))then return nil end
    local p=config.position;local offset=Vector(-p[2],p[1],p[3])
    -- Native parenting follows the interpolated weapon every render frame.
    -- Moving separate props in a 20 Hz Lua tick made the optic visibly lag.
    for _,e in pairs({reticle,housing})do
        e:SetParent(weapon,'');e:SetLocalOrigin(offset);e:SetLocalAngles(0,0,0)
    end
    local self={enabled=false,housing=housing}
    local function release()
        if self.enabled then M.Reset(weapon)end
        self.enabled=false;camera=nil;screen=nil
    end
    function self:Tick(owner,held,mode)
        local position=weapon:GetAbsOrigin()+RotatePosition(Vector(0,0,0),weapon:GetAngles(),offset)
        if not held and not self.enabled and weapon:Attribute_GetIntValue('weapon_optic_preview',0)~=1 then return end
        local preview=weapon:Attribute_GetIntValue('weapon_optic_preview',0)==1
        local avatar=valid(owner)and owner:GetHMDAvatar()
        local eye=valid(avatar)and avatar:GetAbsOrigin()
        local direction=weapon:GetAttachmentForward(weapon:ScriptLookupAttachment('muzzle'))
        local single=not profile.secondary or #profile.secondary==0
        -- Binocular VR has a centre pose between the two eyes. The
        -- display must stay alive when only one eye is near the lens.
        local range=(mode==2 or single)and 36 or 26
        -- Keep the active lens stable around the two visibility thresholds.
        local margin=self.enabled and 2 or 0
        local active=preview or (held and eye and (eye-position):Length()<range+margin and
            (position-eye):Dot(direction)>-1.5-margin)
        if not active then release();return end
        local ready,changed=ensureTarget()
        if not ready then return end
        -- A fixed centre mark cannot track both an arbitrary eye ray and
        -- the simulation ray. Aim the eye camera at the scene contact, keeping
        -- the head position and horizon independent of the wrist.
        local origin=eye or position
        local from=weapon:GetAttachmentOrigin(weapon:ScriptLookupAttachment('muzzle'))
        local t={startpos=from,endpos=from+direction*profile.reach,ignore=weapon,mask=33636363}
        TraceLine(t)
        local center=t.hit and not t.startsolid and t.pos or t.endpos
        local view=(center-origin):Normalized()
        local a=VectorToAngles(view)
        local headUp=valid(avatar)and avatar:GetUpVector()or Vector(0,0,1)
        local function roll(basis)
            local up=RotatePosition(Vector(0,0,0),basis,Vector(0,0,1))
            local right=RotatePosition(Vector(0,0,0),basis,Vector(0,-1,0))
            return math.deg(math.atan2(headUp:Dot(right),headUp:Dot(up)))
        end
        camera:SetAbsOrigin(origin)
        camera:SetAbsAngles(a.x,a.y,roll(a))
        if not self.enabled or changed or screen:GetMoveParent()~=weapon then
            screen:SetParent(weapon,'');screen:SetLocalOrigin(offset)
            fire(screen,'SetCamera',cameraName)
            fire(screen,'Enable')
        end
        -- The visible side of the monitor uses the opposite horizontal UV
        -- direction. Face the screen towards the viewer to keep text legible.
        local frame=RotateOrientation(weapon:GetAngles(),QAngle(0,-90,0))
        screen:SetLocalAngles(0,-90,roll(frame))
        self.enabled=true
    end
    function self:Cleanup()
        release()
        for _,e in ipairs({reticle,housing})do if valid(e)then UTIL_Remove(e)end end
    end
    return self
end
return M
