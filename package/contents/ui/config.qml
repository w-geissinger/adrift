import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
import org.kde.kquickcontrols as KQuickControls
import org.kde.plasma.workspace.dbus as DBus
import "Adrift.js" as Adrift

// Adrift's settings page (Desktop and Wallpaper → Adrift). Plasma stores wallpaper settings per
// monitor; this page keeps them identical on every monitor running Adrift, so the sky stays
// continuous across screens.
Kirigami.FormLayout {
    id: page

    // Provided by Plasma's wallpaper settings dialog.
    property var configDialog
    property var wallpaperConfiguration
    // Tells the dialog there are unsaved changes that aren't in a cfg_ value yet (a palette
    // name being typed), so Apply lights up and closing asks first.
    signal configurationChanged()

    // Defaults: must match contents/config/main.xml.
    readonly property var defaults: ({
        Speed: 1.0, TurnMinutes: 30, TurnDegrees: 57, MorphSpeed: 1.0,
        NebulaBrightness: 1.0, NebulaAmount: 1.0, NebulaWispiness: 1.0, NebulaStarDensity: 2.45,
        StarBrightness: 1.0, StarDensity: 0.7, StarSize: 1.0,
        Twinkle: 3.0, TwinkleSpeed: 6.9, TwinkleFrequency: 0.01,
        Background: "#000000", PaletteMode: "mix", Palette: "Orion",
        CustomPalettes: "[]", ActivePalettes: "", PaletteHours: 5.0, FadeHours: 2.0, MixScale: 1.2,
        DustLanes: 1.0, GlowPockets: 1.0,
        Galaxies: 1.0, GalaxySize: 1.0, GalaxyBrightness: 1.0, GalaxyColours: "natural", GalaxyTypes: 7, GalaxyArms: 1.0,
        StarClusters: 1.0, ClusterSize: 1.0,
        BlackHoles: 0.5, BlackHoleSize: 1.0, BlackHoleColours: "natural",
        Comets: 0.5, CometMinutes: 25, CometSize: 1.0, CometBrightness: 1.0, CometColours: "natural",
        Novas: 4, NovaBrightness: 1.0,
        PauseFullscreen: true, PauseMaximized: true, PauseCovered: true, Fps: 5
    })
    // Settings that name a palette (kept in step when a custom palette is renamed or deleted).
    readonly property var colourKeys: ["GalaxyColours", "BlackHoleColours", "CometColours"]
    readonly property var keys: Object.keys(defaults)

    // ---- Settings bound to Plasma's config (cfg_<Key>) ----
    property alias cfg_Speed: speed.value
    property alias cfg_TurnMinutes: turnMinutes.value
    property alias cfg_TurnDegrees: turnDegrees.value
    property alias cfg_MorphSpeed: morphSpeed.value
    property alias cfg_NebulaBrightness: nebulaBrightness.value
    property alias cfg_NebulaAmount: nebulaAmount.value
    property alias cfg_NebulaWispiness: nebulaWispiness.value
    property alias cfg_StarBrightness: starBrightness.value
    property alias cfg_StarDensity: starDensity.value
    property alias cfg_StarSize: starSize.value
    property alias cfg_Twinkle: twinkle.value
    property alias cfg_TwinkleSpeed: twinkleSpeed.value
    property alias cfg_NebulaStarDensity: nebulaStarDensity.value
    property alias cfg_TwinkleFrequency: twinkleFrequency.value
    property string cfg_Background
    property string cfg_PaletteMode
    property string cfg_Palette
    property string cfg_CustomPalettes
    property string cfg_ActivePalettes
    property alias cfg_PaletteHours: paletteHours.value
    property alias cfg_FadeHours: fadeHours.value
    property alias cfg_MixScale: mixScale.value
    property alias cfg_DustLanes: dustLanes.value
    property alias cfg_GlowPockets: glowPockets.value
    property alias cfg_Galaxies: galaxies.value
    property alias cfg_GalaxySize: galaxySize.value
    property alias cfg_GalaxyBrightness: galaxyBrightness.value
    property alias cfg_GalaxyColours: galaxyColours.value
    property int cfg_GalaxyTypes: 7
    property alias cfg_GalaxyArms: galaxyArms.value
    property alias cfg_StarClusters: starClusters.value
    property alias cfg_ClusterSize: clusterSize.value
    property alias cfg_BlackHoles: blackHoles.value
    property alias cfg_BlackHoleSize: blackHoleSize.value
    property alias cfg_BlackHoleColours: blackHoleColours.value
    property alias cfg_Comets: comets.value
    property alias cfg_CometMinutes: cometMinutes.value
    property alias cfg_CometSize: cometSize.value
    property alias cfg_CometBrightness: cometBrightness.value
    property alias cfg_CometColours: cometColours.value
    property alias cfg_Novas: novas.value
    property alias cfg_NovaBrightness: novaBrightness.value
    property alias cfg_PauseFullscreen: pauseFullscreen.checked
    property alias cfg_PauseMaximized: pauseMaximized.checked
    property alias cfg_PauseCovered: pauseCovered.checked
    property alias cfg_Fps: fps.value

    // ---- Keeping every monitor's settings the same ----
    // Plasma stores wallpaper settings per monitor. When this page opens it loads the settings
    // of a monitor already running Adrift (so switching another monitor to Adrift picks up the
    // shared settings instead of its own stale ones). On Apply it copies only the settings that
    // were changed here to every monitor running Adrift.

    property var loadedValues: ({})   // cfg_ values as the page opened, before any changes

    // The D-Bus module only sends arguments wrapped in its own types, with a tuple signature;
    // plain JS strings or a bare "s" signature send nothing.
    property DBus.string scriptArg
    property DBus.dbusMessage scriptMessage

    function runPlasmaScript(script, onReply) {
        scriptArg = script;
        scriptMessage.service = "org.kde.plasmashell";
        scriptMessage.path = "/PlasmaShell";
        scriptMessage.iface = "org.kde.PlasmaShell";
        scriptMessage.member = "evaluateScript";
        scriptMessage.arguments = [scriptArg];
        scriptMessage.signature = "(s)";
        DBus.SessionBus.asyncCall(scriptMessage, function (reply) {
            if (onReply) onReply(replyText(reply));
        }, function (reply) {
            var e = reply && reply.error ? reply.error : reply;
            console.warn("Adrift: Plasma script failed:", e && e.name ? e.name : "", e && e.message ? e.message : String(e));
        });
    }

    // The D-Bus reply wraps the script's printed output; dig the string out.
    function replyText(r) {
        if (r === undefined || r === null) return "";
        if (typeof r === "string") return r;
        if (Array.isArray(r)) return r.length > 0 ? replyText(r[0]) : "";
        if (r.value !== undefined) return replyText(r.value);
        if (r.arguments !== undefined) return replyText(r.arguments);
        return String(r);
    }

    // Convert a value read back from the config file (often a string) to the key's type.
    function typed(key, raw) {
        var d = defaults[key];
        if (raw === undefined || raw === null) return undefined;
        if (typeof d === "boolean") return raw === true || String(raw).toLowerCase() === "true";
        if (typeof d === "number") {
            var n = parseFloat(raw);
            return isNaN(n) ? undefined : n;
        }
        return String(raw);
    }

    function loadSharedSettings() {
        var script =
            "var keys = " + JSON.stringify(keys) + ", out = null;\n" +
            "desktops().forEach(function (d) {\n" +
            "    if (out || d.wallpaperPlugin !== '" + Adrift.PLUGIN_ID + "') return;\n" +
            "    d.currentConfigGroup = ['Wallpaper', '" + Adrift.PLUGIN_ID + "', 'General'];\n" +
            "    out = {};\n" +
            "    keys.forEach(function (k) { out[k] = d.readConfig(k); });\n" +
            "});\n" +
            "print(JSON.stringify(out));";
        runPlasmaScript(script, function (text) {
            var lines = text.trim().split("\n");
            var shared = Adrift.parseJson(lines[lines.length - 1], null);
            if (!shared) return;   // no monitor runs Adrift yet: keep this page's values
            for (var i = 0; i < keys.length; i++) {
                var k = keys[i], v = typed(k, shared[k]);
                // Keys never written read back empty; leave those as loaded.
                if (v === undefined || (shared[k] === "" && typeof defaults[k] !== "string")) continue;
                if (shared[k] === "" && (k === "PaletteMode" || k === "Palette" || k === "Background"
                                         || colourKeys.indexOf(k) >= 0)) continue;
                if (page["cfg_" + k] !== v) page["cfg_" + k] = v;
            }
        });
    }

    Component.onCompleted: {
        var snap = {};
        for (var i = 0; i < keys.length; i++) snap[keys[i]] = page["cfg_" + keys[i]];
        loadedValues = snap;
        loadSharedSettings();
    }

    function saveConfig() {
        var changed = {}, any = false;
        for (var i = 0; i < keys.length; i++) {
            var k = keys[i], v = page["cfg_" + k];
            if (String(v) !== String(loadedValues[k])) { changed[k] = v; any = true; }
        }
        if (!any) return;
        // Values are embedded as JSON, so palette names with quotes can't break the script.
        runPlasmaScript(
            "var v = " + JSON.stringify(changed) + ";\n" +
            "desktops().forEach(function (d) {\n" +
            "    if (d.wallpaperPlugin !== '" + Adrift.PLUGIN_ID + "') return;\n" +
            "    d.currentConfigGroup = ['Wallpaper', '" + Adrift.PLUGIN_ID + "', 'General'];\n" +
            "    for (var k in v) d.writeConfig(k, v[k]);\n" +
            "    d.reloadConfig();\n" +
            "});", null);
        var snap = {};
        for (var j = 0; j < keys.length; j++) snap[keys[j]] = page["cfg_" + keys[j]];
        loadedValues = snap;
    }

    // Everything back to defaults, except your palettes (they stay, but leave the selection).
    function resetDefaults() {
        for (var i = 0; i < keys.length; i++)
            if (keys[i] !== "CustomPalettes") page["cfg_" + keys[i]] = defaults[keys[i]];
    }

    // ---- Palettes ----
    readonly property string mode: Adrift.modeOf(cfg_PaletteMode)
    readonly property var customList: Adrift.customPalettes(cfg_CustomPalettes)
    readonly property var allList: Adrift.BUILTIN_PALETTES.concat(customList)
    // Ticked palettes for "take turns" and "mix". An empty setting means all built-ins.
    readonly property var activeNames: Adrift.activeNames(cfg_ActivePalettes)
    // The palette single mode shows: the setting if it exists, otherwise the first built-in.
    readonly property string selectedName: {
        for (var i = 0; i < allList.length; i++) if (allList[i].name === cfg_Palette) return cfg_Palette;
        return Adrift.BUILTIN_PALETTES[0].name;
    }

    function isChosen(name) {
        return mode === "single" ? name === selectedName : activeNames.indexOf(name) >= 0;
    }

    // Choosing a palette: in single mode it becomes the one shown; otherwise it's ticked or
    // unticked (the last ticked one can't be unticked).
    function choose(name, on) {
        if (mode === "single") { if (on) cfg_Palette = name; return; }
        var a = activeNames.slice(), i = a.indexOf(name);
        if (on && i < 0) a.push(name);
        if (!on && i >= 0) {
            if (a.length === 1) return;
            a.splice(i, 1);
        }
        // Store "all built-ins and nothing else" as the empty default, so it round-trips.
        var b = Adrift.builtinNames();
        var isDefault = a.length === b.length && b.every(function (n) { return a.indexOf(n) >= 0; });
        cfg_ActivePalettes = isDefault ? "" : JSON.stringify(a);
    }

    function cannotUnchoose(name) {
        return mode !== "single" && activeNames.length === 1 && activeNames[0] === name;
    }

    function uniqueName(base, skipIndex) {
        // "natural" and "random" are reserved: effect colour settings use them as values.
        var taken = Adrift.builtinNames().concat(["natural", "random"]);
        for (var i = 0; i < customList.length; i++) if (i !== skipIndex) taken.push(customList[i].name);
        if (taken.indexOf(base) < 0) return base;
        for (var n = 2; ; n++) if (taken.indexOf(base + " " + n) < 0) return base + " " + n;
    }

    function writeCustom(list) { cfg_CustomPalettes = JSON.stringify(list); }

    function addPalette(fromColors, baseName) {
        var list = customList.slice();
        var name = uniqueName(baseName, -1);
        list.push({ name: name, colors: fromColors.slice() });
        writeCustom(list);
        choose(name, true);
    }

    function setCustomColor(index, slot, color) {
        var list = JSON.parse(JSON.stringify(customList));
        list[index].colors[slot] = color.toString().substr(0, 7);
        writeCustom(list);
    }

    function renameCustom(index, newName) {
        var list = JSON.parse(JSON.stringify(customList));
        if (index < 0 || index >= list.length) return;
        var oldName = list[index].name;
        var name = uniqueName(newName.trim() || "My palette", index);
        if (name === oldName) return;
        list[index].name = name;
        writeCustom(list);
        if (cfg_Palette === oldName) cfg_Palette = name;
        for (var c = 0; c < colourKeys.length; c++)
            if (page["cfg_" + colourKeys[c]] === oldName) page["cfg_" + colourKeys[c]] = name;
        var a = Adrift.parseJson(cfg_ActivePalettes, null);
        if (Array.isArray(a) && a.indexOf(oldName) >= 0) {
            a[a.indexOf(oldName)] = name;
            cfg_ActivePalettes = JSON.stringify(a);
        }
    }

    function removeCustom(index) {
        var list = customList.slice();
        var name = list[index].name;
        list.splice(index, 1);
        writeCustom(list);
        if (cfg_Palette === name) cfg_Palette = Adrift.BUILTIN_PALETTES[0].name;
        for (var c = 0; c < colourKeys.length; c++)
            if (page["cfg_" + colourKeys[c]] === name) page["cfg_" + colourKeys[c]] = "natural";
        var a = Adrift.parseJson(cfg_ActivePalettes, null);
        if (Array.isArray(a) && a.indexOf(name) >= 0) {
            a.splice(a.indexOf(name), 1);
            if (a.length === 0) a = [Adrift.BUILTIN_PALETTES[0].name];
            cfg_ActivePalettes = JSON.stringify(a);
        }
    }

    // "Take turns" status, refreshed every 20 seconds while the page is open.
    property string rotationStatus: ""
    function updateRotationStatus() {
        var rows = Adrift.paletteRows("rotate", cfg_Palette, cfg_CustomPalettes, cfg_ActivePalettes);
        if (rows.length < 2) { rotationStatus = "Showing " + rows[0].name + " (tick at least two palettes to take turns)."; return; }
        var hold = Math.max(0.1, paletteHours.value) * 3600, fade = Math.max(0, Math.min(fadeHours.value, paletteHours.value)) * 3600;
        var r = Adrift.rotation(Date.now() / 1000, rows.length, hold, fade);
        var now = rows[r.index].name, next = rows[r.next].name;
        if (r.blend > 0.01)
            rotationStatus = "Fading from " + now + " into " + next + ", done in " + Adrift.formatDuration(r.secondsLeft) + ".";
        else
            rotationStatus = "Showing now: " + now + " · next: " + next + " in " + Adrift.formatDuration(Math.max(0, r.secondsLeft - fade)) + ".";
    }
    Timer {
        interval: 20000
        running: page.mode === "rotate"
        repeat: true
        triggeredOnStart: true
        onTriggered: page.updateRotationStatus()
    }
    onCfg_ActivePalettesChanged: updateRotationStatus()
    onCfg_PaletteHoursChanged: updateRotationStatus()
    onCfg_FadeHoursChanged: updateRotationStatus()
    onCfg_CustomPalettesChanged: updateRotationStatus()
    onModeChanged: updateRotationStatus()

    // ---- Plain-language hints, worked out from this desktop's monitors ----
    // Every monitor runs in the same shell, so this is the same desktop the wallpaper draws.
    readonly property var screenRects: {
        var s = Qt.application.screens, out = [];
        for (var i = 0; i < s.length; i++) out.push({ w: s[i].width, h: s[i].height });
        return out.length > 0 ? out : [{ w: 1920, h: 1080 }];
    }
    readonly property real screenArea: screenRects.reduce(function (a, r) { return a + r.w * r.h; }, 0)
    readonly property real widestScreen: screenRects.reduce(function (a, r) { return Math.max(a, r.w); }, 0)

    function fmtNumber(n) { return n >= 10 ? Math.round(n).toString() : n >= 1 ? n.toFixed(1) : n.toFixed(2); }
    function fmtDuration(sec) {
        if (sec < 90) return Math.max(1, Math.round(sec)) + " s";
        if (sec < 5400) return Math.round(sec / 60) + " min";
        return Number((sec / 3600).toFixed(1)) + " h";
    }
    // Objects placed on cells of `cell` px with chance amount * perAmount (capped at 1).
    // Must match the shader's cell sizes and chances.
    function onScreenHint(amount, cell, perAmount) {
        if (amount <= 0) return "";
        var n = screenArea / (cell * cell) * Math.min(1, amount * perAmount);
        if (n >= 0.95) return "about " + fmtNumber(n) + " on your screens at a time";
        return "one on your screens about " + Math.max(1, Math.round(n * 100)) + "% of the time";
    }
    function everyHint(perSecond) { return perSecond > 0 ? "about one every " + fmtDuration(1 / perSecond) : ""; }

    // A slider with its value shown beside it. Snaps to stepSize itself instead of using
    // Slider.stepSize, which makes Breeze draw a tick mark for every step.
    component ValueSlider: RowLayout {
        property alias value: slider.value
        property alias from: slider.from
        property alias to: slider.to
        property real stepSize: 0.05
        property string suffix: "×"
        property int decimals: 2
        property real displayScale: 1    // shown value = value × displayScale (100 for a percentage)
        property string fromText: ""     // shown instead of the number at the far left, e.g. "Off"
        property string hint: ""         // plain-language meaning of the value, shown after it
        signal moved()
        QQC2.Slider {
            id: slider
            Layout.preferredWidth: Kirigami.Units.gridUnit * 14
            onMoved: {
                var snapped = from + Math.round((value - from) / parent.stepSize) * parent.stepSize;
                value = Math.min(to, Math.max(from, Number(snapped.toFixed(6))));
                parent.moved();
            }
        }
        QQC2.Label {
            text: (fromText !== "" && slider.value <= slider.from) ? fromText
                : (slider.value * displayScale).toFixed(decimals) + suffix
            Layout.minimumWidth: Kirigami.Units.gridUnit * 3
        }
        QQC2.Label {
            visible: text !== ""
            text: (fromText !== "" && slider.value <= slider.from) ? "" : parent.hint
            opacity: 0.7
            font: Kirigami.Theme.smallFont
        }
    }

    // A slider for a small fraction on a log scale, so rare values get as much room as common
    // ones: it spans 10^-decades .. 1 (100%), and the far left means 0 (fromText).
    component FractionSlider: RowLayout {
        id: fs
        property real value: 1
        property real decades: 4
        property string fromText: "Never"
        property string hint: ""
        signal moved()
        function posOf(v) { return v <= 0 ? 0 : Math.max(0, Math.min(1, (Math.log(v) / Math.LN10 + decades) / decades)); }
        function valueOf(p) { return p <= 0.002 ? 0 : Math.pow(10, decades * p - decades); }
        function percentText(v) {
            var pct = v * 100;
            if (pct >= 10) return pct.toFixed(0) + "%";
            if (pct >= 1) return Number(pct.toFixed(1)) + "%";
            return Number(pct.toPrecision(2)) + "%";
        }
        QQC2.Slider {
            id: fsSlider
            Layout.preferredWidth: Kirigami.Units.gridUnit * 14
            from: 0
            to: 1
            value: fs.posOf(fs.value)
            onMoved: {
                fs.value = Number(fs.valueOf(value).toPrecision(2));
                // Dragging breaks the binding; restore it so loaded or reset values still show.
                value = Qt.binding(function () { return fs.posOf(fs.value); });
                fs.moved();
            }
        }
        QQC2.Label {
            text: fs.value <= 0 ? fs.fromText : fs.percentText(fs.value)
            Layout.minimumWidth: Kirigami.Units.gridUnit * 3
        }
        QQC2.Label {
            visible: text !== ""
            text: fs.value <= 0 ? "" : fs.hint
            opacity: 0.7
            font: Kirigami.Theme.smallFont
        }
    }

    // Colour choice for an effect: natural colours, a random palette per object, or one
    // palette. The value is "natural", "random" or a palette name.
    component ColourChoice: QQC2.ComboBox {
        id: cc
        property string value: "natural"
        readonly property var options: ["natural", "random"].concat(page.allList.map(function (p) { return p.name; }))
        model: ["Natural colours", "Random palette for each"].concat(page.allList.map(function (p) { return "Palette: " + p.name; }))
        currentIndex: Math.max(0, options.indexOf(value))
        // A new model resets the index; point it back at the stored value.
        onModelChanged: currentIndex = Qt.binding(function () { return Math.max(0, cc.options.indexOf(cc.value)); })
        onActivated: function (index) { cc.value = cc.options[index]; }
    }

    // A small read-only colour swatch for built-in palettes.
    component Swatch: Rectangle {
        implicitWidth: Kirigami.Units.gridUnit * 1.4
        implicitHeight: Kirigami.Units.gridUnit * 1.4
        radius: Kirigami.Units.smallSpacing
        border.color: Kirigami.Theme.disabledTextColor
        border.width: 1
    }

    // ---------------- Motion ----------------
    Kirigami.Separator { Kirigami.FormData.isSection: true; Kirigami.FormData.label: "Motion" }
    ValueSlider { id: speed; Kirigami.FormData.label: "Drift speed:"; from: 0.1; to: 3; stepSize: 0.05
        hint: "clouds take about " + page.fmtDuration(page.widestScreen / (6 * Math.max(0.01, value)) * 60) + " to cross your widest screen" }
    QQC2.SpinBox {
        id: turnMinutes
        Kirigami.FormData.label: "Change direction every:"
        from: 10; to: 720
        textFromValue: function (v) { return v + " min"; }
        valueFromText: function (t) { return parseInt(t); }
    }
    ValueSlider { id: turnDegrees; Kirigami.FormData.label: "Largest turn:"; from: 0; to: 180; stepSize: 1; suffix: "°"; decimals: 0 }
    ValueSlider { id: morphSpeed; Kirigami.FormData.label: "Cloud shape change:"; from: 0.1; to: 3; stepSize: 0.05
        hint: "shapes change noticeably over about " + page.fmtDuration(600 / Math.max(0.05, value)) }

    // ---------------- Nebula ----------------
    Kirigami.Separator { Kirigami.FormData.isSection: true; Kirigami.FormData.label: "Nebula" }
    ValueSlider { id: nebulaBrightness; Kirigami.FormData.label: "Brightness:"; from: 0; to: 3; stepSize: 0.05 }
    ValueSlider { id: nebulaAmount; Kirigami.FormData.label: "Amount of cloud:"; from: 0; to: 2.5; stepSize: 0.05 }
    ValueSlider { id: nebulaWispiness; Kirigami.FormData.label: "Wispiness:"; from: 0; to: 4; stepSize: 0.05 }
    ValueSlider { id: nebulaStarDensity; Kirigami.FormData.label: "Nebula star density:"; from: 0; to: 5; stepSize: 0.05; fromText: "Off" }
    QQC2.Label {
        text: "Young stars that appear only inside the thicker clouds and drift with them. All the way left turns them off."
        font: Kirigami.Theme.smallFont
        opacity: 0.7
        wrapMode: Text.Wrap
        Layout.maximumWidth: Kirigami.Units.gridUnit * 24
    }
    ValueSlider { id: dustLanes; Kirigami.FormData.label: "Dust lanes:"; from: 0; to: 2; stepSize: 0.05; fromText: "Off" }
    ValueSlider { id: glowPockets; Kirigami.FormData.label: "Glowing pockets:"; from: 0; to: 2; stepSize: 0.05; fromText: "Off" }
    QQC2.Label {
        text: "Dust lanes are dark streaks winding through the clouds. Glowing pockets are patches of cloud that slowly brighten and dim, as if lit from inside."
        font: Kirigami.Theme.smallFont
        opacity: 0.7
        wrapMode: Text.Wrap
        Layout.maximumWidth: Kirigami.Units.gridUnit * 24
    }

    // ---------------- Stars ----------------
    Kirigami.Separator { Kirigami.FormData.isSection: true; Kirigami.FormData.label: "Stars" }
    ValueSlider { id: starBrightness; Kirigami.FormData.label: "Brightness:"; from: 0; to: 2.5; stepSize: 0.05 }
    ValueSlider { id: starDensity; Kirigami.FormData.label: "Density:"; from: 0; to: 1.5; stepSize: 0.05 }
    ValueSlider { id: starSize; Kirigami.FormData.label: "Size:"; from: 0.5; to: 2.5; stepSize: 0.05 }
    ValueSlider { id: twinkle; Kirigami.FormData.label: "Twinkle depth:"; from: 0; to: 6; stepSize: 0.05
        hint: value < 0.3 ? "barely dims" : value < 0.95 ? "dims partly" : value <= 1.05 ? "fades out fully" : "fades out fully and stays dim longer" }
    ValueSlider { id: twinkleSpeed; Kirigami.FormData.label: "Twinkle speed:"; from: 0.05; to: 14; stepSize: 0.05
        hint: "each twinkle lasts about " + page.fmtDuration(3600 / (720 * Math.max(0.02, value))) + "–" + page.fmtDuration(3600 / Math.max(1, 120 * Math.max(0.02, value))) }
    FractionSlider { id: twinkleFrequency; Kirigami.FormData.label: "Twinkle frequency:"
        hint: "each star twinkles about every " + page.fmtDuration(3600 / (420 * Math.max(0.02, twinkleSpeed.value)) / Math.max(1e-4, value)) }
    QQC2.Label {
        text: "Depth: how far a star dims (0 = steady, 1 = fades out fully, higher = stays dim longer). Speed: how quickly each twinkle passes (1 = about 5–30 seconds). Frequency: how often a star twinkles, on a log scale (100% = constantly, 1% = rare glints, far left = never)."
        font: Kirigami.Theme.smallFont
        opacity: 0.7
        wrapMode: Text.Wrap
        Layout.maximumWidth: Kirigami.Units.gridUnit * 24
    }

    // ---------------- Deep sky ----------------
    Kirigami.Separator { Kirigami.FormData.isSection: true; Kirigami.FormData.label: "Deep sky" }
    ValueSlider { id: galaxies; Kirigami.FormData.label: "Galaxies:"; from: 0; to: 8; stepSize: 0.05; fromText: "Off"
        hint: page.onScreenHint(value, 1600, 0.12) }
    ValueSlider { id: galaxySize; Kirigami.FormData.label: "Galaxy size:"; from: 0.3; to: 3; stepSize: 0.05; enabled: galaxies.value > 0
        hint: "about " + Math.round(60 * value) + "–" + Math.round(160 * value) + " px across" }
    ValueSlider { id: galaxyBrightness; Kirigami.FormData.label: "Galaxy brightness:"; from: 0.1; to: 3; stepSize: 0.05; enabled: galaxies.value > 0 }
    ColourChoice { id: galaxyColours; Kirigami.FormData.label: "Galaxy colours:"; enabled: galaxies.value > 0 }
    GridLayout {
        Kirigami.FormData.label: "Galaxy kinds:"
        Kirigami.FormData.labelAlignment: Qt.AlignTop
        enabled: galaxies.value > 0
        columns: 3
        Repeater {
            model: ["Spiral", "Elliptical", "Lenticular"]
            delegate: QQC2.CheckBox {
                required property string modelData
                required property int index
                text: modelData
                checked: (page.cfg_GalaxyTypes & (1 << index)) !== 0
                onToggled: page.cfg_GalaxyTypes = checked ? (page.cfg_GalaxyTypes | (1 << index))
                                                          : (page.cfg_GalaxyTypes & ~(1 << index))
            }
        }
    }
    ValueSlider { id: galaxyArms; Kirigami.FormData.label: "Spiral arm fullness:"; from: 0.2; to: 2.5; stepSize: 0.05; enabled: galaxies.value > 0 }
    ValueSlider { id: starClusters; Kirigami.FormData.label: "Star clusters:"; from: 0; to: 8; stepSize: 0.05; fromText: "Off"
        hint: page.onScreenHint(value, 1280, 0.12) }
    ValueSlider { id: clusterSize; Kirigami.FormData.label: "Cluster size:"; from: 0.3; to: 3; stepSize: 0.05; enabled: starClusters.value > 0
        hint: "about " + Math.round(90 * value) + "–" + Math.round(290 * value) + " px across" }
    ValueSlider { id: blackHoles; Kirigami.FormData.label: "Black holes:"; from: 0; to: 10; stepSize: 0.05; fromText: "Off"
        hint: page.onScreenHint(value, 3840, 0.05) }
    ValueSlider { id: blackHoleSize; Kirigami.FormData.label: "Black hole size:"; from: 0.3; to: 3; stepSize: 0.05; enabled: blackHoles.value > 0
        hint: "about " + Math.round(65 * value) + "–" + Math.round(120 * value) + " px wide" }
    ColourChoice { id: blackHoleColours; Kirigami.FormData.label: "Disc colours:"; enabled: blackHoles.value > 0 }
    QQC2.Label {
        text: "Each spiral gets its own arm fullness, from a few thin arms to broad arms filling the disc; the slider shifts that range. Galaxies turn slowly (one to three turns a day) and drift with the far stars. Clusters drift with the middle stars. Black holes are rare: they bend the light of everything behind them."
        font: Kirigami.Theme.smallFont
        opacity: 0.7
        wrapMode: Text.Wrap
        Layout.maximumWidth: Kirigami.Units.gridUnit * 24
    }

    // ---------------- Events ----------------
    Kirigami.Separator { Kirigami.FormData.isSection: true; Kirigami.FormData.label: "Events" }
    ValueSlider { id: comets; Kirigami.FormData.label: "Comets per hour:"; from: 0; to: 3; stepSize: 0.05; suffix: ""; fromText: "Off"
        // At most one comet starts per crossing time (see main.qml), so the rate is capped.
        hint: page.everyHint(Math.min(value / 3600, 1 / Math.max(1200, cometMinutes.value * 60)))
              + (value / 3600 > 1 / Math.max(1200, cometMinutes.value * 60) ? " (capped by the crossing time)" : "") }
    ValueSlider { id: cometMinutes; Kirigami.FormData.label: "Comet crossing time:"; from: 12; to: 120; stepSize: 1; suffix: " min"; decimals: 0; enabled: comets.value > 0 }
    ValueSlider { id: cometSize; Kirigami.FormData.label: "Comet size:"; from: 0.3; to: 3; stepSize: 0.05; enabled: comets.value > 0
        hint: "tail about " + Math.round(260 * value) + "–" + Math.round(640 * value) + " px long" }
    ValueSlider { id: cometBrightness; Kirigami.FormData.label: "Comet brightness:"; from: 0.1; to: 3; stepSize: 0.05; enabled: comets.value > 0 }
    ColourChoice { id: cometColours; Kirigami.FormData.label: "Comet colours:"; enabled: comets.value > 0 }
    ValueSlider { id: novas; Kirigami.FormData.label: "Novas per day:"; from: 0; to: 32; stepSize: 0.5; suffix: ""; decimals: 1; fromText: "Off"
        hint: page.everyHint(value / 86400) }
    ValueSlider { id: novaBrightness; Kirigami.FormData.label: "Nova brightness:"; from: 0.1; to: 3; stepSize: 0.05; enabled: novas.value > 0 }
    QQC2.Label {
        text: "Comets glide across the whole desktop, at most one starting per crossing time, so long crossings mean fewer comets. A nova brightens over a few minutes, then fades over about an hour while cooling from blue-white to orange."
        font: Kirigami.Theme.smallFont
        opacity: 0.7
        wrapMode: Text.Wrap
        Layout.maximumWidth: Kirigami.Units.gridUnit * 24
    }

    // ---------------- Colours ----------------
    Kirigami.Separator { Kirigami.FormData.isSection: true; Kirigami.FormData.label: "Colours" }
    RowLayout {
        Kirigami.FormData.label: "Background:"
        QQC2.ComboBox {
            id: backgroundPreset
            model: Adrift.BACKGROUNDS.map(function (b) { return b.name; }).concat(["Custom"])
            currentIndex: {
                for (var i = 0; i < Adrift.BACKGROUNDS.length; i++)
                    if (Adrift.BACKGROUNDS[i].color.toLowerCase() === (page.cfg_Background || "").toLowerCase()) return i;
                return Adrift.BACKGROUNDS.length;
            }
            onActivated: function (index) {
                if (index < Adrift.BACKGROUNDS.length) page.cfg_Background = Adrift.BACKGROUNDS[index].color;
            }
        }
        KQuickControls.ColorButton {
            showAlphaChannel: false
            dialogTitle: "Background colour"
            color: page.cfg_Background || "#000000"
            onAccepted: function (c) { page.cfg_Background = c.toString().substr(0, 7); }
        }
    }

    QQC2.ComboBox {
        Kirigami.FormData.label: "Palettes:"
        textRole: "text"
        valueRole: "value"
        model: [
            { text: "One palette", value: "single" },
            { text: "Take turns over time", value: "rotate" },
            { text: "Mix across the sky", value: "mix" }
        ]
        currentIndex: Math.max(0, Adrift.MODES.indexOf(page.mode))
        onActivated: function (index) { page.cfg_PaletteMode = Adrift.MODES[index]; }
    }
    QQC2.Label {
        text: page.mode === "single" ? "Pick the palette to show."
            : page.mode === "rotate" ? "Ticked palettes take turns, one at a time."
            : "Each ticked palette gets its own regions of the sky, which drift and blend with the clouds."
        font: Kirigami.Theme.smallFont
        opacity: 0.7
        wrapMode: Text.Wrap
        Layout.maximumWidth: Kirigami.Units.gridUnit * 24
    }
    QQC2.Label {
        visible: page.mode === "rotate"
        text: page.rotationStatus
        wrapMode: Text.Wrap
        Layout.maximumWidth: Kirigami.Units.gridUnit * 24
    }
    ValueSlider {
        id: paletteHours; visible: page.mode === "rotate"
        Kirigami.FormData.label: "Each palette lasts:"; from: 0.5; to: 24; stepSize: 0.5; suffix: " h"; decimals: 1
        onMoved: page.updateRotationStatus()
    }
    ValueSlider {
        id: fadeHours; visible: page.mode === "rotate"
        Kirigami.FormData.label: "Fade between palettes:"; from: 0; to: Math.max(0.5, paletteHours.value); stepSize: 0.25; suffix: " h"; decimals: 2
        onMoved: page.updateRotationStatus()
    }
    ValueSlider {
        id: mixScale; visible: page.mode === "mix"
        Kirigami.FormData.label: "Region size:"; from: 0.4; to: 2.4; stepSize: 0.05
        hint: "regions about " + Math.round(38400 / Math.max(2, Math.min(40, Math.round(16 / Math.max(0.4, value))))) + " px across"
    }

    // Every palette, built-in first, then yours. The button on the left picks (one palette)
    // or ticks (take turns / mix). Built-ins can be copied into editable palettes.
    ColumnLayout {
        Kirigami.FormData.label: "Built-in:"
        Kirigami.FormData.labelAlignment: Qt.AlignTop
        Repeater {
            model: Adrift.BUILTIN_PALETTES
            delegate: RowLayout {
                id: builtinRow
                required property var modelData
                QQC2.RadioButton {
                    visible: page.mode === "single"
                    checked: page.isChosen(builtinRow.modelData.name)
                    onToggled: page.choose(builtinRow.modelData.name, checked)
                }
                QQC2.CheckBox {
                    visible: page.mode !== "single"
                    checked: page.isChosen(builtinRow.modelData.name)
                    enabled: !page.cannotUnchoose(builtinRow.modelData.name)
                    onToggled: page.choose(builtinRow.modelData.name, checked)
                }
                Repeater {
                    model: Adrift.PALETTE_SIZE
                    delegate: Swatch {
                        required property int index
                        color: builtinRow.modelData.colors[index]
                    }
                }
                QQC2.Label { text: builtinRow.modelData.name; Layout.minimumWidth: Kirigami.Units.gridUnit * 7 }
                QQC2.ToolButton {
                    icon.name: "edit-copy"
                    text: "Copy to edit"
                    display: QQC2.AbstractButton.IconOnly
                    QQC2.ToolTip.text: text
                    QQC2.ToolTip.visible: hovered
                    onClicked: page.addPalette(builtinRow.modelData.colors, builtinRow.modelData.name + " (custom)")
                }
            }
        }
    }

    ColumnLayout {
        Kirigami.FormData.label: "Yours:"
        Kirigami.FormData.labelAlignment: Qt.AlignTop
        QQC2.Label {
            visible: page.customList.length === 0
            text: "None yet. Add one, or copy a built-in palette."
            opacity: 0.7
        }
        Repeater {
            // Driven by the count, not the list, so renaming or recolouring a palette updates
            // its row in place instead of rebuilding every row (which would eat the next click).
            model: page.customList.length
            delegate: RowLayout {
                id: paletteRow
                required property int index
                readonly property var pal: page.customList[index]
                    || { name: "", colors: ["#000000", "#000000", "#000000", "#000000", "#000000"] }
                QQC2.RadioButton {
                    visible: page.mode === "single"
                    checked: page.isChosen(paletteRow.pal.name)
                    onToggled: page.choose(paletteRow.pal.name, checked)
                }
                QQC2.CheckBox {
                    visible: page.mode !== "single"
                    checked: page.isChosen(paletteRow.pal.name)
                    enabled: !page.cannotUnchoose(paletteRow.pal.name)
                    onToggled: page.choose(paletteRow.pal.name, checked)
                }
                Repeater {
                    model: Adrift.PALETTE_SIZE
                    delegate: KQuickControls.ColorButton {
                        required property int index
                        showAlphaChannel: false
                        dialogTitle: Adrift.COLOUR_ROLES[index] + " colour"
                        color: paletteRow.pal.colors[index]
                        onAccepted: function (c) { page.setCustomColor(paletteRow.index, index, c); }
                    }
                }
                QQC2.TextField {
                    text: paletteRow.pal.name
                    Layout.minimumWidth: Kirigami.Units.gridUnit * 7
                    onTextEdited: page.configurationChanged()
                    onEditingFinished: {
                        page.renameCustom(paletteRow.index, text);
                        // Show the name the palette actually has (a taken or empty name is refused).
                        text = Qt.binding(function () { return paletteRow.pal.name; });
                    }
                }
                QQC2.ToolButton {
                    icon.name: "edit-delete"
                    text: "Delete palette"
                    display: QQC2.AbstractButton.IconOnly
                    QQC2.ToolTip.text: text
                    QQC2.ToolTip.visible: hovered
                    onClicked: page.removeCustom(paletteRow.index)
                }
            }
        }
        QQC2.Button {
            icon.name: "list-add"
            text: "Add palette"
            onClicked: page.addPalette(Adrift.BUILTIN_PALETTES[0].colors, "My palette")
        }
        QQC2.Label {
            text: "Each palette's five colours, left to right: shadow (thin cloud and haze), main, secondary and accent (the cloud body sweeps across these three), and the bright cores."
            font: Kirigami.Theme.smallFont
            opacity: 0.7
            wrapMode: Text.Wrap
            Layout.maximumWidth: Kirigami.Units.gridUnit * 24
        }
    }

    // ---------------- Pausing & performance ----------------
    Kirigami.Separator { Kirigami.FormData.isSection: true; Kirigami.FormData.label: "Pausing and performance" }
    QQC2.CheckBox { id: pauseFullscreen; Kirigami.FormData.label: "Pause a monitor when:"; text: "A fullscreen app covers it" }
    QQC2.CheckBox { id: pauseMaximized; text: "A maximized window covers it" }
    QQC2.CheckBox { id: pauseCovered; text: "Snapped or tiled windows cover all of it" }
    QQC2.SpinBox { id: fps; Kirigami.FormData.label: "Redraws per second:"; from: 1; to: 30 }

    Kirigami.Separator { Kirigami.FormData.isSection: true }
    QQC2.Button {
        icon.name: "edit-undo"
        text: "Reset settings to defaults (keeps your palettes)"
        onClicked: page.resetDefaults()
    }
    QQC2.Label {
        text: "Settings apply to every monitor running Adrift when you press Apply."
        font: Kirigami.Theme.smallFont
        opacity: 0.7
    }
}
