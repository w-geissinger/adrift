import QtQuick
import QtQuick.Window
import org.kde.plasma.plasmoid
import org.kde.taskmanager as TaskManager
import org.kde.kwindowsystem
import "Adrift.js" as Adrift

// Adrift wallpaper. Plasma runs one copy per monitor; each copy computes the same motion
// from the wall clock, and the shader draws its own monitor's slice of one shared sky.
// The settings page keeps every monitor's settings identical, so the slices line up.
WallpaperItem {
    id: root

    readonly property var cfg: root.configuration

    // ---- Base values ----
    // The settings are multipliers of these. They are the look chosen on 2026-11-17, so every
    // multiplier's 1.0 means "that look" and the sliders have room both ways.
    readonly property real speedBase: 5.0          // times the per-layer speeds below
    readonly property real morphBaseSeconds: 600   // seconds per noise cell of shape change
    readonly property real nebulaBrightnessBase: 0.7
    readonly property real cloudEdgeStep: 0.18     // NebulaAmount 1.0 -> cloud edges 0.37..0.77
    readonly property real warpBase: 0.6           // NebulaWispiness 1.0 -> warp 0.6
    readonly property real starBrightnessBase: 2.4
    readonly property real starDensityBase: 1.5
    readonly property real starSizeBase: 0.6
    readonly property real mixRegionsBase: 16      // mix regions across the 38,400 px period (about 2,400 px each)

    // ---- Settings ----
    readonly property real speed: cfg.Speed * speedBase
    // At least 10 minutes: walkers replay every heading since refTime on start-up, so very
    // short intervals would make that replay (on the shell's GUI thread) slow.
    readonly property real epochLength: Math.max(10, cfg.TurnMinutes) * 60         // seconds per heading
    readonly property real turnRadians: Math.max(0, Math.min(180, cfg.TurnDegrees)) * Math.PI / 180
    readonly property real morphSeconds: morphBaseSeconds / Math.max(0.05, cfg.MorphSpeed)
    readonly property real paletteSeconds: Math.max(0.1, cfg.PaletteHours) * 3600
    readonly property real fadeSeconds: Math.max(0, Math.min(cfg.FadeHours, cfg.PaletteHours)) * 3600
    readonly property int fps: Math.max(1, Math.min(60, cfg.Fps))
    readonly property string paletteMode: Adrift.modeOf(cfg.PaletteMode)
    readonly property var paletteRows: Adrift.paletteRows(cfg.PaletteMode, cfg.Palette, cfg.CustomPalettes, cfg.ActivePalettes)
    // Effects (comets, galaxies, black hole discs) can use any palette, so the palette texture
    // holds the nebula's rows first and then every palette (built-in, then custom).
    readonly property var effectPalettes: Adrift.allPalettes(cfg.CustomPalettes)
    readonly property var textureRows: paletteRows.concat(effectPalettes)
    readonly property var bgRgb: Adrift.hexToRgb(cfg.Background)

    // The whole desktop and its monitors, in the same coordinates the shader uses. Every
    // wallpaper instance runs in the same shell process, so they all see the same list and
    // place comets and novas identically.
    readonly property var screenRects: {
        var s = Qt.application.screens, out = [];
        for (var i = 0; i < s.length; i++) out.push(Qt.rect(s[i].virtualX, s[i].virtualY, s[i].width, s[i].height));
        return out.length > 0 ? out : [Qt.rect(0, 0, 1920, 1080)];
    }
    readonly property rect desktopRect: {
        var x0 = 1e9, y0 = 1e9, x1 = -1e9, y1 = -1e9;
        for (var i = 0; i < screenRects.length; i++) {
            var r = screenRects[i];
            x0 = Math.min(x0, r.x); y0 = Math.min(y0, r.y);
            x1 = Math.max(x1, r.x + r.width); y1 = Math.max(y1, r.y + r.height);
        }
        return Qt.rect(x0, y0, x1 - x0, y1 - y0);
    }

    // Colour setting -> shader colour code: -1 natural, -2 random per object (the shader
    // picks), or a palette row. With h given, "random" is resolved here instead (comets).
    function colourCode(name, h) {
        if (!name || name === "natural") return -1;
        var all = effectPalettes, base = paletteRows.length;
        if (name === "random")
            return h === undefined ? -2 : base + Math.min(all.length - 1, Math.floor(h * all.length));
        for (var i = 0; i < all.length; i++) if (all[i].name === name) return base + i;
        return -1;
    }

    // Must match the shader's PERIOD and MORPH_PERIOD.
    readonly property real period: 38400
    readonly property real morphPeriod: 32

    // Motion is a function of time since this reference, so every monitor (and every
    // restart) agrees on the current positions.
    readonly property real refTime: Adrift.REF_TIME

    // Base drift speed of each layer in pixels per minute (times the Speed setting).
    // Nearer star layers move faster, for a little depth.
    readonly property var layerSpeeds: [1.2, 0.7, 1.3, 2.2]   // nebula, far, mid, near
    readonly property var layerSeeds: [11, 23, 37, 53]
    property var walkers: []
    // Refresh the palette rows in the same frame the palette texture changes (also while paused).
    onPaletteRowsChanged: updatePalette(Date.now() / 1000)
    // Walkers depend on the heading interval and turn size, so start over when those change.
    onEpochLengthChanged: walkers = []
    onTurnRadiansChanged: walkers = []

    // Small deterministic random generator (mulberry32).
    function makeRng(seed) {
        var a = seed >>> 0;
        return function() {
            a = (a + 0x6D2B79F5) >>> 0;
            var t = a;
            t = Math.imul(t ^ (t >>> 15), t | 1);
            t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
            return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
        };
    }

    // A walker drifts along a heading that changes by a random turn every epoch, blending
    // smoothly from one heading to the next. Its position is the exact integral of that
    // velocity, summed epoch by epoch from refTime.
    function makeWalker(seed) {
        var r = makeRng(seed * 2654435761);
        var w = { seed: seed, r: r, k: 0, cx: 0, cy: 0 };
        w.ang = r() * 2 * Math.PI;
        w.spd = 0.7 + 0.6 * r();
        w.ang2 = w.ang + (r() - 0.5) * 2 * turnRadians;
        w.spd2 = 0.7 + 0.6 * r();
        return w;
    }

    function advanceWalker(w, k) {
        if (k < w.k) {
            // The clock went backwards past a heading change: replay from the start so this
            // monitor agrees with any monitor that starts fresh now.
            var fresh = makeWalker(w.seed);
            for (var key in fresh) w[key] = fresh[key];
        }
        while (w.k < k) {
            w.cx += epochLength * (Math.cos(w.ang) * w.spd + Math.cos(w.ang2) * w.spd2) / 2;
            w.cy += epochLength * (Math.sin(w.ang) * w.spd + Math.sin(w.ang2) * w.spd2) / 2;
            w.ang = w.ang2;
            w.spd = w.spd2;
            w.ang2 = w.ang + (w.r() - 0.5) * 2 * turnRadians;
            w.spd2 = 0.7 + 0.6 * w.r();
            w.k++;
        }
    }

    function wrap(v, p) { return ((v % p) + p) % p; }

    // Offset in pixels (wrapped to the period) of walker w at time t.
    function walkerOffset(w, t, pxPerSec) {
        var e = (t - refTime) / epochLength;
        var k = Math.floor(e);
        advanceWalker(w, k);
        var f = e - k;
        var g = f * f * f - f * f * f * f / 2;   // integral of smoothstep from 0 to f
        var vx0 = Math.cos(w.ang) * w.spd, vy0 = Math.sin(w.ang) * w.spd;
        var vx1 = Math.cos(w.ang2) * w.spd2, vy1 = Math.sin(w.ang2) * w.spd2;
        var x = w.cx + epochLength * (vx0 * f + (vx1 - vx0) * g);
        var y = w.cy + epochLength * (vy0 * f + (vy1 - vy0) * g);
        return [wrap(x * pxPerSec, period), wrap(y * pxPerSec, period)];
    }

    // Shader uniforms, shared by both passes (names match the shader's uniform block).
    readonly property vector2d screenPos: Qt.vector2d(root.Screen.virtualX, root.Screen.virtualY)
    property vector4d neb
    property vector4d starsA
    property vector4d starsB
    property vector4d palCtl: Qt.vector4d(0, 0, 0, 1)
    readonly property vector4d bgColor: Qt.vector4d(bgRgb[0], bgRgb[1], bgRgb[2], 1)
    readonly property vector4d nebShape: {
        var amount = Math.max(0, Math.min(2.5, cfg.NebulaAmount));
        var lo = 0.55 - cloudEdgeStep * amount;
        return Qt.vector4d(lo, lo + 0.40, warpBase * Math.max(0, cfg.NebulaWispiness), 0);
    }
    readonly property vector4d starShape: Qt.vector4d(starDensityBase * Math.max(0, cfg.StarDensity),
                                                      starSizeBase * Math.max(0.1, cfg.StarSize),
                                                      Math.max(0, Math.min(8, cfg.Twinkle)),
                                                      Math.max(0.02, Math.min(16, cfg.TwinkleSpeed)))
    readonly property vector4d palMix: Qt.vector4d(paletteMode === "mix" ? 1 : 0,
                                                   Math.max(2, Math.min(40, Math.round(mixRegionsBase / Math.max(0.4, cfg.MixScale)))),
                                                   0, 0)
    // x: nebula star density (0 turns them off), y: twinkle frequency
    readonly property vector4d starExtra: Qt.vector4d(Math.max(0, cfg.NebulaStarDensity),
                                                      Math.max(0, Math.min(1, cfg.TwinkleFrequency)), 0, 0)

    // ---- Effects ----
    property real dayClock: 0
    readonly property vector4d fxNebula: Qt.vector4d(Math.max(0, cfg.DustLanes), Math.max(0, cfg.GlowPockets),
                                                     dayClock, paletteRows.length)
    readonly property vector4d fxObjects: Qt.vector4d(Math.max(0, cfg.Galaxies), Math.max(0.2, cfg.GalaxySize),
                                                      Math.max(0, cfg.GalaxyBrightness), colourCode(cfg.GalaxyColours))
    readonly property vector4d fxClusters: Qt.vector4d(Math.max(0, cfg.StarClusters), Math.max(0.2, cfg.ClusterSize),
                                                       Math.max(0, cfg.BlackHoles), Math.max(0.2, cfg.BlackHoleSize))
    readonly property vector4d fxColours: Qt.vector4d(colourCode(cfg.BlackHoleColours), effectPalettes.length,
                                                      (cfg.GalaxyTypes | 0) & 7,
                                                      Math.max(0, Math.min(2.5, cfg.GalaxyArms)))
    property vector4d comet0a
    property vector4d comet0b
    property vector4d comet1a
    property vector4d comet1b
    property vector4d nova0
    property vector4d nova1
    property vector4d nova2

    // Deterministic random numbers for an event slot, so every monitor agrees.
    function slotRng(slot, salt) { return makeRng((Math.imul(slot | 0, 0x9E3779B1) ^ salt) >>> 0); }

    function smooth01(a, b, x) {
        var u = Math.min(1, Math.max(0, (x - a) / (b - a)));
        return u * u * (3 - 2 * u);
    }

    // Where a line through (px, py) along (dx, dy) enters and leaves a rectangle grown by
    // pad on every side: [t0, t1] with t0 < 0 < t1 when the point is inside.
    function crossing(px, py, dx, dy, R, pad) {
        var t0 = -1e9, t1 = 1e9;
        var lo = [R.x - pad, R.y - pad], hi = [R.x + R.width + pad, R.y + R.height + pad];
        var pos = [px, py], dir = [dx, dy];
        for (var k = 0; k < 2; k++) {
            if (Math.abs(dir[k]) < 1e-9) continue;
            var a = (lo[k] - pos[k]) / dir[k], b = (hi[k] - pos[k]) / dir[k];
            t0 = Math.max(t0, Math.min(a, b));
            t1 = Math.min(t1, Math.max(a, b));
        }
        return [t0, t1];
    }

    // Comets: time is split into slots at least as long as one crossing, so at most two
    // comets (from neighbouring slots) are ever in flight: both always fit the shader's two
    // comet slots, and none is dropped or pops in. Each slot has a comet with a chance set by
    // the Comets setting (per hour; the slot length caps how many fit). A comet crosses from
    // just off one side of the desktop to just off the other in CometMinutes, along a line
    // through a random point on a random monitor, its tail pointing roughly backwards.
    function cometsAt(since) {
        var rate = Math.max(0, cfg.Comets), out = [];
        if (rate <= 0) return out;
        var D = Math.max(600, cfg.CometMinutes * 60), L = Math.max(1200, D);
        var chance = Math.min(1, rate * L / 3600);
        var size = Math.max(0.3, cfg.CometSize);
        for (var s = Math.floor((since - D - L) / L); s <= Math.floor(since / L); s++) {
            var rng = slotRng(s, 0x51ED27);
            if (rng() >= chance) continue;
            var start = s * L + rng() * L;
            var scr = screenRects[Math.min(screenRects.length - 1, Math.floor(rng() * screenRects.length))];
            var px = scr.x + scr.width * (0.2 + 0.6 * rng()), py = scr.y + scr.height * (0.2 + 0.6 * rng());
            var ang = rng() * 2 * Math.PI, turn = (rng() - 0.5) * 0.1, h = rng(), sz = rng();   // tail within ±3° of straight back
            var f = (since - start) / D;
            if (f < 0 || f > 1 || out.length >= 2) continue;
            var tail = (260 + 380 * sz) * size, head = (2.2 + 1.5 * sz) * size;
            var dx = Math.cos(ang), dy = Math.sin(ang), ta = ang + Math.PI + turn;
            // Start and end far enough off the desktop that the fades happen out of sight.
            var t = crossing(px, py, dx, dy, desktopRect, tail + 40 * head);
            var along = t[0] + (t[1] - t[0]) * f;
            var env = smooth01(0, 0.06, f) * (1 - smooth01(0.94, 1, f));
            out.push([Qt.vector4d(px + dx * along, py + dy * along, Math.cos(ta), Math.sin(ta)),
                      Qt.vector4d(tail, env * Math.max(0, cfg.CometBrightness), colourCode(cfg.CometColours, h), head)]);
        }
        return out;
    }

    // The middle star layer's offset at an earlier moment, for novas: worked out once per nova
    // with its own walker (the live walkers only move forward) and cached. The cache key
    // includes the motion settings, so changing them recomputes it.
    property var novaOffsets: ({})
    function midOffsetAt(sinceStart) {
        var key = Math.round(sinceStart) + ":" + speed + ":" + epochLength + ":" + turnRadians;
        if (novaOffsets[key] === undefined) {
            var w = makeWalker(layerSeeds[2]);
            novaOffsets[key] = walkerOffset(w, refTime + sinceStart, layerSpeeds[2] * speed / 60);
        }
        return novaOffsets[key];
    }
    function wrapSigned(v) { return wrap(v + period / 2, period) - period / 2; }

    // Novas: a nova brightens over 4 minutes, holds for 5, then fades to exactly nothing over
    // about 80 minutes while cooling. It drifts with the middle star layer the whole time, like
    // a star that flares up, so it never sits on one spot (OLED). Slots are at least half a
    // nova's life long, so at most three are ever alive at once: all fit the shader's three
    // nova slots. Each slot has a nova with a chance set by the Novas setting (per day).
    function novasAt(since, midNow) {
        var rate = Math.max(0, cfg.Novas), out = [];
        if (rate <= 0) return out;
        var rise = 240, hold = 300, tau = 1200, D = rise + hold + 4 * tau;
        var L = Math.max(1800, Math.ceil(D / 2));
        var chance = Math.min(1, rate * L / 86400);
        var floorE = Math.exp(-4);
        for (var s = Math.floor(since / L); s >= Math.floor((since - D - L) / L); s--) {
            var rng = slotRng(s, 0x2C1B3C);
            if (rng() >= chance) continue;
            var start = s * L + rng() * L;
            var scr = screenRects[Math.min(screenRects.length - 1, Math.floor(rng() * screenRects.length))];
            var x = scr.x + 60 + (scr.width - 120) * rng(), y = scr.y + 60 + (scr.height - 120) * rng();
            var age = since - start;
            if (age < 0 || age > D || out.length >= 3) continue;
            var decay = (Math.exp(-Math.max(0, age - rise - hold) / tau) - floorE) / (1 - floorE);
            var env = smooth01(0, rise, age) * Math.max(0, decay);
            var cool = Math.min(1, Math.max(0, (age - rise - hold) / (2 * tau)));
            // Stars draw a point W at W - offset, so as the offset grows the nova moves the
            // same way the middle stars do.
            var o0 = midOffsetAt(start);
            out.push(Qt.vector4d(x - wrapSigned(midNow[0] - o0[0]), y - wrapSigned(midNow[1] - o0[1]),
                                 env * Math.max(0, cfg.NovaBrightness), cool));
        }
        return out;
    }

    function updateEvents(since, midNow) {
        dayClock = wrap(since, 86400);
        var none = Qt.vector4d(0, 0, 0, 0);
        var c = cometsAt(since);
        comet0a = c.length > 0 ? c[0][0] : none; comet0b = c.length > 0 ? c[0][1] : none;
        comet1a = c.length > 1 ? c[1][0] : none; comet1b = c.length > 1 ? c[1][1] : none;
        var n = novasAt(since, midNow);
        // Keep the nova offset cache small: drop entries for novas long gone.
        var keys = Object.keys(novaOffsets);
        if (keys.length > 12) {
            var fresh = {};
            for (var i = 0; i < keys.length; i++)
                if (Number(keys[i].split(":")[0]) > since - 7200) fresh[keys[i]] = novaOffsets[keys[i]];
            novaOffsets = fresh;
        }
        nova0 = n.length > 0 ? n[0] : none;
        nova1 = n.length > 1 ? n[1] : none;
        nova2 = n.length > 2 ? n[2] : none;
    }

    function tick() {
        if (walkers.length === 0) {
            var ws = [];
            for (var i = 0; i < layerSeeds.length; i++) ws.push(makeWalker(layerSeeds[i]));
            walkers = ws;
        }
        var t = Date.now() / 1000;
        var o = [];
        for (var j = 0; j < walkers.length; j++)
            o.push(walkerOffset(walkers[j], t, layerSpeeds[j] * speed / 60));
        var since = t - refTime;
        neb = Qt.vector4d(o[0][0], o[0][1], wrap(since / morphSeconds, morphPeriod), wrap(since, 3600));
        starsA = Qt.vector4d(o[1][0], o[1][1], o[2][0], o[2][1]);
        starsB = Qt.vector4d(o[3][0], o[3][1], starBrightnessBase * cfg.StarBrightness,
                             nebulaBrightnessBase * cfg.NebulaBrightness);
        updatePalette(t);
        updateEvents(since, o[2]);
    }

    // Which palette rows the nebula uses: one, the current and next while taking turns, or
    // all of them for the shader to spread across the sky when mixing.
    function updatePalette(t) {
        var rows = paletteRows.length;
        if (paletteMode === "rotate" && rows > 1) {
            var r = Adrift.rotation(t, rows, paletteSeconds, fadeSeconds);
            palCtl = Qt.vector4d(r.index, r.next, r.blend, rows);
        } else {
            palCtl = Qt.vector4d(0, 0, 0, rows);
        }
    }

    // The palettes as a tiny texture: one row per palette, five texels per row. The nebula's
    // rows come first, then every palette for the effects.
    Item {
        id: paletteSource
        width: Adrift.PALETTE_SIZE
        height: Math.max(1, root.textureRows.length)
        Repeater {
            model: root.textureRows.length * Adrift.PALETTE_SIZE
            delegate: Rectangle {
                required property int index
                x: index % Adrift.PALETTE_SIZE
                y: Math.floor(index / Adrift.PALETTE_SIZE)
                width: 1
                height: 1
                color: {
                    var row = root.textureRows[Math.floor(index / Adrift.PALETTE_SIZE)];
                    return row ? row.colors[index % Adrift.PALETTE_SIZE] : "#000000";
                }
            }
        }
    }
    ShaderEffectSource {
        id: paletteTexture
        sourceItem: paletteSource
        hideSource: true
        smooth: false
        textureSize: Qt.size(paletteSource.width, paletteSource.height)
    }

    // Pass 1: the nebula, drawn at quarter resolution into a half-float texture.
    ShaderEffect {
        id: nebulaFx
        anchors.fill: parent
        property vector2d itemSize: Qt.vector2d(width, height)
        property vector2d screenPos: root.screenPos
        property vector4d neb: root.neb
        property vector4d starsA: root.starsA
        property vector4d starsB: root.starsB
        property vector4d bgColor: root.bgColor
        property vector4d nebShape: root.nebShape
        property vector4d starShape: root.starShape
        property vector4d palCtl: root.palCtl
        property vector4d palMix: root.palMix
        property vector4d starExtra: root.starExtra
        property vector4d fxNebula: root.fxNebula
        property vector4d fxObjects: root.fxObjects
        property vector4d fxClusters: root.fxClusters
        property vector4d fxColours: root.fxColours
        property vector4d comet0a: root.comet0a
        property vector4d comet0b: root.comet0b
        property vector4d comet1a: root.comet1a
        property vector4d comet1b: root.comet1b
        property vector4d nova0: root.nova0
        property vector4d nova1: root.nova1
        property vector4d nova2: root.nova2
        property variant paletteTex: paletteTexture
        fragmentShader: Qt.resolvedUrl("../shaders/nebula.frag.qsb")
    }
    ShaderEffectSource {
        id: nebulaTexture
        sourceItem: nebulaFx
        hideSource: true
        smooth: true
        format: ShaderEffectSource.RGBA16F
        textureSize: Qt.size(Math.max(1, Math.ceil(root.width / 4)), Math.max(1, Math.ceil(root.height / 4)))
    }

    // Pass 2: stars at full resolution on top of the scaled-up nebula.
    ShaderEffect {
        id: skyFx
        anchors.fill: parent
        property vector2d itemSize: Qt.vector2d(width, height)
        property vector2d screenPos: root.screenPos
        property vector4d neb: root.neb
        property vector4d starsA: root.starsA
        property vector4d starsB: root.starsB
        property vector4d bgColor: root.bgColor
        property vector4d nebShape: root.nebShape
        property vector4d starShape: root.starShape
        property vector4d palCtl: root.palCtl
        property vector4d palMix: root.palMix
        property vector4d starExtra: root.starExtra
        property vector4d fxNebula: root.fxNebula
        property vector4d fxObjects: root.fxObjects
        property vector4d fxClusters: root.fxClusters
        property vector4d fxColours: root.fxColours
        property vector4d comet0a: root.comet0a
        property vector4d comet0b: root.comet0b
        property vector4d comet1a: root.comet1a
        property vector4d comet1b: root.comet1b
        property vector4d nova0: root.nova0
        property vector4d nova1: root.nova1
        property vector4d nova2: root.nova2
        property variant nebulaTex: nebulaTexture
        property variant paletteTex: paletteTexture
        fragmentShader: Qt.resolvedUrl("../shaders/sky.frag.qsb")
    }

    // ---- Pausing ----
    // A monitor pauses (nothing changes, so nothing is redrawn) while it's hidden behind
    // windows, depending on the three Pause settings. On resume everything jumps to where it
    // would be by now, so motion stays in step with the other monitors.
    TaskManager.ActivityInfo { id: activityInfo }
    TaskManager.VirtualDesktopInfo { id: virtualDesktopInfo }
    TaskManager.TasksModel {
        id: visibleTasks
        // filterByVirtualDesktop + virtualDesktop rather than filterByCurrentVirtualDesktop,
        // which only exists from Plasma 6.7.
        filterByVirtualDesktop: true
        virtualDesktop: virtualDesktopInfo.currentDesktop
        filterByActivity: true
        filterByScreen: false            // windows straddling monitors still count where they cover
        filterHidden: true
        filterMinimized: true
        activity: activityInfo.currentActivity
        groupMode: TaskManager.TasksModel.GroupDisabled
    }
    Instantiator {
        id: windows
        model: visibleTasks
        delegate: QtObject {
            readonly property bool isWindow: model.IsWindow === true
            readonly property bool fullScreen: model.IsFullScreen === true
            readonly property bool maximized: model.IsMaximized === true
            readonly property rect geometry: model.Geometry
        }
    }

    property bool covered: false

    function containsPoint(r, x, y) {
        return x >= r.x && x < r.x + r.width && y >= r.y && y < r.y + r.height;
    }

    function updateCovered() {
        var sx = root.Screen.virtualX, sy = root.Screen.virtualY;
        var sw = root.Screen.width, sh = root.Screen.height;
        if (KWindowSystem.showingDesktop || sw <= 0 || sh <= 0) { covered = false; return; }
        var cx = sx + sw / 2, cy = sy + sh / 2;
        var rects = [];
        for (var i = 0; i < windows.count; i++) {
            var w = windows.objectAt(i);
            if (!w || !w.isWindow) continue;
            var g = w.geometry;
            if (g.width <= 0 || g.height <= 0) continue;
            // A fullscreen or maximized window counts for the monitor holding its centre.
            if (containsPoint(g, cx, cy)) {
                if ((cfg.PauseFullscreen && w.fullScreen) || (cfg.PauseMaximized && w.maximized)) {
                    covered = true; return;
                }
            }
            // With its own toggle off, a fullscreen or maximized window must not pause the
            // monitor through the coverage check either.
            if ((w.fullScreen && !cfg.PauseFullscreen) || (w.maximized && !cfg.PauseMaximized)) continue;
            rects.push(g);
        }
        covered = cfg.PauseCovered && rects.length > 0 && windowsCover(rects, sx, sy, sw, sh);
    }

    // Snapped/tiled layouts: true if the windows together cover the whole monitor, apart from
    // strips at most 4 px wide (at the edges or between windows). Any wider visible strip
    // would freeze on a still frame while paused, which is a static image on an OLED.
    // (Monitors with an always-visible panel therefore don't pause under snapped windows.)
    // Exact: every window edge splits the monitor into cells, and each cell's centre is
    // tested. Shrinking the monitor and growing each window by half the tolerance makes
    // edge strips and gaps between windows count the same.
    function windowsCover(rects, sx, sy, sw, sh) {
        var pad = 2;   // half of the 4 px tolerance
        var x0 = sx + pad, y0 = sy + pad, x1 = sx + sw - pad, y1 = sy + sh - pad;
        if (x1 <= x0 || y1 <= y0) return false;
        var boxes = [], xs = [x0, x1], ys = [y0, y1];
        for (var i = 0; i < rects.length; i++) {
            var r = rects[i];
            var bx0 = Math.max(r.x - pad, x0), bx1 = Math.min(r.x + r.width + pad, x1);
            var by0 = Math.max(r.y - pad, y0), by1 = Math.min(r.y + r.height + pad, y1);
            if (bx1 <= bx0 || by1 <= by0) continue;
            boxes.push([bx0, by0, bx1, by1]);
            xs.push(bx0, bx1);
            ys.push(by0, by1);
        }
        if (boxes.length === 0) return false;
        var num = function (a, b) { return a - b; };
        xs.sort(num);
        ys.sort(num);
        for (var yi = 0; yi + 1 < ys.length; yi++) {
            if (ys[yi + 1] <= ys[yi]) continue;
            var py = (ys[yi] + ys[yi + 1]) / 2;
            for (var xi = 0; xi + 1 < xs.length; xi++) {
                if (xs[xi + 1] <= xs[xi]) continue;
                var px = (xs[xi] + xs[xi + 1]) / 2, hit = false;
                for (var k = 0; k < boxes.length; k++) {
                    var b = boxes[k];
                    if (px > b[0] && px < b[2] && py > b[1] && py < b[3]) { hit = true; break; }
                }
                if (!hit) return false;
            }
        }
        return true;
    }
    // Re-check twice a second rather than wiring every model signal.
    Timer {
        interval: 500
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: root.updateCovered()
    }

    Timer {
        interval: Math.round(1000 / root.fps)
        running: !root.covered
        repeat: true
        triggeredOnStart: true
        onTriggered: root.tick()
    }
}
