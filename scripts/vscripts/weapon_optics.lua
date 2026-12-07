-- Native monitor/camera rendering: no global FOV changes or desktop zoom.
local M={}
local function valid(e)return e and not e:IsNull()end
local function fire(e,input,value)if valid(e)then DoEntFireByInstanceHandle(e,input,tostring(value or''),0,nil,nil)end end
function M.Reset()
    local screen=Entities:FindByName(nil,'fightbox_scope_runtime_surface')
    if valid(screen)then screen:SetParent(nil,'');screen:SetAbsOrigin(Vector(0,0,-4096))end
end
function M.New(weapon,profile)
    if not profile.mechanics.optic then return nil end
    local config=profile.mechanics.optic
    local prefix=weapon:GetName()..'_optic_'
    -- The compiled brush binds the actual camera render target. Setting a VMDL
    -- on a runtime brush entity only shows the material's environment reflection.
    local camera,screen=nil,nil
    local function ensureTarget()
        if valid(camera)and valid(screen)then return true end
        local player=Entities:GetLocalPlayer()
        -- The desktop debug renderer can lose its auxiliary target. Keep the
        -- physical optic visible there, and allocate camera views only in VR.
        if not valid(player)or not valid(player:GetHMDAvatar())then return false end
        camera=Entities:FindByName(nil,'fightbox_scope_runtime_camera')
        if not valid(camera)then camera=SpawnEntityFromTableSynchronous('point_camera',{
            targetname='fightbox_scope_runtime_camera',origin=weapon:GetAbsOrigin(),angles=weapon:GetAngles(),
            FOV=config.fov,ZNear=.25,ZFar=8192.,aspectRatio=1.,UseScreenAspectRatio=false})end
        screen=Entities:FindByName(nil,'fightbox_scope_runtime_surface')
        if not valid(screen)then screen=SpawnEntityFromTableSynchronous('func_monitor',{
            targetname='fightbox_scope_runtime_surface',model='maps/fight_box/entities/fightbox_scope_surface_21003.vmdl',
            target='fightbox_scope_runtime_camera',origin=Vector(0,0,-4096),angles=QAngle(0,0,0),
            resolution=2,start_enabled=true,unique_target=true,render_shadows=false,draw_3dskybox=false,solidity=1})end
        if not valid(camera)or not valid(screen)then return false end
        if screen.SetAbsScale then screen:SetAbsScale(config.lens:find('lens_small',1,true)and .72 or 1)end
        return true
    end
    ensureTarget()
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
    local self={enabled=nil,camera=camera,screen=screen,housing=housing}
    function self:Tick(owner,held,mode)
        local position=weapon:GetAbsOrigin()+RotatePosition(Vector(0,0,0),weapon:GetAngles(),offset)
        local angles=weapon:GetAngles()
        if not ensureTarget()then return end
        self.camera=camera;self.screen=screen
        local i=weapon:ScriptLookupAttachment('muzzle');local muzzle=weapon:GetAttachmentOrigin(i);local direction=weapon:GetAttachmentForward(i)
        local aim=muzzle+direction*800
        local localCamera=Vector(-p[2],profile.mechanics.optic.cameraX,p[3])
        local origin=weapon:GetAbsOrigin()+RotatePosition(Vector(0,0,0),weapon:GetAngles(),localCamera)
        camera:SetAbsOrigin(origin);local a=VectorToAngles(aim-origin);camera:SetAbsAngles(a.x,a.y,0)
        local up=weapon:GetUpVector()
        local roll=math.deg(math.atan2(up:Dot(camera:GetRightVector()),up:Dot(camera:GetUpVector())))
        camera:SetAbsAngles(a.x,a.y,roll)
        local avatar=valid(owner)and owner:GetHMDAvatar()
        local preview=weapon:Attribute_GetIntValue('weapon_optic_preview',0)==1
        local eye=valid(avatar)and avatar:GetAbsOrigin()
        local lens=position
        local active=preview or(held and mode==2 and eye and(eye-lens):Length()<24 and(lens-eye):Dot(direction)>0)
        active=active==true
        self.enabled=active
        -- Retain one render target for the map lifetime. Releasing/recreating
        -- active monitor targets is unsafe in the supported Alyx renderer.
        if active then
            screen:SetParent(weapon,'');screen:SetLocalOrigin(offset)
            -- Compose the monitor's 90-degree mount rotation in local space;
            -- adding 90 to world yaw tears the two planes apart when rolled.
            screen:SetLocalAngles(0,90,0)
        else
            screen:SetParent(nil,'');screen:SetAbsOrigin(Vector(0,0,-4096))
        end
    end
    function self:Cleanup()
        if valid(screen)then screen:SetParent(nil,'');screen:SetAbsOrigin(Vector(0,0,-4096))end
        for _,e in ipairs({reticle,housing})do if valid(e)then UTIL_Remove(e)end end
    end
    return self
end
return M
