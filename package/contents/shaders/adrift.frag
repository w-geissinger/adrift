#version 440
// Adrift: procedural stars, nebula and deep-sky effects.
//
// One source, two passes (install.sh compiles it twice):
//   -D NEBULA_PASS -> nebula.frag.qsb: the gas clouds (with dust lanes and glowing pockets),
//                     rendered at quarter resolution into a half-float texture (they're soft,
//                     so nobody can tell). Its alpha carries cloud density for nebula stars.
//   (default)      -> sky.frag.qsb: samples that texture, adds stars, galaxies, star clusters,
//                     black holes (with lensing), comets and novas at full resolution, then
//                     tone-maps and dithers.
//
// Every pixel is computed from its position on the whole desktop (screenPos + position on
// this monitor), so all monitors show one continuous sky. Motion and events come in as
// uniforms that main.qml computes from the wall clock, so every monitor agrees.
//
// Everything procedural tiles with a period of PERIOD pixels (and the nebula's morph tiles in
// time), so main.qml can pass small wrapped offsets and float precision never runs out.
// Comets and novas are placed in plain desktop coordinates by main.qml instead.

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

// Identical in both passes; main.qml sets every member on both ShaderEffects.
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 itemSize;   // this monitor's size, logical pixels
    vec2 screenPos;  // this monitor's top-left on the desktop, logical pixels
    vec4 neb;        // xy: nebula drift offset (px, wrapped), z: morph (wrapped to 32), w: twinkle clock (s, wrapped to 3600)
    vec4 starsA;     // xy: far star offset, zw: mid star offset (px, wrapped)
    vec4 starsB;     // xy: near star offset (px, wrapped), z: star brightness, w: nebula brightness
    vec4 bgColor;    // rgb: background colour
    vec4 nebShape;   // x: cloud edge low, y: cloud edge high, z: warp (wispiness), w: unused
    vec4 starShape;  // x: density multiplier, y: size multiplier, z: twinkle depth (exponent), w: twinkle speed
    vec4 palCtl;     // x: palette row A, y: row B, z: blend A->B, w: number of nebula rows
    vec4 palMix;     // x: 1 = mix palettes across the sky, y: mix regions per PERIOD (whole number)
    vec4 starExtra;  // x: nebula star density (0 = off), y: twinkle frequency (0..1, share of cycles that twinkle)
    vec4 fxNebula;   // x: dust lanes, y: glowing pockets, z: day clock (s, wrapped to 86400), w: first effect palette row
    vec4 fxObjects;  // x: galaxy amount, y: galaxy size, z: galaxy brightness, w: galaxy colour code
    vec4 fxClusters; // x: cluster amount, y: cluster size, z: black hole amount, w: black hole size
    vec4 fxColours;  // x: black hole disc colour code, y: number of effect palette rows, z: galaxy types (bits), w: arm fullness
    vec4 comet0a;    // comets: a = head xy (desktop px), tail direction xy (unit)
    vec4 comet0b;    //         b = tail length px, brightness (0 = none), colour code, head size px
    vec4 comet1a;
    vec4 comet1b;
    vec4 nova0;      // novas: xy = position (desktop px), z = brightness (0 = none), w = cooling 0..1
    vec4 nova1;
    vec4 nova2;
};
// Colour codes: -1 = natural colours, -2 = a random palette per object, >= 0 = palette row.

#ifdef NEBULA_PASS
layout(binding = 1) uniform sampler2D paletteTex;   // 5 x rows texels, one palette per row
#else
layout(binding = 1) uniform sampler2D nebulaTex;    // rgb: nebula colour, a: cloud density
layout(binding = 2) uniform sampler2D paletteTex;
#endif

const float PERIOD = 38400.0;     // world tiling period in px; every cell size below divides it
const float NEB_CELL = 960.0;     // nebula noise cell size in px (PERIOD / 40)
const float MORPH_PERIOD = 32.0;  // nebula morph wraps here (main.qml wraps neb.z the same)
const float DAY = 86400.0;        // the day clock wraps here
const float TAU = 6.2831853;

uvec3 pcg3d(uvec3 v) {
    v = v * 1664525u + 1013904223u;
    v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
    v ^= v >> 16u;
    v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
    return v;
}

vec3 rand3(vec3 c) { return vec3(pcg3d(uvec3(c))) * (1.0 / 4294967296.0); }
float rand1(vec3 c) { return float(pcg3d(uvec3(c)).x) * (1.0 / 4294967296.0); }

float sq(float x) { return x * x; }
vec2 rotate(vec2 v, float a) { float c = cos(a), s = sin(a); return vec2(c * v.x + s * v.y, -s * v.x + c * v.y); }

