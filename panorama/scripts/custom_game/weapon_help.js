(function () {
    "use strict";
    function has(name) { var p = $.GetContextPanel(); return p.BHasClass(name) || p.BAscendantHasClass(name); }
    function signal(prefix, bits) { var value = 0; for (var i = 0; i < bits; i++) if (has(prefix + i)) value += Math.pow(2, i); return value; }
    var hints = ["READY", "SWING TO STRIKE", "PULL PIN", "LEVER HELD — RELEASE TO THROW", "FUSE RUNNING", "PRESS EJECTOR", "LOAD INDIVIDUAL ROUNDS", "CLOSE CYLINDER", "OPEN CYLINDER", "INSERT MAGAZINE", "INSERT FUEL TANK", "REPLACE EMPTY TANK", "DRAW STRING TO LATCH", "PLACE BOLT ON RAIL", "PUSH BOLT CLOSED", "RELEASE SLIDE", "PULL THEN PUSH FOREND", "OPEN BOLT", "RACK AND RELEASE SLIDE", "EJECT EMPTY MAGAZINE", "PUSH FOREND FORWARD", "LOAD SHOTGUN SHELLS", "OPEN HINGE", "CLOSE HINGE"];
    var instructions = {
        hinge: "Вторая рука управляет откидной частью.\nЗажми хват у метки и двигай контроллер.\nПосле возврата метка исчезнет.",
        melee: "Grip the handle, swing and hit the target.\nDrop and pick up with the other hand.\nThe torch also burns at its basket.",
        magazine: "Pull the magazine along its well and out.\nInsert a full magazine at the grip.\nPull and release the slide if the chamber is empty.\nLoose rounds can top up a detached magazine.",
        revolver: "Нажми кнопку перезарядки (Reload) на ведущем\nконтроллере, чтобы открыть барабан.\nПовторное нажатие закроет его.",
        pump: "Load shells at the receiver loading port.\nAfter firing: pull the fore-end back, then push forward.\nThe chamber stays empty until the complete cycle.",
        bolt: "Lift and pull the bolt back.\nInsert a round at the open receiver.\nPush the bolt forward and down before firing.",
        crossbow: "After firing, pull the string back until it latches.\nPlace a bolt lengthwise along the rail.\nThe Pyro bolt burns in flight.",
        tank: "Pull the fuel tank down and out.\nFit a full tank. Hold the trigger to spray.\nThe stream has a limited range.",
        grenade: "Pull the ring with your free hand.\nThe lever is still held in your palm.\nRelease to throw: fuse starts at lever release (3.5 s).\nYou can reinsert the pin before releasing the lever."
    };
    function mark(flags, bit, label) { return (Math.floor(flags / bit) % 2 ? "✓ " : "○ ") + label; }
    function name(index) { return index && WeaponNames[index - 1] ? WeaponNames[index - 1].name : "пусто"; }
    $("#PageHelp").text = "Свободная рука · триггер назад, хват вперёд.\nСтраница меняется, пока колесо открыто.";
    function tick() {
        var index = signal("WSelected", 5), weapon = WeaponNames[index] || WeaponNames[0], flags = signal("WProgress", 8);
        $("#Title").text = (index + 1) + ". " + weapon.name;
        $("#Status").text = has("WeaponSelected") ? hints[signal("WHint", 5)] : "GET THE SELECTED WEAPON";
        $("#Ammo").text = weapon.action === "melee" || weapon.action === "grenade" ? "" : "Loaded: " + signal("WRounds", 8) + "  |  Chamber: " + signal("WChamber", 1);
        var handling = weapon.action === "melee" || weapon.action === "grenade" || weapon.action === "revolver" ? "" :
            "Pick up with trigger, release, then trigger to fire.\nPut away with Alyx's weapon selector.\n";
        $("#Instructions").text = handling + instructions[weapon.action] + (weapon.optic ? (weapon.alternate ? "\nSCOPE 1 · зум у глаза. SCOPE 2 · увеличенная зона." : "\nЗум включается у глаза автоматически.") : "");
        $("#Checklist").text = weapon.action === "grenade" ? [mark(flags, 1, "Grip"), mark(flags, 64, "Pin"), mark(flags, 32, "Throw"), mark(flags, 128, "Explosion"), mark(flags, 16, "Hit")].join("   ") :
            (weapon.action === "melee" ? [mark(flags, 1, "Grip"), mark(flags, 16, "Hit"), mark(flags, 32, "Drop")].join("   ") :
             (weapon.action === "tank" ? [mark(flags, 1, "Grip"), mark(flags, 2, "Fire"), mark(flags, 4, "Load"), mark(flags, 16, "Hit")] :
              [mark(flags, 1, "Grip"), mark(flags, 2, "Fire"), mark(flags, 4, "Load"), mark(flags, 8, "Cycle"), mark(flags, 16, "Hit")]).join("   "));
        var page = signal("WBank", 3), pages = signal("WBanks", 3);
        var left = has("LeftPrimary");
        $("#WheelHelp").text = (left ? "Ведущая рука — левая." : "Ведущая рука — правая.") +
            " Удерживай выбор оружия.\nНаведи на значок и отпусти. Центр — убрать.";
        $("#BackpackHelp").text = has("UnlimitedSupply") ?
            "∞  В этой сцене запас не кончается.\n" +
            (left ? "Правую" : "Левую") + " руку за плечо. Сожми хват." :
            "Выбери предмет Bloodlines в колесе.\nВ этой сцене рюкзак пополняется автоматически.";
        $("#Progress").text = signal("WCompleted", 5) + " / " + WeaponNames.length + " tested";
        $("#Page").text = page ? "Bloodlines   " + page + " / " + pages + "     •     4 места" :
            (pages ? "Alyx     •     Bloodlines × " + pages : "Подбери оружие со стола");
        $("#Holsters").text = "Сожми пустую руку у бедра, чтобы достать.\n" +
            "Л  ·  " + name(signal("WHipL", 5)) + "       П  ·  " + name(signal("WHipR", 5));
        $.Schedule(0.05, tick);
    }
    $.Schedule(0, tick);
}());
