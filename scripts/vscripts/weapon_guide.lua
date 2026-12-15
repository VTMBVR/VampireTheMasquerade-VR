-- A non-interactive marker at the real loading port, not at the prop origin.
local M={}
local function valid(e)return e and not e:IsNull()end
function M.New(weapon,profile,parts,state)
    if profile.kind~='gun'then return nil end
    local panel=nil;local previous=nil;local parent=nil;local attachment=nil
    local self={}
    local stage=0
    local hands=require('weapon_hands')
    function self:Tick(held)
        local step=nil;local hovered=nil
        if held then
            local active=parts.active
            local _,side=hands.HandFor(weapon)
            local item=side~=nil and hands.Held(1-side)
            local carrying=valid(item)and item:Attribute_GetIntValue('weapon_ammo_kind',0)==2
            local canFeed=state.rounds<profile.capacity-1 or (state.open==1 and state.chamber==0)
            local wrong=carrying and (item:Attribute_GetIntValue('weapon_ammo_caliber',0)~=profile.mechanics.caliberId or
                profile.mechanics.ammoKind~='round')
            if active and active.drag and valid(active.entity)then
                hovered=active
                local role=active.definition.role
                if active.fullReached and(role=='pump'or role=='slide')then step='LetGo'
                else step=active.fullReached and 'End' or 'Held'end
            elseif wrong then step='Mismatch'
            elseif carrying and state.kind=='revolver'then
                if state.rounds>=profile.capacity then step='Full'
                else step=state.open==1 and 'Round'or 'Cylinder'end
            elseif carrying and state.kind=='pump'then
                if canFeed then step='Round'
                elseif state.needsCycle==1 then step='FreeHand';hovered=parts.parts.pump
                else step='Full'end
            elseif carrying and (state.kind=='bolt'or state.kind=='hinge')and state.open==1 then step='Round'
            elseif state.kind=='revolver'and state.open==0 and
                (state.rounds==0 or (parts.hover and parts.hover.definition.role=='cylinder'))then
                step='Cylinder'
            elseif parts.hover and valid(parts.hover.entity)then
                hovered=parts.hover
                local role=hovered.definition.role
                if role=='cylinder'then step='HoverCylinder'
                elseif role=='ejector'then step='HoverButton'
                elseif role=='magazine'or role=='tank'then step='Extract'
                elseif role=='hinge'then step=state.open==1 and'CloseHinge'or'OpenHinge'
                else step='Cycle'end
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
                if state.rounds<profile.capacity then step='Round'
                else step='HoverCylinder';hovered=parts.parts.cylinder end
            elseif state.kind=='magazine'and state.rounds==0 and state.chamber==0 then
                step='Extract';hovered=parts.parts.magazine
            elseif state.kind=='pump'and state.ammo==0 then step='Round'
            elseif (state.kind=='bolt'or state.kind=='pump')and state.open==1 and canFeed then step='Round'
            elseif state.chamber==0 and(state.kind~='revolver'or state.rounds==0)and state.kind~='tank'then
                step=state.kind=='revolver'and'Cylinder'or'Cycle'
            end
        end
        local waiting=held and state.cooldown and state.cooldown>=.35 and state.nextShot>Time()
        if waiting and not step then step='Wait'end
        if not step then
            if valid(panel)and previous then
                panel:AddCSSClasses('GuideHidden')
                panel:RemoveCSSClasses('Guide'..previous)
                panel:SetParent(nil,'');panel:SetAbsOrigin(Vector(0,0,-4096))
                if stage>0 then panel:RemoveCSSClasses('Wait'..stage);stage=0 end
            end
            parent=nil;attachment=nil;previous=nil;return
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
            panel:RemoveCSSClasses('GuideHidden')
            panel:AddCSSClasses('Guide'..step);previous=step
        end
        local progress=waiting and math.min(5,math.max(1,math.ceil(5*(1-(state.nextShot-Time())/state.cooldown))))or 0
        if stage~=progress then
            if stage>0 then panel:RemoveCSSClasses('Wait'..stage)end
            if progress>0 then panel:AddCSSClasses('Wait'..progress)end
            stage=progress
        end
        local target=weapon;local socket=step=='Wait'and'hand_attachment'or'reload'
        if hovered and valid(hovered.entity)then target=hovered.entity;socket='part_grip'end
        if step=='Round'and state.kind=='hinge'and parts.parts.hinge then
            target=parts.parts.hinge.entity;socket='part_socket'
        end
        if step=='Round'and state.kind=='revolver'then
            local part=parts.parts.cylinder
            if part and valid(part.entity)then target=part.entity;socket='part_grip'end
        end
        if not hovered and(step=='Cycle'or step=='Cylinder'or step=='String')then
            local role=step=='Cylinder'and'cylinder'or(step=='String'and'cocking'or(state.kind=='pump'and'pump'or(state.kind=='bolt'and'bolt'or'slide')))
            local part=parts.parts[role]
            if part and valid(part.entity)then
                target=part.entity;socket='part_grip'
            end
        end
        local offset=step=='Round'and parts:PortOffset()
        if offset then target=weapon;socket=''end
        if target~=parent or socket~=attachment then
            panel:SetParent(target,socket);panel:SetLocalOrigin(offset or Vector(0,0,0));panel:SetLocalAngles(0,0,0)
            parent=target;attachment=socket
        end
    end
    function self:Cleanup()if valid(panel)then UTIL_Remove(panel)end;panel=nil end
    return self
end
return M