// Value noise that repeats every `per` cells on each axis. Inputs to uvec3 stay non-negative
// because mod() wraps the lattice coordinates first.
float vnoise(vec3 p, vec3 per) {
    vec3 fl = floor(p);
    vec3 f = p - fl;
    vec3 i0 = mod(fl, per);
    vec3 i1 = mod(i0 + 1.0, per);
    vec3 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
    float a = rand1(vec3(i0.x, i0.y, i0.z)), b = rand1(vec3(i1.x, i0.y, i0.z));
    float c = rand1(vec3(i0.x, i1.y, i0.z)), d = rand1(vec3(i1.x, i1.y, i0.z));
    float e = rand1(vec3(i0.x, i0.y, i1.z)), g = rand1(vec3(i1.x, i0.y, i1.z));
    float h = rand1(vec3(i0.x, i1.y, i1.z)), k = rand1(vec3(i1.x, i1.y, i1.z));
    return mix(mix(mix(a, b, u.x), mix(c, d, u.x), u.y),
               mix(mix(e, g, u.x), mix(h, k, u.x), u.y), u.z);
}

// Fractal noise. Each octave doubles both the frequency and the lattice period, so the
// sum still repeats every `per` base cells. The constant shift hides lattice alignment.
float fbm(vec3 p, vec3 per, int octaves) {
    float sum = 0.0, amp = 0.5, norm = 0.0;
    for (int i = 0; i < 6; i++) {
        if (i >= octaves) break;
        sum += amp * vnoise(p, per);
        norm += amp;
        p = p * 2.0 + vec3(13.7, 7.3, 3.1);
        per *= 2.0;
        amp *= 0.5;
    }
    return sum / norm;
}

// The palette texture's real row count. Uniforms can lag a frame behind a palette change,
// so rows are always clamped to what the texture actually holds.
float textureRows() { return float(textureSize(paletteTex, 0).y); }

vec3 paletteColour(float row, int slot) {
    int r = clamp(int(row + 0.5), 0, int(textureRows()) - 1);
    return texelFetch(paletteTex, ivec2(slot, r), 0).rgb;
}

#ifdef NEBULA_PASS

// Mixing palettes across the sky: the sky is split into irregular regions (cells around
// jittered points, i.e. a Voronoi pattern), each with one randomly chosen palette. Near a
// border, every region within BORDER of the nearest one blends in with a weight that falls
// smoothly with its extra distance, so colours never jump where three regions meet.
// q is in region units and tiles every `cells`. Writes the five blended palette colours.
const float BORDER = 0.15;   // region units; sites two cells away are >= 1.15 off, so 3x3 suffices
void mixRegions(vec2 q, float cells, float rows, out vec3 pal[5]) {
    vec2 ci = floor(q);
    float dist[9], row[9], d1 = 1e9;
    for (int i = 0; i < 9; i++) {
        vec2 c = ci + vec2(float(i % 3 - 1), float(i / 3 - 1));
        vec3 h = rand3(vec3(mod(c, cells), 77.0));
        dist[i] = length(q - (c + 0.15 + 0.7 * h.xy));
        row[i] = min(floor(h.z * rows), rows - 1.0);
        d1 = min(d1, dist[i]);
    }
    for (int s = 0; s < 5; s++) pal[s] = vec3(0.0);
    float wsum = 0.0;
    for (int i = 0; i < 9; i++) {
        float w = 1.0 - smoothstep(0.0, BORDER, dist[i] - d1);
        if (w <= 0.0) continue;
        for (int s = 0; s < 5; s++) pal[s] += w * paletteColour(row[i], s);
        wsum += w;
    }
    for (int s = 0; s < 5; s++) pal[s] /= wsum;
}

