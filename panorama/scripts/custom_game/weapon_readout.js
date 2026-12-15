(function () {
    "use strict";
    var root = $.GetContextPanel();
    function has(k) { return root.BHasClass(k) || root.BAscendantHasClass(k); }
    function signal(key, width) {
        var value = 0;
        for (var i = 0; i < width; i++) if (has(key + i)) value += (1 << i);
        return value;
    }
    function refresh() {
        var label = $("#Value");
        var n = signal("Value", 8), total = signal("Total", 10);
        if (has("Slot")) {
            var i = signal("Item", 6);
            var stock = ["", "ПП", "Дробовик", "Пистолет", "Мультитул"];
            label.text = i > 32 ? stock[i - 32] : (WeaponNames[i - 1] || {}).name + "\n" + n + " / ∞";
        } else if (has("Pages")) {
            label.text = (n ? "BLOODLINES    " + n + " / " + total : "ALYX") +
                "\n‹  Триггер     ·     Свободная рука     ·     Хват  ›";
        } else {
            label.text = n + " / " + (has("Unlimited") ? "∞" : total);
            root.SetHasClass("Empty", n === 0);
        }
        $.Schedule(0.08, refresh);
    }
    $.Schedule(0, refresh);
}());
