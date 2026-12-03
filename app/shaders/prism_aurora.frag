#version 320 es
precision highp float;

#include <flutter/runtime_effect.glsl>

// Pure Horizon Optical Background (Volumetric fBm Aurora + Perspective Halftone Dot-Matrix Wave)
// Visual shader adapted for Flutter Impeller from Obsidian Prism
// (https://github.com/RMvdesi/obsidian-prism, GPL-3.0) and agy-claude-style
// (https://github.com/0DNANCY/agy-claude-style, MIT) — see THIRD_PARTY_NOTICES.md.

// 0..1: Canvas logical size (dp).
uniform vec2 uSize;

// 2..5: (dpr, timeSec, isDark, reach).
uniform vec4 uMetrics;

// 6..7: (intensity/breath, presence).
uniform vec2 uEnergy;

out vec4 fragColor;

float hash(highp vec2 p) {
    p = fract(p * vec2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

float ign(highp vec2 p) {
    return fract(52.9829189 * fract(dot(p, vec2(0.06711056, 0.00583715))));
}

float noise(highp vec2 p) {
    highp vec2 i = floor(p);
    vec2 f = fract(p);
    vec2 u = f * f * (3.0 - 2.0 * f);
    return mix(
        mix(hash(i), hash(i + vec2(1.0, 0.0)), u.x),
        mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), u.x),
        u.y
    );
}

float fbm(highp vec2 p) {
    float v = 0.0;
    float a = 0.5;
    for (int i = 0; i < 4; i++) {
        v += a * noise(p);
        p = p * 2.03 + 17.1;
        a *= 0.5;
    }
    return v;
}

float fbm3(highp vec2 p) {
    float v = 0.0625;
    float a = 0.5;
    for (int i = 0; i < 3; i++) {
        v += a * noise(p);
        p = p * 2.03 + 17.1;
        a *= 0.5;
    }
    return v;
}

float halftone(
    highp vec2 px,
    highp vec2 res,
    float y,
    highp float t,
    float cell,
    float msk,
    float dpr
) {
    float persp = 1.0 / (0.55 + y);
    highp vec2 g = vec2((px.x - res.x * 0.5) * persp, res.y * log(0.55 + y));
    g.y += 10.0 * sin(g.x * 0.007 + t * 0.42)
         + 3.2 * sin(g.x * 0.019 - t * 0.28)
         - t * 1.5;
    vec2 c = fract(g / cell) - 0.5;
    float dist = length(c);
    // Analytic AA width matches fwidth(dist) * 1.15 across SkSL, GLES, Vulkan & Metal.
    float aa = clamp((persp / max(cell, 1.0)) / max(dpr, 1.0) * 1.35, 0.035, 0.14);
    float r = 0.08 + 0.16 * msk;
    return (1.0 - smoothstep(r - aa, r + aa * 0.35, dist)) * msk;
}

float sf(float t) {
    return smoothstep(0.0, 1.0, fract(t));
}

const vec3 DEEP_BLUE = vec3(0.059, 0.090, 0.227);
const vec3 ZENITH_BLUE = vec3(0.192, 0.525, 1.000);
const vec3 SKY_BLUE = vec3(0.361, 0.776, 0.988);
const vec3 HAZE_BLUE = vec3(0.733, 0.886, 1.000);
const vec3 PRISM_COBALT = vec3(0.259, 0.522, 0.957);
const vec3 PRISM_IRIS = vec3(0.608, 0.447, 0.796);
const vec3 DAY_COBALT = vec3(0.145, 0.388, 0.922);
const vec3 DAY_IRIS = vec3(0.486, 0.227, 0.929);
const vec3 DAY_CORAL = vec3(0.918, 0.263, 0.208);
const vec3 DAY_AMBER = vec3(0.851, 0.467, 0.024);
const vec3 DAY_CERULEAN = vec3(0.008, 0.518, 0.780);

