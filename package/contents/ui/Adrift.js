.pragma library
// Shared by main.qml (the wallpaper) and config.qml (its settings page).

// Must match "Id" in metadata.json. Plasma stores each monitor's settings under this name.
var PLUGIN_ID = "io.github.w-geissinger.adrift";

// Motion and palette timing are functions of time since this moment, so every monitor (and
// every restart) agrees.
var REF_TIME = Date.UTC(2026, 0, 1) / 1000;

// Number of colours in a palette, in shader order:
// shadow (thin cloud and haze), main, secondary, accent (the cloud body ranges across these
// three), cores (the brightest, densest parts).
var PALETTE_SIZE = 5;
var COLOUR_ROLES = ["Shadow", "Main", "Secondary", "Accent", "Cores"];

// Built-in palettes. Keep at most MAX_ROWS - (custom count) rows in use at once.
var BUILTIN_PALETTES = [
    { name: "Orion",        colors: ["#0b1033", "#1f3a8a", "#6a2c91", "#b0306e", "#ffb37a"] },
    { name: "Emerald Veil", colors: ["#04201f", "#0e5a57", "#1f8a6a", "#3fb0b5", "#e6f2a0"] },
    { name: "Carina",       colors: ["#2a0712", "#7a1430", "#a8325a", "#d0703a", "#ffd9a0"] },
    { name: "Ice Giant",    colors: ["#070d2e", "#1a2f7a", "#1f6fa3", "#6fb6d9", "#e8f4ff"] },
    { name: "Aurora",       colors: ["#06231a", "#0f6b4a", "#3d1f7a", "#b03a9a", "#b9ffd9"] },
    { name: "Ember",        colors: ["#240a05", "#6e2410", "#a3402a", "#7a2459", "#ffd48a"] },
    { name: "Pillars",      colors: ["#0c1a1c", "#1d4a4f", "#5a4a2a", "#9a7a3a", "#ffe2a8"] },
    { name: "Silver Dust",  colors: ["#0e1118", "#2b3242", "#48506a", "#6e7896", "#eef2ff"] }
];

// The palette texture has one row per palette in use; cap it so the texture stays tiny.
var MAX_ROWS = 32;

// Background presets. All are very dark so OLED pixels stay (nearly) off.
var BACKGROUNDS = [
    { name: "True black (best for OLED)", color: "#000000" },
    { name: "Deep space",                 color: "#010103" },
    { name: "Midnight blue",              color: "#02040c" },
    { name: "Dusk violet",                color: "#05020a" },
    { name: "Deep teal",                  color: "#010607" }
];

var MODES = ["single", "rotate", "mix"];

function builtinNames() {
    var out = [];
    for (var i = 0; i < BUILTIN_PALETTES.length; i++) out.push(BUILTIN_PALETTES[i].name);
    return out;
}

// Parse a JSON string, returning `fallback` if it's empty or invalid.
function parseJson(text, fallback) {
    if (!text) return fallback;
    try {
        var v = JSON.parse(text);
        return v === null || v === undefined ? fallback : v;
    } catch (e) {
        return fallback;
    }
}

function isHex(c) { return typeof c === "string" && /^#[0-9a-fA-F]{6}$/.test(c); }

function hexToRgb(hex) {
    if (!isHex(hex)) return [0, 0, 0];
    return [parseInt(hex.substr(1, 2), 16) / 255, parseInt(hex.substr(3, 2), 16) / 255,
            parseInt(hex.substr(5, 2), 16) / 255];
}

function rgbToHex(rgb) {
    var s = "#";
    for (var i = 0; i < 3; i++) {
        var v = Math.max(0, Math.min(255, Math.round(rgb[i] * 255)));
        s += (v < 16 ? "0" : "") + v.toString(16);
    }
    return s;
}

function mixHex(a, b, t) {
    var x = hexToRgb(a), y = hexToRgb(b);
    return rgbToHex([x[0] + (y[0] - x[0]) * t, x[1] + (y[1] - x[1]) * t, x[2] + (y[2] - x[2]) * t]);
}

// Widen an older three-colour palette [main, secondary, cores] to the five-colour layout.
function widen(c) {
    return [mixHex("#000000", c[0], 0.35), c[0], c[1], mixHex(c[1], c[2], 0.35), c[2]];
}

// User palettes from the CustomPalettes setting, keeping only well-formed entries.
function customPalettes(json) {
    var list = parseJson(json, []), out = [];
    if (!Array.isArray(list)) return out;
    for (var i = 0; i < list.length; i++) {
        var p = list[i];
        if (!p || typeof p.name !== "string" || p.name.length === 0 || !Array.isArray(p.colors)) continue;
        var c = p.colors;
        if (c.length === 3 && c.every(isHex)) c = widen(c);
        if (c.length !== PALETTE_SIZE || !c.every(isHex)) continue;
        out.push({ name: p.name, colors: c.slice() });
    }
    return out;
}

function allPalettes(customJson) {
    return BUILTIN_PALETTES.concat(customPalettes(customJson));
}

// Names ticked for "take turns" and "mix". An empty or unreadable setting means all built-ins.
function activeNames(activeJson) {
    var active = parseJson(activeJson, null);
    return Array.isArray(active) ? active : builtinNames();
}

function modeOf(mode) { return MODES.indexOf(mode) >= 0 ? mode : "single"; }

// The palettes the wallpaper uses, in order: one for "single", the ticked ones otherwise
// (built-ins first, then custom). Never empty.
function paletteRows(mode, selected, customJson, activeJson) {
    var all = allPalettes(customJson), out = [], i;
    if (modeOf(mode) === "single") {
        for (i = 0; i < all.length; i++) if (all[i].name === selected) return [all[i]];
        return [all[0]];
    }
    var active = activeNames(activeJson);
    for (i = 0; i < all.length && out.length < MAX_ROWS; i++)
        if (active.indexOf(all[i].name) >= 0) out.push(all[i]);
    return out.length > 0 ? out : [all[0]];
}

function smoothstep(a, b, x) {
    if (b <= a) return x < a ? 0 : 1;
    var t = Math.min(1, Math.max(0, (x - a) / (b - a)));
    return t * t * (3 - 2 * t);
}

// "Take turns": each palette holds for paletteSeconds and blends into the next over the
// last fadeSeconds of its slot. Returns the current and next row, the blend, and the
// seconds until the next palette has fully taken over.
function rotation(nowSec, count, paletteSeconds, fadeSeconds) {
    var since = nowSec - REF_TIME;
    var ph = since / paletteSeconds, slot = Math.floor(ph);
    var fade = Math.min(fadeSeconds, paletteSeconds) / paletteSeconds;
    var index = ((slot % count) + count) % count;
    return {
        index: index,
        next: (index + 1) % count,
        blend: count > 1 ? smoothstep(1 - fade, 1.0, ph - slot) : 0,
        secondsLeft: (slot + 1 - ph) * paletteSeconds
    };
}

function formatDuration(seconds) {
    var m = Math.max(0, Math.round(seconds / 60));
    var h = Math.floor(m / 60);
    m = m % 60;
    return h > 0 ? (h + " h " + m + " min") : (m + " min");
}
