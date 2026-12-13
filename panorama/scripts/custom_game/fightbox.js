var FightboxUI = (function () {
    "use strict";
    var lastClick = -1;
    function has(name) { var p = $.GetContextPanel(); return p.BHasClass(name) || p.BAscendantHasClass(name); }
    function signal(prefix, bits) {
        var panel = $.GetContextPanel(), value = 0;
        for (var i = 0; i < bits; i++) if (has(prefix + i)) value += Math.pow(2, i);
        return value;
    }
    function action(index) {
        var weapon = WeaponNames[signal("WSelected", 5)];
        if (index === 8 && (!weapon || !weapon.alternate || !has("WeaponSelected"))) return;
        if (index === 7 && weapon && (weapon.kind === "melee" || weapon.kind === "grenade")) return;
        $.DispatchEvent("ClientUI_FireOutput", $.GetContextPanel(), index);
    }
    function hit(x, y) {
        var root = $.GetContextPanel(), origin = root.GetPositionWithinWindow();
        var ids = ["Spawn", "Clear", "Combat", "Weapon", "Previous", "Next", "Ammo", "Mode", "Grip"];
        for (var i = 0; i < ids.length; i++) {
            var p = $("#" + ids[i]), pos = p.GetPositionWithinWindow();
            var left = pos.x - origin.x, top = pos.y - origin.y;
            if (p.visible && x >= left && y >= top && x < left + p.actuallayoutwidth && y < top + p.actuallayoutheight) return p;
        }
        return null;
    }
    function tick() {
        var root = $.GetContextPanel(), count = signal("FCount", 3);
        $("#TargetCount").text = "Targets: " + count + " / 4";
        $("#CombatLabel").text = "COMBAT: " + (has("CombatOn") ? "ON" : "OFF");
        var selected = signal("WSelected", 5), weapon = WeaponNames[selected] || WeaponNames[0];
        var hints = ["READY", "SWING TO STRIKE", "PULL PIN", "LEVER HELD", "FUSE RUNNING", "PUSH EJECTOR", "LOAD ROUNDS", "CLOSE CYLINDER", "OPEN CYLINDER", "INSERT MAGAZINE", "INSERT FUEL TANK", "CHANGE TANK", "COCK CROSSBOW", "PLACE BOLT", "CLOSE BOLT", "RELEASE SLIDE", "CYCLE FOREND", "OPEN BOLT", "RACK SLIDE", "EJECT EMPTY MAG", "PUSH FOREND", "LOAD SHELLS", "OPEN HINGE", "CLOSE HINGE"];
        $("#MechanicStatus").text = has("WeaponSelected") ? (hints[signal("WHint", 5)] || "") : "GET SELECTED WEAPON";
        $("#GripLabel").text = "GRIP: " + ["NATURAL", "TILT IN", "TILT OUT"][signal("WGrip", 2)];
        $("#WeaponName").text = (selected + 1) + "/" + WeaponNames.length + "   " + weapon.name + (weapon.edition === "patch" ? "  [PATCH]" : "");
        var ranged = weapon.kind === "gun" || weapon.kind === "bolt" || weapon.kind === "flame";
        $("#AmmoLabel").text = ranged ? "AMMUNITION" : "NO AMMO NEEDED";
        $("#Ammo").SetHasClass("Unavailable", !ranged);
        $("#Mode").SetHasClass("Unavailable", !weapon.alternate || !has("WeaponSelected"));
        $("#WeaponMode").text = (weapon.optic ? "SCOPE " : (weapon.alternate === "Zoom_Out_Loop" ? "PRECISION " : (weapon.alternate ? "MODE " : "AMMO "))) +
            (weapon.alternate ? (has("WeaponSelected") ? signal("WMode", 2) : "--") : "") + (ranged ? "  " + (has("WeaponSelected") ? signal("WAmmo", 8) : "--") + "/" + weapon.capacity : "--");
        if (!ranged) $("#WeaponMode").text = weapon.kind === "grenade" ? "FUSE: 3.5 SEC" : "SWING TO STRIKE";
        $("#MenuHint").text = has("WeaponHeld") ? "Release the weapon before replacing it." :
            (has("Full") ? "Four targets are active. Clear the arena to start again." :
             (ranged ? "Инвентарь и рюкзак — на стенде у стола." :
              (weapon.kind === "grenade" ? "Pull pin with free hand. Releasing the lever starts the fuse." : "Grip the handle. Swing to strike.")));
        $("#Pointer").style.position = (signal("FX", 11) - 7) + "px " + (signal("FY", 11) - 7) + "px 0px";
        if (has("ClickReady") && $("#Spawn").actuallayoutwidth) {
            var sequence = signal("FSequence", 8);
            if (sequence !== lastClick) {
                lastClick = sequence;
                var down = hit(signal("FDownX", 11) - 32, signal("FDownY", 11) - 32);
                var up = hit(signal("FUpX", 11) - 32, signal("FUpY", 11) - 32);
                if (down && down === up) {
                    $.Msg("[FIGHTBOX] UI_CLICK " + up.id);
                    $.DispatchEvent("Activated", up, "mouse");
                }
                $.DispatchEvent("ClientUI_FireOutput", root, 4);
            }
        }
        $.Schedule(0.03, tick);
    }
    $.Schedule(0.0, tick);
    return {Action: action};
}());
