(function () {
    "use strict";
    function has(name) { var p = $.GetContextPanel(); return p.BHasClass(name) || p.BAscendantHasClass(name); }
    function number(prefix, bits) { var n = 0; for (var i = 0; i < bits; i++) if (has(prefix + i)) n += Math.pow(2, i); return n; }
    function tick() {
        var health = Math.min(120, number("EH", 8));
        $("#HP").text = "HP " + health + " / 120";
        $("#Fill").style.width = (100 * health / 120) + "%";
        $.GetContextPanel().SetHasClass("EnemyDead", health === 0);
        $("#Damage").text = "−" + number("ED", 16);
        $.Schedule(.05, tick);
    }
    $.Schedule(0, tick);
}());