void main() {
    vec2 world = screenPos + qt_TexCoord0 * itemSize;
    vec3 per = vec3(PERIOD / NEB_CELL, PERIOD / NEB_CELL, MORPH_PERIOD);
    vec3 p = vec3((world + neb.xy) / NEB_CELL, neb.z);
    // Domain warp: bend the coordinates with two noise fields for wispy, swirled shapes.
    float q1 = fbm(p, per, 4);
    float q2 = fbm(p + vec3(5.2, 1.3, 7.1), per, 4);
    vec3 pw = p + vec3(q1 - 0.5, q2 - 0.5, 0.0) * nebShape.z;
    float n = fbm(pw, per, 6);

    // Which palette(s): fixed rows from main.qml (one palette, or two while taking turns),
    // or, when mixing, regions that drift with the clouds, with wavy borders that slowly
    // reshape as the clouds morph. The nebula uses only the first palCtl.w rows.
    float rows = min(max(palCtl.w, 1.0), textureRows());
    vec3 pal[5];
    if (palMix.x > 0.5 && rows > 1.5) {
        float cells = max(palMix.y, 1.0);
        vec3 mper = vec3(cells, cells, MORPH_PERIOD);
        vec3 mp = vec3((world + neb.xy) / (PERIOD / cells), neb.z);
        vec2 wobble = vec2(fbm(mp + vec3(31.7, 11.3, 5.9), mper, 3),
                           fbm(mp + vec3(7.9, 23.1, 13.3), mper, 3)) - 0.5;
        mixRegions(mp.xy + wobble * 0.9, cells, rows, pal);
    } else {
        for (int s = 0; s < 5; s++)
            pal[s] = mix(paletteColour(palCtl.x, s), paletteColour(palCtl.y, s), palCtl.z);
    }
    vec3 shadow = pal[0], main1 = pal[1], second = pal[2], accent = pal[3], cores = pal[4];

    // nebShape.xy is the noise range that fades from empty sky to full cloud: lower values
    // mean more of the sky is cloud. Cores and haze shift with it.
    float lo = nebShape.x, hi = nebShape.y;
    float cloud = smoothstep(lo, hi, n);
    // The cloud body sweeps main -> secondary -> accent across the warp field.
    float tb = clamp((q1 - 0.5) * 2.4 + 0.5 + (q2 - 0.5) * 0.8, 0.0, 1.0) * 2.0;
    vec3 body = mix(mix(main1, second, smoothstep(0.0, 1.0, tb)), accent, smoothstep(1.0, 2.0, tb));
    vec3 c = mix(body, cores, smoothstep(hi - 0.18, hi + 0.12, n) * 0.55);   // brighter cores
    float haze = smoothstep(lo - 0.10, hi - 0.10, n) * 0.12;                 // faint glow around clouds
    vec3 hazeColour = mix(shadow, body, 0.5);
    vec3 rgb = (c * cloud * cloud + hazeColour * haze) * 0.8 * starsB.w;

    // Glowing pockets: patches of cloud that slowly brighten and dim, as if lit from inside.
    // A coarser noise field morphing three times faster than the clouds (z * 3 still tiles,
    // because its lattice period is 3 * MORPH_PERIOD).
    if (fxNebula.y > 0.0) {
        vec3 gper = vec3(per.xy * 0.5, MORPH_PERIOD * 3.0);
        float g = fbm(vec3(p.xy * 0.5, p.z * 3.0) + vec3(3.7, 9.1, 0.0), gper, 3);
        float pocket = smoothstep(0.60, 0.78, g) * fxNebula.y;
        rgb *= 1.0 + 1.6 * pocket * cloud;
        rgb += cores * pocket * cloud * 0.15 * starsB.w;
    }

    // Dust lanes: soft, partly see-through dark wisps, like the dark nebulae in real clouds.
    // A broad noise field in the same swirled coordinates as the clouds (so the dust winds
    // with them) decides where dust gathers; a finer noise breaks it into feathered filaments.
    // Scales 1.5 and 3 keep the lattice periods whole numbers (60 and 120 cells, 48 and 96 in
    // time), so the dust still tiles. Nebula stars avoid it (they read the reduced density).
    if (fxNebula.x > 0.0) {
        float a = min(fxNebula.x, 2.0);
        float dn = fbm(pw * 1.5 + vec3(11.1, 3.3, 0.0), per * 1.5, 5);
        float dust = smoothstep(0.60 - 0.05 * a, 0.80 - 0.05 * a, dn);
        float wisp = fbm(pw * 3.0 + vec3(2.9, 17.7, 0.0), per * 3.0, 4);
        dust *= smoothstep(0.30, 0.75, wisp);
        dust *= min(1.0, fxNebula.x * 1.5) * smoothstep(lo - 0.05, hi, n);
        rgb *= 1.0 - 0.8 * dust;
        cloud *= 1.0 - 0.6 * dust;
    }

    // Premultiplied output: rgb stays as is; alpha carries cloud density to the sky pass.
    fragColor = vec4(rgb, cloud);
}

#else

const float EDGE = 24.0;   // px: in-cloud stars closer than this to a monitor edge are skipped

// Cloud density (0..1) at a point on the desktop, read back from the nebula texture.
float cloudAt(vec2 worldPoint) {
    return textureLod(nebulaTex, (worldPoint - screenPos) / itemSize, 0.0).a;
}

// Colour for an effect: code -2 picks a palette at random (h in 0..1) from the effect rows
// (all palettes, after the nebula's rows); a code >= 0 is a fixed palette row.
vec3 fxPalette(float code, float h, int slot) {
    float rows = max(fxColours.y, 1.0);
    float row = code >= -0.5 ? code : fxNebula.w + min(floor(h * rows), rows - 1.0);
    return paletteColour(row, slot);
}
bool isNatural(float code) { return code < -0.5 && code > -1.5; }