vec3 blueLoop(float x) {
    float t = fract(x) * 4.0;
    float f = sf(t);
    vec3 i = mix(DEEP_BLUE, ZENITH_BLUE, 0.84);
    vec3 c = mix(SKY_BLUE, HAZE_BLUE, 0.35);
    return t < 1.0
        ? mix(ZENITH_BLUE, i, f)
        : t < 2.0
            ? mix(i, SKY_BLUE, f)
            : t < 3.0
                ? mix(SKY_BLUE, c, f)
                : mix(c, ZENITH_BLUE, f);
}

vec3 prismLoop(float x) {
    float t = fract(x) * 7.0;
    float f = sf(t);
    vec3 cr = vec3(0.94, 0.4, 0.48);
    vec3 am = vec3(0.95, 0.64, 0.32);
    return t < 1.0
        ? mix(PRISM_COBALT, PRISM_IRIS, f)
        : t < 2.0
            ? mix(PRISM_IRIS, cr, f)
            : t < 3.0
                ? mix(cr, am, f)
                : t < 4.0
                    ? mix(am, cr, f)
                    : t < 5.0
                        ? mix(cr, PRISM_IRIS, f)
                        : t < 6.0
                            ? mix(PRISM_IRIS, SKY_BLUE, f)
                            : mix(SKY_BLUE, PRISM_COBALT, f);
}

vec3 daylightLoop(float x) {
    float t = fract(x) * 5.0;
    float f = sf(t);
    return t < 1.0
        ? mix(DAY_COBALT, DAY_IRIS, f)
        : t < 2.0
            ? mix(DAY_IRIS, DAY_CORAL, f)
            : t < 3.0
                ? mix(DAY_CORAL, DAY_AMBER, f)
                : t < 4.0
                    ? mix(DAY_AMBER, DAY_CERULEAN, f)
                    : mix(DAY_CERULEAN, DAY_COBALT, f);
}

