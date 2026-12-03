#version 320 es
precision highp float;

#include <flutter/runtime_effect.glsl>

// Flowing Prismatic Horizon Aurora & 3D Wave Micro-Dot Field for AGY Go home backdrop.
// Single-pass analytic GPU shader (no extra textures, zero banding via TPDF dither).

// 0..1: Canvas logical size in px.
uniform vec2 uSize;

// 2..5: (phaseSec, intensity, isDark, dotOpacity).
uniform vec4 uParams;

// 6..9: Primary luminous horizon aurora color (straight RGB).
uniform vec4 uColorA;

// 10..13: Secondary prismatic harmonic color (straight RGB).
uniform vec4 uColorB;

// 14..17: Tertiary aqua/shimmer lobe color (straight RGB).
uniform vec4 uColorC;

// 18..21: Sweeping specular prism core highlight color (straight RGB).
uniform vec4 uSpecColor;

out vec4 fragColor;

float hash12(vec2 p) {
    vec3 p3 = fract(vec3(p.xyx) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}

void main() {
    vec2 safeSize = max(uSize, vec2(1.0));
    vec2 fragPx = FlutterFragCoord().xy;
    vec2 uv = clamp(fragPx / safeSize, vec2(0.0), vec2(1.0));

    float t = uParams.x;
    float intensity = clamp(uParams.y, 0.0, 1.4);
    float isDark = uParams.z;
    float dotStrength = clamp(uParams.w, 0.0, 1.0);

    // h = 0.0 at top edge of aurora region, 1.0 at bottom screen edge.
    float h = uv.y;
    // Quintic-like feather guarantees exact alpha=0 at top edge (zero visible seam).
    float topFade = smoothstep(0.0, 0.48, h);
    float topMask = topFade * topFade;

    if (intensity <= 0.001 || topMask <= 0.0005) {
        fragColor = vec4(0.0);
        return;
    }

    // Gentle low-frequency fluid silk domain warp across the horizon.
    float silkA =
        sin(uv.x * 3.15 + t * 0.42) * 0.072 +
        cos(uv.x * 5.40 - t * 0.31) * 0.032;
    float silkB =
        cos(uv.x * 2.55 - t * 0.37 + 1.35) * 0.082 +
        sin(uv.x * 4.65 + t * 0.24) * 0.028;

    float hA = clamp(h + silkA * (1.0 - 0.32 * h), 0.0, 1.25);
    float hB = clamp(h + silkB * (1.0 - 0.32 * h), 0.0, 1.25);

    // Layer 1: Three drifting volumetric aurora pools hugging the bottom horizon.
    float centerA = 0.42 + 0.26 * sin(t * 0.31);
    vec2 pA = vec2((uv.x - centerA) * 1.12, (1.03 - hA) * 1.38);
    float lobeA = exp(-dot(pA, pA) * 3.0);

    float centerB = 0.60 + 0.26 * cos(t * 0.26 + 0.85);
    vec2 pB = vec2((uv.x - centerB) * 1.08, (1.05 - hB) * 1.34);
    float lobeB = exp(-dot(pB, pB) * 3.15);

    float centerC = 0.50 + 0.35 * sin(t * 0.22 - 1.15);
    vec2 pC = vec2((uv.x - centerC) * 1.42, (1.01 - hA) * 1.80);
    float lobeC = exp(-dot(pC, pC) * 4.1);

    // Broad luminous horizon bed so the bottom edge never dips flat between sweeps.
    float horizonBed = pow(h, 2.35);

    // Layer 2: Sweeping specular prism light ribbons skimming the lower rim.
    float sweep1 = 0.50 + 0.39 * sin(t * 0.45);
    float dx1 = (uv.x - sweep1) * 2.15;
    float dy1 = (1.0 - h) * 6.4 + silkA * 0.48;
    float spec1 = exp(-(dx1 * dx1 * 1.85 + dy1 * dy1 * 2.35));

    float sweep2 = 0.50 + 0.37 * cos(t * 0.34 + 2.05);
    float dx2 = (uv.x - sweep2) * 2.55;
    float dy2 = (1.0 - h) * 7.3 + silkB * 0.40;
    float spec2 = exp(-(dx2 * dx2 * 2.15 + dy2 * dy2 * 2.55)) * 0.54;

    // Subtle rising chromatic caustic veil above the sweeping beam.
    float veilRibbon = exp(-pow((uv.x - sweep1) * 1.65 + silkB * 1.2, 2.0) * 2.4) *
        smoothstep(0.18, 0.96, h) * 0.28;

    // Layer 3: 3D perspective undulating micro-dot wave lattice along lower horizon.
    float dotGlow = 0.0;
    vec3 dotColor = uSpecColor.rgb;
    if (dotStrength > 0.01 && h > 0.24) {
        float perspY = clamp((h - 0.24) / 0.76, 0.001, 1.0);
        float z = 1.0 / (0.17 + perspY * 0.83);
        float aspect = clamp(safeSize.x / safeSize.y, 0.45, 2.4);
        float xWorld = (uv.x - 0.5) * z * aspect * 0.92;

        // Dual travelling organic wave swells.
        float swell1 = sin(xWorld * 1.70 + z * 1.40 - t * 0.92);
        float swell2 = cos(xWorld * 1.18 - z * 1.92 + t * 0.68);
        float crest = 0.5 + 0.5 * (swell1 * 0.62 + swell2 * 0.38);

        float zWarped = z + (crest - 0.5) * 0.24;
        float xWarped = xWorld + swell2 * 0.065;

        vec2 grid = vec2(xWarped * 10.2, zWarped * 7.4);
        vec2 cell = fract(grid) - 0.5;
        float dist = length(cell);

        // Crisp glowing pinpoints near bottom, softly diffusing toward horizon.
        float radius = mix(0.082, 0.142, perspY);
        float point = 1.0 - smoothstep(radius * 0.42, radius * 1.48, dist);

        float horizFade = smoothstep(0.01, 0.26, uv.x) * smoothstep(0.99, 0.74, uv.x);
        float vertFade = smoothstep(0.0, 0.36, perspY) * smoothstep(1.0, 0.90, perspY * 0.94 + 0.04);
        float shimmer = 0.36 + 0.64 * pow(crest, 1.45);
        float beamCatch = 1.0 + 0.85 * (spec1 + lobeC * 0.45);

        dotGlow = point * horizFade * vertFade * shimmer * beamCatch * dotStrength;
        vec3 baseDotHue = mix(uColorA.rgb, uColorB.rgb, smoothstep(0.20, 0.82, uv.x));
        dotColor = mix(baseDotHue, uSpecColor.rgb, 0.35 + crest * 0.48);
    }

    vec3 rgb;
    float alpha;

    if (isDark > 0.5) {
        // Dark obsidian mode: rich linear luminous aurora with pearlescent specular bloom.
        vec3 accum =
            uColorA.rgb * (lobeA * 0.72 + horizonBed * 0.22 + veilRibbon * 0.45) +
            uColorB.rgb * (lobeB * 0.62 + horizonBed * 0.17 + veilRibbon * 0.35) +
            uColorC.rgb * (lobeC * 0.62) +
            uSpecColor.rgb * (spec1 * 0.68 + spec2 * 0.36);

        // Soft filmic roll-off prevents harsh white clipping where lobes overlap.
        rgb = accum / (vec3(1.0) + accum * 0.42);

        float baseAlpha =
            lobeA * 0.44 +
            lobeB * 0.39 +
            lobeC * 0.35 +
            horizonBed * 0.22 +
            veilRibbon * 0.24 +
            spec1 * 0.52 +
            spec2 * 0.26;
        alpha = clamp(baseAlpha * topMask * intensity, 0.0, 0.84);

        if (dotGlow > 0.001) {
            rgb = mix(rgb, dotColor, clamp(dotGlow * 0.72, 0.0, 0.82));
            alpha = clamp(alpha + dotGlow * 0.38 * topMask * intensity, 0.0, 0.92);
        }
    } else {
        // Light crystal mode: airy, clean pastel prism wash preserving crisp ink contrast.
        float wA = lobeA * 0.95 + horizonBed * 0.35 + veilRibbon * 0.45;
        float wB = lobeB * 0.90 + horizonBed * 0.30 + veilRibbon * 0.40;
        float wC = lobeC * 0.85;
        float wSum = max(wA + wB + wC, 0.001);

        vec3 pastel = (uColorA.rgb * wA + uColorB.rgb * wB + uColorC.rgb * wC) / wSum;
        float specFactor = clamp(spec1 * 0.62 + spec2 * 0.32, 0.0, 0.75);
        rgb = mix(pastel, uSpecColor.rgb, specFactor * 0.55);

        float baseAlpha =
            lobeA * 0.30 +
            lobeB * 0.27 +
            lobeC * 0.24 +
            horizonBed * 0.16 +
            veilRibbon * 0.15 +
            spec1 * 0.30 +
            spec2 * 0.16;
        alpha = clamp(baseAlpha * topMask * intensity, 0.0, 0.56);

        if (dotGlow > 0.001) {
            // Subtle cool-chromatic dots on bright crystal backdrop.
            vec3 lightDot = mix(uColorA.rgb, uColorB.rgb, smoothstep(0.25, 0.80, uv.x)) * 0.88;
            rgb = mix(rgb, lightDot, clamp(dotGlow * 0.58, 0.0, 0.65));
            alpha = clamp(alpha + dotGlow * 0.26 * topMask * intensity, 0.0, 0.64);
        }
    }

    // 3-channel TPDF dithering eliminates 8-bit OLED banding in dark gradients.
    float dR = (hash12(fragPx) - hash12(fragPx + vec2(17.13, 31.71))) * (0.75 / 255.0);
    float dG = (hash12(fragPx + vec2(5.7, 13.1)) - hash12(fragPx + vec2(23.9, 41.3))) * (0.75 / 255.0);
    float dB = (hash12(fragPx + vec2(11.3, 29.5)) - hash12(fragPx + vec2(37.1, 7.9))) * (0.75 / 255.0);
    rgb = clamp(rgb + vec3(dR, dG, dB) * step(0.004, alpha), 0.0, 1.0);

    // Premultiplied alpha output expected by Flutter FragmentShader.
    fragColor = vec4(rgb * alpha, alpha);
}