// One layer of stars: at most one star per cell, at a random spot inside it. Neighbouring
// cells are checked too, so glows that cross a cell edge aren't cut off. With inClouds set,
// a star only exists where the clouds are thick, and is tinted like a young blue star.
vec3 starLayer(vec2 world, vec2 off, float cell, float density, float size, float seed,
               float clock, bool inClouds) {
    vec2 p = (world + off) / cell;
    vec2 ci = floor(p);
    float per = PERIOD / cell;
    vec3 acc = vec3(0.0);
    for (int y = -1; y <= 1; y++) {
        for (int x = -1; x <= 1; x++) {
            vec2 cc = ci + vec2(float(x), float(y));
            vec2 wc = mod(cc, per);
            vec3 r = rand3(vec3(wc, seed));
            vec2 starPos = cc + 0.2 + 0.6 * r.yz;              // in cell units
            float chance = density * starShape.x;
            float fadeIn = 1.0;
            if (inClouds) {
                // Skip stars at a monitor's edge: each monitor reads cloud density from its
                // own texture, so an edge star could exist on one monitor and not the next.
                vec2 local = starPos * cell - off - screenPos;
                if (any(lessThan(local, vec2(EDGE))) || any(greaterThan(local, itemSize - EDGE))) continue;
                chance *= smoothstep(0.15, 0.85, cloudAt(starPos * cell - off));
                // Fade in and out as the cloud thickens or thins, instead of popping.
                fadeIn = smoothstep(r.x, r.x + 0.1, chance);
                if (fadeIn <= 0.0) continue;
            } else if (r.x > chance) continue;
            vec3 r2 = rand3(vec3(wc, seed + 101.0));
            vec2 dv = (p - starPos) * cell;                    // px from the star's centre
            float d2 = dot(dv, dv);
            float mag = pow(r2.x, inClouds ? 3.0 : 5.0);       // most stars faint, a few bright
            float s = size * starShape.y * (0.75 + 1.25 * mag);
            // Twinkle: a whole number of cycles per hour, so the hour-wrapped clock never
            // jumps. Speed 1 gives about 120-720 cycles an hour (one every 5-30 s).
            float spd = starShape.w;
            float k = floor(max(1.0, 120.0 * spd) + 600.0 * spd * r2.y);
            float cyc = k * clock / 3600.0 + r2.z;
            // Each cycle is one possible twinkle: brightness dips and returns, starting and
            // ending at full brightness so skipping a cycle never jumps. Twinkle frequency is
            // the chance that a given cycle twinkles.
            float dip = sin(3.14159265 * fract(cyc));
            dip *= dip;
            // Cycle index modulo k: at the hourly clock wrap, index k and index 0 are the two
            // halves of one cycle, so they must make the same twinkle decision.
            uint cycleIndex = uint(floor(cyc)) % uint(k);
            // Layers are spaced 100,000 apart (k reaches about 13,000 at the top speed), and the
            // largest value stays well inside float precision.
            float twinkles = step(rand1(vec3(wc, seed * 100000.0 + float(cycleIndex))), starExtra.y);
            float tw = mix(1.0, pow(max(1.0 - dip, 1e-4), starShape.z), twinkles);   // depth 0 = steady, 1 = fades fully, >1 = dips longer
            float core = exp(-d2 / (s * s));
            float glow = (inClouds ? 0.25 : 0.12) * mag * exp(-sqrt(d2) / (s * 3.0));
            vec3 tint = inClouds ? mix(vec3(0.70, 0.82, 1.0), vec3(1.0), 0.4 * r2.z)
                                 : mix(vec3(1.0), mix(vec3(1.0, 0.80, 0.62), vec3(0.72, 0.83, 1.0), r2.z), 0.6);
            acc += tint * (core + glow) * (0.18 + 0.82 * mag) * tw * fadeIn;
        }
    }
    return acc;
}

// Galaxies: sparse, in three kinds (each can be switched off with a bit in fxColours.z):
//   1 spiral (2-4 arms), 2 elliptical (some with dust), 4 lenticular.
// Each one has its own size, tilt, arm count, winding and arm fullness ("wing density"; the
// Arm fullness setting shifts the whole range). They turn a whole number of times a day (so
// the day clock never jumps) and drift with the far stars.

// Local detail noise: value noise with a huge period so it never visibly repeats; h offsets
// it per galaxy.
float gnoise(vec2 q, float h) { return vnoise(vec3(q + h * 97.0, 0.0), vec3(4096.0)); }

// Small round star-forming knots: at most one soft dot per cell of a fine grid in the
// galaxy's own frame (so they turn with it). density = share of cells with a knot.
float knotDots(vec2 qs, float h, float density) {
    vec2 g = qs * 16.0 + h * 31.0;
    vec2 c = floor(g);
    vec3 r = rand3(vec3(mod(c, 4096.0), 811.0));
    if (r.z > density) return 0.0;
    vec2 d = g - (c + 0.25 + 0.5 * r.xy);
    return exp(-dot(d, d) / 0.05);
}

// Pick a galaxy kind (0 spiral, 1 elliptical, 2 lenticular), weighted toward spirals. The
// first pick uses the full table, so switching one kind off never changes galaxies of the
// other kinds; only a galaxy whose kind is off is re-picked (with u2) among those still on.
int galaxyKind(float u, float u2, int mask) {
    float w[3] = float[3](0.50, 0.27, 0.23);
    float x = u;
    int k0 = 2;
    for (int k = 0; k < 3; k++) { if (x < w[k]) { k0 = k; break; } x -= w[k]; }
    if ((mask & (1 << k0)) != 0) return k0;
    float total = 0.0;
    for (int k = 0; k < 3; k++) if ((mask & (1 << k)) != 0) total += w[k];
    if (total <= 0.0) return -1;
    x = u2 * total;
    for (int k = 0; k < 3; k++) {
        if ((mask & (1 << k)) == 0) continue;
        if (x < w[k]) return k;
        x -= w[k];
    }
    return -1;
}