void main() {
    highp vec2 res = max(uSize, vec2(1.0));
    highp vec2 frag = FlutterFragCoord().xy;
    // Flutter coordinates are top-down logical px; convert to bottom-up px to match WebGL horizon space.
    highp vec2 px = vec2(frag.x, res.y - frag.y);
    highp vec2 uv = px / res;

    float dpr = max(uMetrics.x, 1.0);
    highp float t = uMetrics.y;
    float uDark = uMetrics.z;
    float reach = max(uMetrics.w, 0.01);
    float uIntensity = uEnergy.x;
    float uPresence = uEnergy.y;

    float y = uv.y / reach;
    float yCut = y - 0.15;
    if (yCut > 1.6) {
        fragColor = vec4(0.0);
        return;
    }
    float topFeather = 1.0 - smoothstep(1.15, 1.58, yCut);

    float waveA = sin(uv.x * 5.2 - t * 0.68);
    float waveB = sin(uv.x * 8.6 + t * 0.46 + 1.4);
    float curtain = 0.5 + 0.32 * waveA + 0.18 * waveB;
    float xEdge = mix(
        0.35,
        1.0,
        smoothstep(0.0, 0.3, uv.x) * (1.0 - smoothstep(0.7, 1.0, uv.x))
    );
    float jutWave = (waveA * 0.65 + waveB * 0.35) * 0.24;

    highp vec2 p = (px - res * 0.5) / max(res.y, 1.0);
    highp vec2 q = p + 0.09 * vec2(
        fbm3(p * 2.0 + vec2(t * 0.16, 0.0)),
        fbm3(p * 2.0 + vec2(3.1, -t * 0.13))
    ) - 0.045;
    float jut = (fbm3(vec2(px.x / 220.0 + t * 0.18, t * 0.11)) - 0.5) * 0.68 + jutWave;
    float h = max(
        y + 0.6 * (0.36 * jut + 0.11 * (fbm3(vec2(px.x / 90.0 - t * 0.21, t * 0.14 + 3.0)) - 0.5)),
        0.0
    );
    float glow = exp(-h * h * 4.0) * (0.76 + 0.42 * curtain) * xEdge;
    if (glow * topFeather < 0.0008) {
        fragColor = vec4(0.0);
        return;
    }

    float basePhase = px.x / max(res.x, 1.0) * 0.9 + t * 0.15 + 0.22 * fbm3(q * 1.5);
    float pPhase = uv.x * 1.18 - t * 0.18 + 0.28 * fbm3(q * 2.1 + vec2(0.0, t * 0.12)) + 0.14 * y;
    vec3 base = mix(blueLoop(basePhase), prismLoop(pPhase), 0.24);
    float n = fbm(q * 3.0 + t * 0.16);
    float field = (1.0 - exp(-1.8 * glow * (0.75 + 0.45 * n))) * 1.1304178;

    float hot = 0.75 * smoothstep(0.65, 1.0, field);
    field *= topFeather;
    float band = smoothstep(0.3, 0.55, field) * (1.0 - smoothstep(0.7, 0.98, field));
    float dotMsk = clamp(band * 0.82 * smoothstep(0.12, 0.32, -jut), 0.0, 1.0);
    float dA = dotMsk > 0.001 ? halftone(px, res, uv.y, t, 7.0, dotMsk, dpr) : 0.0;
    float grain = hash(px + fract(t * 7.0) * 91.0) - 0.5;

    vec3 c;
    vec3 dc;
    float a;
    float da;

    if (uDark > 0.5) {
        vec3 fill = base * (1.0 + 0.28 * hot) * mix(0.92, 1.22, uIntensity);
        c = fill + grain * 0.022;
        dc = mix(min(fill * 1.55, 1.0), min(prismLoop(pPhase) * 1.2 + 0.08, 1.0), 0.28);
        float breathMod = mix(0.7, 1.2, clamp(uIntensity, 0.0, 1.0));
        a = clamp(field * 0.56 * breathMod * uPresence, 0.0, 1.0);
        da = clamp(dA * sqrt(a) * 0.78, 0.0, 1.0);
    } else {
        float washPh = uv.x * 3.1 + t * 0.48 + 1.3 * n;
        vec3 prismInk = daylightLoop(pPhase);
        vec3 washBase = mix(DAY_COBALT, DAY_CERULEAN, 0.5 + 0.5 * sin(washPh));
        float causticsL = 0.48 + 0.52 * smoothstep(-0.24, 0.26, jut);
        float dichroicW = clamp(0.54 * (0.58 + 0.42 * causticsL), 0.0, 0.9);
        vec3 inkRgb = mix(washBase, prismInk, dichroicW);
        inkRgb = mix(inkRgb, vec3(0.2, 0.36, 0.92), hot * 0.22);
        c = clamp(inkRgb + grain * 0.02, 0.0, 1.0);
        dc = clamp(mix(washBase * 0.86, prismInk * 0.92, 0.48), 0.0, 1.0);
        float effPres = pow(max(0.0, min(1.0, uPresence)), 0.68);
        float washGain = mix(0.95, 1.42, clamp(uIntensity, 0.0, 1.0));
        a = clamp(field * 0.42 * washGain * effPres, 0.0, 0.62);
        da = clamp(dA * (0.42 + 0.38 * sqrt(a)) * effPres, 0.0, 0.72);
    }

    float outAlpha = clamp(a + da * (1.0 - a), 0.0, 1.0);
    vec3 premul = clamp(c, 0.0, 1.0) * a * (1.0 - da) + clamp(dc, 0.0, 1.0) * da;
    if (outAlpha > 0.0015) {
        highp vec2 dp = frag * dpr + fract(t * 3.0) * vec2(37.0, 19.0);
        float tpdf = ign(dp) - ign(dp.yx + vec2(11.3, 27.1));
        premul += (tpdf / 255.0) * min(1.0, outAlpha * 2.5);
        outAlpha = clamp(outAlpha + tpdf * (0.5 / 255.0), 0.0, 1.0);
    }
    premul = min(clamp(premul, 0.0, 1.0), vec3(outAlpha));
    fragColor = vec4(premul, outAlpha);
}
