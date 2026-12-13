-- A non-interactive marker at the real loading port, not at the prop origin.
local M={}
local function valid(e)return e and not e:IsNull()end
function M.New(weapon,profile,parts,state)
    if profile.kind~='gun'then return nil end
    local panel=nil;local previous=nil;local parent=nil;local attachment=nil
    local self={}
    function self:Tick(held)
        local step=nil;local hovered=nil
        if held then
            local active=parts.active
            if active and active.drag and valid(active.entity)then
                hovered=active
                local role=active.definition.role
                if active.fullReached and(role=='pump'or role=='slide')then step='LetGo'
                else step=active.fullReached and 'End' or 'Held'end
            elseif parts.hover and valid(parts.hover.entity)then
                hovered=parts.hover
                local role=hovered.definition.role
                step=role=='cylinder'and'HoverCylinder'or(role=='ejector'and'HoverButton'or'Extract')
            elseif state.kind=='hinge'then
                if state.open==1 and state.rounds<profile.capacity then step='Round'
                elseif state.open==1 or state.rounds==0 then
                    hovered=parts.parts.hinge
                    step=state.open==1 and'CloseHinge'or'OpenHinge'
                end
            elseif state.kind=='tank'and(state.attached==0 or state.rounds==0)then step='Tank'
            elseif state.attached==0 and state.kind=='magazine'then step='Magazine'
            elseif state.kind=='crossbow'and state.chamber==0 then step=state.cocked==1 and'Bolt'or'String'
            elseif state.kind=='revolver'and state.open==1 then
                local button=parts.parts.ejector
                if state.spent>0 and button and valid(button.entity)then
                    step='HoverButton';hovered=button
                elseif state.rounds<profile.capacity then step='Round'
                else step='HoverCylinder';hovered=parts.parts.cylinder end
            elseif state.kind=='magazine'and state.rounds==0 and state.chamber==0 then
                step='Extract';hovered=parts.parts.magazine
            elseif(state.kind=='bolt'or state.kind=='pump')and state.open==1 then step='Round'
            elseif state.chamber==0 and(state.kind~='revolver'or state.rounds==0)and state.kind~='tank'then
                step=state.kind=='revolver'and'Cylinder'or'Cycle'
            end
        end
        if not step then
            if valid(panel)then UTIL_Remove(panel)end
            panel=nil
            parent=nil;attachment=nil
            previous=nil;return
        end
        if not valid(panel)then
            panel=SpawnEntityFromTableSynchronous('point_clientui_world_panel',{
                targetname=weapon:GetName()..'_reload_guide',origin=Vector(0,0,-4096),
                dialog_layout_name='file://{resources}/layout/custom_game/weapon_guide.xml',
                width=8,height=4,panel_dpi=48,orientation='1',horizontal_align='1',vertical_align='1',
                enabled=1,ignore_input=1,ignore_depth=true,interact_distance=0})
            if not valid(panel)then return end
            previous=nil;parent=nil;attachment=nil
            panel:IgnoreUserInput()
        end
        if previous~=step then
            if previous then panel:RemoveCSSClasses('Guide'..previous)end
            panel:AddCSSClasses('Guide'..step);previous=step
        end
        local target=weapon;local socket='reload'
        if hovered and valid(hovered.entity)then target=hovered.entity;socket='part_grip'end
        if step=='Round'and state.kind=='hinge'and parts.parts.hinge then
            target=parts.parts.hinge.entity;socket='part_socket'
        end
        if step=='Round'and state.kind=='revolver'then
            local part=parts.parts.cylinder
            if part and valid(part.entity)then target=part.entity;socket='part_grip'end
        end
        if step=='Cycle'or step=='Cylinder'or step=='String'then
            local role=step=='Cylinder'and'cylinder'or(step=='String'and'cocking'or(state.kind=='pump'and'pump'or(state.kind=='bolt'and'bolt'or'slide')))
            local part=parts.parts[role]
            if part and valid(part.entity)then
                target=part.entity;socket='part_grip'
            end
        end
        if target~=parent or socket~=attachment then
            panel:SetParent(target,socket);panel:SetLocalOrigin(Vector(0,0,0));panel:SetLocalAngles(0,0,0)
            parent=target;attachment=socket
        end
    end
    function self:Cleanup()if valid(panel)then UTIL_Remove(panel)end;panel=nil end
    return self
end
return M