vec3 galaxies(vec2 world) {
    float amount = fxObjects.x;
    int mask = int(fxColours.z + 0.5) & 7;
    if (amount <= 0.0 || mask == 0) return vec3(0.0);
    const float CELL = 1600.0;                     // PERIOD / 24
    vec2 off = starsA.xy;
    vec2 p = (world + off) / CELL;
    vec2 ci = floor(p);
    float per = PERIOD / CELL;
    vec3 acc = vec3(0.0);
    for (int i = 0; i < 9; i++) {
        vec2 cc = ci + vec2(float(i % 3 - 1), float(i / 3 - 1));
        vec2 wc = mod(cc, per);
        vec3 r = rand3(vec3(wc, 501.0));
        if (r.x > amount * 0.12) continue;
        vec3 r2 = rand3(vec3(wc, 502.0));
        vec2 v = (p - (cc + 0.2 + 0.6 * r.yz)) * CELL;
        float Rmax = (30.0 + 50.0 * r2.x) * fxObjects.y * 1.25;   // largest kind factor
        if (dot(v, v) > 2.9 * Rmax * Rmax) continue;               // most pixels stop here
        vec3 r3 = rand3(vec3(wc, 503.0));
        vec3 r4 = rand3(vec3(wc, 505.0));
        int kind = galaxyKind(r4.x, rand1(vec3(wc, 506.0)), mask);
        if (kind < 0) continue;
        float sizeK = kind == 1 ? 1.25 : (kind == 2 ? 0.9 : 1.0);
        float R = Rmax * sizeK / 1.25;                             // radius in px
        if (dot(v, v) > 2.9 * R * R) continue;
        // Discs are tilted (squashed); ellipticals are only mildly oval.
        float tilt = kind == 1 ? 0.55 + 0.45 * r2.z : 0.25 + 0.75 * r2.z;
        vec2 q = rotate(v, r2.y * TAU) / R;
        q.y /= tilt;
        float dir = r3.y < 0.5 ? -1.0 : 1.0;
        float rot = dir * TAU * (1.0 + floor(r3.x * 3.0)) * fxNebula.z / DAY;   // 1-3 turns a day
        float h = rand1(vec3(wc, 504.0));
        vec2 qs = rotate(q, rot);                     // galaxy-fixed frame (turns with it)
        float rr = length(qs);
        float theta = atan(qs.y, qs.x);

        float bulge = 0.0, body = 0.0, knots = 0.0, dust = 0.0, armsV = 0.0;
        if (kind == 0) {
            // Spiral. Fullness: thin, well-separated arms (sparse) to broad arms filling the
            // disc (full).
            float fullness = clamp(0.15 + 0.85 * r4.y + (fxColours.w - 1.0) * 0.6, 0.0, 1.0);
            float m = 2.0 + floor(r4.z * 2.99);                            // 2-4 arms
            float twist = mix(2.2, 5.0, r3.z);                             // how tightly wound
            float phase = m * theta + dir * twist * log(rr + 0.04);
            float arms = pow(0.5 + 0.5 * cos(phase), mix(7.0, 1.4, fullness));
            float clump = 0.5 + 0.9 * gnoise(qs * 7.0, h);                 // clumpy, not smooth lines
            float fill = mix(0.06, 0.45, fullness);
            body = exp(-rr / 0.40) * (fill + (1.0 - fill) * arms * clump) * 1.35;
            knots = knotDots(qs, h, 0.5) * sq(arms) * exp(-rr / 0.35) * smoothstep(0.12, 0.25, rr);
            bulge = exp(-sq(rr / 0.13));
            armsV = arms;
        } else if (kind == 1) {
            // Elliptical: a smooth glow; some carry a soft dusty haze near the core.
            body = exp(-pow(rr / 0.2, 0.7));
            bulge = exp(-sq(rr / 0.08)) * 0.6;
            if (r3.z < 0.4) dust = smoothstep(0.55, 0.80, gnoise(qs * 4.0, h)) * exp(-rr / 0.3) * 0.45;
        } else {
            // Lenticular: bright core, smooth disc, a faint ring and a darker dust ring.
            bulge = exp(-sq(rr / 0.08)) * 1.4;
            body = exp(-rr / 0.22) * 0.6 + exp(-sq((rr - 0.55) / 0.06)) * 0.12;
            dust = exp(-sq((rr - 0.38) / 0.05)) * 0.35;
        }
        float edge = 1.0 - smoothstep(1.0, 1.6, length(q));
        float code = fxObjects.w;
        vec3 coreC, armC, knotC;
        bool smoothKind = kind != 0;
        if (isNatural(code)) {
            coreC = vec3(1.0, 0.86, 0.66);
            armC = smoothKind ? vec3(1.0, 0.9, 0.78) : vec3(0.62, 0.75, 1.0);
            knotC = vec3(1.0, 0.45, 0.70);
        } else {
            coreC = fxPalette(code, h, 4);
            armC = smoothKind ? mix(fxPalette(code, h, 4), fxPalette(code, h, 1), 0.5)
                              : mix(fxPalette(code, h, 1), fxPalette(code, h, 3), armsV);
            knotC = fxPalette(code, h, 2);
        }
        vec3 col = coreC * bulge * 1.2 + armC * body + knotC * knots * 0.6;
        col *= 1.0 - dust;
        acc += col * edge * 0.3 * fxObjects.z;
    }
    return acc;
}

// Star clusters: loose open clusters of bluish stars and dense globular balls of warmer
// stars, drifting with the mid stars. Every cluster within reach of this pixel (up to 3)
// contributes, so where clusters overlap each star's existence and tint depend only on the
// star's own position: no seams. Drawn as a fine grid of cluster stars plus a faint glow.
float clusterDensity(float ds, bool glob) { return glob ? exp(-pow(ds / 0.45, 1.3)) : exp(-ds * ds * 1.6); }
vec3 clusterTint(bool glob) { return glob ? vec3(1.0, 0.88, 0.70) : vec3(0.78, 0.86, 1.0); }

vec3 clusters(vec2 world) {
    float amount = fxClusters.x;
    if (amount <= 0.0) return vec3(0.0);
    const float CELL = 1280.0;                     // PERIOD / 30
    vec2 off = starsA.zw;
    vec2 p = (world + off) / CELL;
    vec2 ci = floor(p);
    float per = PERIOD / CELL;
    vec2 centre[3];                                // in (world + off) px
    float rad[3], rich[3];
    bool glob[3];
    int n = 0;
    for (int i = 0; i < 9; i++) {
        vec2 cc = ci + vec2(float(i % 3 - 1), float(i / 3 - 1));
        vec2 wc = mod(cc, per);
        vec3 r = rand3(vec3(wc, 401.0));
        if (r.x > amount * 0.12) continue;
        vec3 r2 = rand3(vec3(wc, 402.0));
        bool g = r2.y < 0.4;
        float R = (45.0 + 100.0 * r2.x) * fxClusters.y * (g ? 0.55 : 1.0);
        vec2 c = (cc + 0.2 + 0.6 * r.yz) * CELL;
        if (length(world + off - c) > 2.5 * R || n >= 3) continue;
        centre[n] = c; rad[n] = R; rich[n] = 0.6 + 0.8 * r2.z; glob[n] = g;
        n++;
    }
    if (n == 0) return vec3(0.0);
    vec3 acc = vec3(0.0);
    for (int k = 0; k < 3; k++) {
        if (k >= n) break;
        float dc = length(world + off - centre[k]);
        acc += clusterTint(glob[k]) * (glob[k] ? 0.10 : 0.03) * rich[k] * exp(-sq(dc / (0.5 * rad[k])));
    }
    const float SC = 8.0;                          // fine star grid, PERIOD / 4800
    vec2 sp = (world + off) / SC;
    vec2 si = floor(sp);
    float sper = PERIOD / SC;
    for (int i = 0; i < 9; i++) {
        vec2 cc = si + vec2(float(i % 3 - 1), float(i / 3 - 1));
        vec2 wc = mod(cc, sper);
        vec3 r = rand3(vec3(wc, 700.0));
        vec2 starPos = cc + 0.2 + 0.6 * r.yz;
        float densMax = 0.0, wsum = 0.0;
        vec3 tintSum = vec3(0.0);
        for (int k = 0; k < 3; k++) {
            if (k >= n) break;
            float dens = clusterDensity(length(starPos * SC - centre[k]) / rad[k], glob[k]) * rich[k];
            densMax = max(densMax, dens);
            tintSum += clusterTint(glob[k]) * dens;
            wsum += dens;
        }
        if (wsum <= 0.0 || r.x > densMax * 0.55) continue;
        vec3 r2 = rand3(vec3(wc, 701.0));
        float mag = pow(r2.x, 3.0);
        float s = starShape.y * (0.9 + 1.2 * mag);
        vec2 dv = (sp - starPos) * SC;
        acc += mix(vec3(1.0), tintSum / wsum, 0.6) * exp(-dot(dv, dv) / (s * s)) * (0.25 + 0.75 * mag) * 0.9;
    }
    return acc;
}

// Black holes: rare and small. Drawn the way a lensed black hole looks up close: a dark
// shadow; the near side of a thin, nearly edge-on accretion disc crossing in front of it;
// the far side of the disc bent up and over the shadow in a bright arch, with a thinner
// arc wrapping underneath; a thin photon ring; one side brighter (the side turning towards
// us). Everything behind is lensed too (the sampling point is pulled towards the hole).
// They drift with the near stars. Rs is the shadow radius in px.
void blackHoles(vec2 world, inout vec2 sampleWorld, inout float shade, inout vec3 light) {
    float amount = fxClusters.z;
    if (amount <= 0.0) return;
    // Cells of 3840 px with chance amount * 0.05: the settings page's "on your screens" hint
    // uses the same numbers.
    const float CELL = 3840.0;                     // PERIOD / 10
    vec2 off = starsB.xy;
    vec2 p = (world + off) / CELL;
    vec2 ci = floor(p);
    float per = PERIOD / CELL;
    for (int i = 0; i < 9; i++) {
        vec2 cc = ci + vec2(float(i % 3 - 1), float(i / 3 - 1));
        vec2 wc = mod(cc, per);
        vec3 r = rand3(vec3(wc, 601.0));
        if (r.x > amount * 0.05) continue;
        vec3 r2 = rand3(vec3(wc, 602.0));
        float Rs = (7.0 + 6.0 * r2.x) * fxClusters.w;
        vec2 v = (p - (cc + 0.2 + 0.6 * r.yz)) * CELL;          // px from the hole
        float d = length(v);
        if (d > 9.0 * Rs) continue;
        float dn = d / Rs;                                       // distance in shadow radii

        // Lensing of everything behind, fading out smoothly by 9 Rs.
        float re = 1.5 * Rs;
        float fade = 1.0 - smoothstep(5.0, 9.0, dn);
        sampleWorld -= (v / max(d, 1e-3)) * (re * re / max(d, 0.5 * Rs)) * fade;
        shade *= smoothstep(0.95, 1.05, dn);

        // Disc frame: nearly edge-on, tilted a little; +y (after rotation) is the near side.
        vec2 q = rotate(v, (r2.y - 0.5) * 0.9) / Rs;             // within about +-26 degrees of level
        float tilt = 0.10 + 0.14 * r2.z;                         // apparent thickness of the disc
        float qr = length(q);
        float rr = length(vec2(q.x, q.y / tilt));                // radius in the disc's own plane
        float spin = TAU * 96.0 * fxNebula.z / DAY;              // texture turns every 15 minutes
        float streak = 0.8 + 0.2 * sin(atan(q.y / tilt, q.x) * 4.0 - spin + rr * 2.0);
        float side = q.x / max(qr, 1e-3);                        // -1 receding .. +1 approaching
        float beam = 0.55 + 0.45 * (side * 0.5 + 0.5) * 1.6;

        // Direct image of the disc: its glow runs right up to the shadow, brightest just
        // outside it, fading out by about 4.5 Rs.
        float disc = smoothstep(1.0, 1.3, rr) * exp(-(rr - 1.3) / 1.1) * (1.0 - smoothstep(3.8, 4.6, rr));
        float visible = q.y > 0.0 ? 1.0 : smoothstep(0.98, 1.08, dn);   // near side in front of the shadow
        // Far side lensed over the top: an arch hugging the shadow, highest straight up and
        // merging into the disc at the sides.
        float up = clamp(-q.y / max(qr, 1e-3), 0.0, 1.0);
        // Kept as thin as the arc underneath (the user preferred the thin look).
        float archR = 1.12 + 0.04 * up;
        float arch = exp(-sq((qr - archR) / 0.08)) * smoothstep(0.0, 0.35, up);
        // A thinner secondary image wrapping underneath.
        float down = clamp(q.y / max(qr, 1e-3), 0.0, 1.0);
        float under = exp(-sq((qr - 1.1) / 0.07)) * smoothstep(0.1, 0.6, down) * 0.55;
        float ring = exp(-sq((qr - 1.02) / max(0.05, 0.6 / Rs))) * 0.7;   // photon ring

        float code = fxColours.x;
        vec3 warm, hot;
        if (isNatural(code)) { warm = vec3(1.0, 0.42, 0.10); hot = vec3(1.0, 0.90, 0.75); }
        else { float h = rand1(vec3(wc, 603.0)); warm = fxPalette(code, h, 1); hot = fxPalette(code, h, 4); }
        vec3 discC = mix(warm, hot, 1.0 - smoothstep(1.3, 4.0, rr));
        // The near side crossing in front of the shadow is drawn extra bright, as in close-ups.
        float front = (q.y > 0.0 && dn < 1.05) ? 1.6 : 1.0;
        light += discC * disc * visible * streak * beam * 1.8 * front
               + mix(hot, warm, 0.3) * (arch * 1.2 + under) * beam
               + hot * ring;
    }
}

// A comet: glowing head (coma) and one tail pointing straight back along its path, bending
// only slightly. The tail is a warm, broad dust glow with a soft bluish core running down the
// same curve, so nothing separates from it.
vec3 comet(vec2 world, vec4 a, vec4 b) {
    if (b.y <= 0.0) return vec3(0.0);
    vec2 v = world - a.xy;
    vec2 tailDir = a.zw, side = vec2(-a.w, a.z);
    float tailLen = b.x, hs = b.w, code = b.z;
    float d = length(v);
    if (d > tailLen + 40.0 * hs) return vec3(0.0);
    float along = dot(v, tailDir), perp = dot(v, side);
    vec3 headC, coreC, dustC;
    if (isNatural(code)) { headC = vec3(0.85, 0.95, 1.0); coreC = vec3(0.60, 0.75, 1.0); dustC = vec3(1.0, 0.93, 0.8); }
    else { headC = fxPalette(code, 0.0, 4); coreC = fxPalette(code, 0.0, 3); dustC = fxPalette(code, 0.0, 2); }
    float coma = exp(-d * d / (hs * hs)) * 1.2 + exp(-d / (hs * 4.0)) * 0.35;
    float t = clamp(along / tailLen, 0.0, 1.0);
    // The tail fades in across the head instead of starting at a hard line through it.
    float inTail = smoothstep(-1.5 * hs, 1.0 * hs, along) * (1.0 - smoothstep(0.85, 1.0, along / tailLen));
    float off = perp - along * along / tailLen * 0.10;           // the shared, gently bending centre line
    float wCore = hs * (0.8 + 2.5 * t);
    float wDust = hs * (1.2 + 6.0 * t);
    float core = exp(-sq(off / wCore)) * pow(1.0 - t, 1.6) * inTail;
    float dust = exp(-sq(off / wDust)) * pow(1.0 - t, 1.4) * inTail;
    return (headC * coma + coreC * core * 0.25 + dustC * dust * 0.45) * b.y;
}

// A nova: a bright point with a soft glow and faint diffraction spikes, cooling from
// blue-white to orange as it fades.
vec3 nova(vec2 world, vec4 nv) {
    if (nv.z <= 0.0) return vec3(0.0);
    vec2 v = world - nv.xy;
    float d2 = dot(v, v);
    if (d2 > 200.0 * 200.0) return vec3(0.0);
    float s = 2.2;
    vec3 c = mix(vec3(0.8, 0.9, 1.0), vec3(1.0, 0.65, 0.35), nv.w);
    float core = exp(-d2 / (s * s)) * 2.0;
    float glow = exp(-sqrt(d2) / (s * 5.0)) * 0.6;
    float spikes = (exp(-abs(v.x) / 0.9) * exp(-abs(v.y) / (s * 12.0))
                  + exp(-abs(v.y) / 0.9) * exp(-abs(v.x) / (s * 12.0))) * 0.4;
    return c * (core + glow + spikes) * nv.z;
}

void main() {
    vec2 world = screenPos + qt_TexCoord0 * itemSize;

    // Black holes first: they decide where everything behind them is sampled from.
    vec2 sampleWorld = world;
    float shade = 1.0;
    vec3 holeLight = vec3(0.0);
    blackHoles(world, sampleWorld, shade, holeLight);
    // The nebula is a per-monitor texture, so a lensed read must not leave this monitor:
    // fade the lens shift out over the last 32 px before it would. Both monitors fade it the
    // same way at a shared edge, so the nebula still lines up. Procedural layers (stars,
    // galaxies, clusters) keep the full shift.
    vec2 shift = sampleWorld - world;
    vec2 lensed = world + shift;
    vec2 lo = screenPos + 4.0, hi = screenPos + itemSize - 4.0;
    vec2 outside = max(lo - lensed, vec2(0.0)) + max(lensed - hi, vec2(0.0));
    float keep = 1.0 - smoothstep(0.0, 32.0, max(outside.x, outside.y));
    keep *= min(1.0, min(min(world.x - lo.x, hi.x - world.x), min(world.y - lo.y, hi.y - world.y)) / 32.0);
    vec2 nebulaUv = (world + shift * clamp(keep, 0.0, 1.0) - screenPos) / itemSize;

    vec3 col = bgColor.rgb + textureLod(nebulaTex, nebulaUv, 0.0).rgb;
    float sb = starsB.z * 1.3;
    col += starLayer(sampleWorld, starsA.xy,  48.0, 0.45, 0.80, 1.0, neb.w, false) * 0.45 * sb;
    col += starLayer(sampleWorld, starsA.zw,  96.0, 0.35, 0.90, 2.0, neb.w, false) * 0.75 * sb;
    col += starLayer(sampleWorld, starsB.xy, 192.0, 0.30, 1.15, 3.0, neb.w, false) * 1.00 * sb;
    // Stars in the clouds ride with the nebula, so they stay inside their cloud.
    if (starExtra.x > 0.0)
        col += starLayer(sampleWorld, neb.xy, 64.0, 0.55 * starExtra.x, 1.0, 4.0, neb.w, true) * 0.9 * sb;
    col += galaxies(sampleWorld);
    col += clusters(sampleWorld) * starsB.z;
    col = col * shade + holeLight;

    // Events in front of everything.
    col += comet(world, comet0a, comet0b) + comet(world, comet1a, comet1b);
    col += nova(world, nova0) + nova(world, nova1) + nova(world, nova2);

    col = 1.0 - exp(-col * 1.1);   // soft roll-off so bright things don't clip hard
    // Tiny dither so dark gradients don't band on 8-bit output.
    col += (rand1(vec3(floor(world), 7.0)) - 0.5) / 255.0;
    fragColor = vec4(max(col, 0.0), 1.0) * qt_Opacity;
}

#endif
