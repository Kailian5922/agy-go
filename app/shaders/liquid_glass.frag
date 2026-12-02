#version 320 es
precision highp float;

#include <flutter/runtime_effect.glsl>

// Optical Liquid Glass fragment shader for Flutter Impeller (ImageFilter.shader).
// SDF lens refraction, spherical bevel profile, and 7-band prismatic chromatic
// dispersion adapted from Kyant0/AndroidLiquidGlass (Apache-2.0) — see
// THIRD_PARTY_NOTICES.md.

// 0..1: Auto-bound by Flutter Impeller to the backdrop texture size (physical px).
uniform vec2 uSize;

// 2..5: Glass shape center (xy) and half-extents (zw) in physical px.
uniform vec4 uRect;

// 6..9: Per-corner radii (topLeft, topRight, bottomRight, bottomLeft) in physical px.
uniform vec4 uCornerRadii;

// 10..13: (refractionHeightPx, refractionAmountPx, depthEffect, chromaticAberration).
uniform vec4 uOptics;

// 14..17: (blurRadiusPx, vibrancySaturation, vibrancyBrightness, causticStrength).
uniform vec4 uSurface;

// 18..21: Straight-alpha glass surface tint (r, g, b, a).
uniform vec4 uTint;

// Sampler 0: Auto-bound by Flutter Impeller to the live backdrop texture.
uniform sampler2D uTexture;

out vec4 fragColor;

float radiusAt(vec2 centeredCoord, vec4 radii) {
    if (centeredCoord.x >= 0.0) {
        return centeredCoord.y <= 0.0 ? radii.y : radii.z;
    }
    return centeredCoord.y <= 0.0 ? radii.x : radii.w;
}

float sdRoundedRect(vec2 coord, vec2 halfSize, float radius) {
    vec2 cornerCoord = abs(coord) - (halfSize - vec2(radius));
    float outside = length(max(cornerCoord, vec2(0.0))) - radius;
    float inside = min(max(cornerCoord.x, cornerCoord.y), 0.0);
    return outside + inside;
}

vec2 gradSdRoundedRect(vec2 coord, vec2 halfSize, float radius) {
    vec2 cornerCoord = abs(coord) - (halfSize - vec2(radius));
    vec2 s = vec2(coord.x >= 0.0 ? 1.0 : -1.0, coord.y >= 0.0 ? 1.0 : -1.0);
    if (cornerCoord.x >= 0.0 || cornerCoord.y >= 0.0) {
        vec2 m = max(cornerCoord, vec2(0.0));
        float len = length(m);
        return len > 0.0001 ? s * (m / len) : vec2(0.0, -1.0);
    }
    float gradX = step(cornerCoord.y, cornerCoord.x);
    return s * vec2(gradX, 1.0 - gradX);
}

float circleMap(float x) {
    float c = clamp(x, 0.0, 1.0);
    return 1.0 - sqrt(max(0.0, 1.0 - c * c));
}

vec4 sampleBackdrop(vec2 pxCoord, vec2 safeSize) {
    vec2 uv = clamp(pxCoord / safeSize, vec2(0.001), vec2(0.999));
#ifdef IMPELLER_TARGET_OPENGLES
    uv.y = 1.0 - uv.y;
#endif
    return texture(uTexture, uv);
}

// Smooth 17-tap two-ring Gaussian-weighted optical blur (clean on mobile GPUs).
vec4 sampleBlurred(vec2 pxCoord, float radiusPx, vec2 safeSize) {
    vec4 center = sampleBackdrop(pxCoord, safeSize);
    if (radiusPx < 0.5) {
        return center;
    }

    vec4 acc = center * 0.16;
    float r1 = radiusPx * 0.48;
    float r2 = radiusPx;

    // Inner ring (8 taps, total weight 0.48)
    const float d45 = 0.70710678;
    acc += sampleBackdrop(pxCoord + vec2( 1.0,  0.0) * r1, safeSize) * 0.06;
    acc += sampleBackdrop(pxCoord + vec2(-1.0,  0.0) * r1, safeSize) * 0.06;
    acc += sampleBackdrop(pxCoord + vec2( 0.0,  1.0) * r1, safeSize) * 0.06;
    acc += sampleBackdrop(pxCoord + vec2( 0.0, -1.0) * r1, safeSize) * 0.06;
    acc += sampleBackdrop(pxCoord + vec2( d45,  d45) * r1, safeSize) * 0.06;
    acc += sampleBackdrop(pxCoord + vec2(-d45,  d45) * r1, safeSize) * 0.06;
    acc += sampleBackdrop(pxCoord + vec2( d45, -d45) * r1, safeSize) * 0.06;
    acc += sampleBackdrop(pxCoord + vec2(-d45, -d45) * r1, safeSize) * 0.06;

    // Outer ring (8 rotated taps, total weight 0.36)
    const float c22 = 0.92387953;
    const float s22 = 0.38268343;
    acc += sampleBackdrop(pxCoord + vec2( c22,  s22) * r2, safeSize) * 0.045;
    acc += sampleBackdrop(pxCoord + vec2( s22,  c22) * r2, safeSize) * 0.045;
    acc += sampleBackdrop(pxCoord + vec2(-s22,  c22) * r2, safeSize) * 0.045;
    acc += sampleBackdrop(pxCoord + vec2(-c22,  s22) * r2, safeSize) * 0.045;
    acc += sampleBackdrop(pxCoord + vec2(-c22, -s22) * r2, safeSize) * 0.045;
    acc += sampleBackdrop(pxCoord + vec2(-s22, -c22) * r2, safeSize) * 0.045;
    acc += sampleBackdrop(pxCoord + vec2( s22, -c22) * r2, safeSize) * 0.045;
    acc += sampleBackdrop(pxCoord + vec2( c22, -s22) * r2, safeSize) * 0.045;

    return acc;
}

// 7-band prismatic spectral dispersion ported from Kyant0/AndroidLiquidGlass.
vec4 sampleDispersed(vec2 refractedCoord, vec2 dispersedCoord, vec2 safeSize) {
    vec4 color = vec4(0.0);

    vec4 red = sampleBackdrop(refractedCoord + dispersedCoord, safeSize);
    color.r += red.r / 3.5;
    color.a += red.a / 7.0;

    vec4 orange = sampleBackdrop(refractedCoord + dispersedCoord * (2.0 / 3.0), safeSize);
    color.r += orange.r / 3.5;
    color.g += orange.g / 7.0;
    color.a += orange.a / 7.0;

    vec4 yellow = sampleBackdrop(refractedCoord + dispersedCoord * (1.0 / 3.0), safeSize);
    color.r += yellow.r / 3.5;
    color.g += yellow.g / 3.5;
    color.a += yellow.a / 7.0;

    vec4 green = sampleBackdrop(refractedCoord, safeSize);
    color.g += green.g / 3.5;
    color.a += green.a / 7.0;

    vec4 cyan = sampleBackdrop(refractedCoord - dispersedCoord * (1.0 / 3.0), safeSize);
    color.g += cyan.g / 3.5;
    color.b += cyan.b / 3.0;
    color.a += cyan.a / 7.0;

    vec4 blue = sampleBackdrop(refractedCoord - dispersedCoord * (2.0 / 3.0), safeSize);
    color.b += blue.b / 3.0;
    color.a += blue.a / 7.0;

    vec4 purple = sampleBackdrop(refractedCoord - dispersedCoord, safeSize);
    color.r += purple.r / 7.0;
    color.b += purple.b / 3.0;
    color.a += purple.a / 7.0;

    return color;
}

void main() {
    vec2 fragPx = FlutterFragCoord().xy;
    vec2 safeSize = max(uSize, vec2(1.0));
    vec2 center = uRect.xy;
    vec2 halfSize = max(uRect.zw, vec2(1.0));
    vec2 centeredCoord = fragPx - center;

    float minHalf = min(halfSize.x, halfSize.y);
    float radius = min(radiusAt(centeredCoord, uCornerRadii), minHalf);
    float sd = sdRoundedRect(centeredCoord, halfSize, radius);

    float refractionHeight = clamp(uOptics.x, 1.0, max(minHalf, 1.0));
    float refractionAmount = uOptics.y;
    float depthEffect = uOptics.z;
    float chromatic = uOptics.w;

    vec2 refractedPx = fragPx;
    vec2 dispersedPx = vec2(0.0);
    float edgeFactor = 0.0;
    vec2 rimGrad = vec2(0.0, -1.0);

    // Apply spherical meniscus refraction inside the curved bevel zone.
    // Guard against sd > 3.0 in case an ancestor SaveLayer shifted coordinates.
    if (sd <= 3.0 && -sd < refractionHeight && refractionAmount > 0.01) {
        float clampedSd = min(sd, 0.0);
        float t = clamp(1.0 - (-clampedSd) / refractionHeight, 0.0, 1.0);
        edgeFactor = circleMap(t);
        float d = edgeFactor * (-refractionAmount);

        float gradRadius = min(radius * 1.5, minHalf);
        vec2 sdfGrad = gradSdRoundedRect(centeredCoord, halfSize, gradRadius);
        float centerLen = length(centeredCoord);
        vec2 radialDir = centerLen > 0.001 ? (centeredCoord / centerLen) : vec2(0.0);
        vec2 combined = sdfGrad + depthEffect * radialDir;
        float combLen = length(combined);
        rimGrad = combLen > 0.001 ? (combined / combLen) : sdfGrad;

        refractedPx = fragPx + d * rimGrad;
        float cornerWeight = (centeredCoord.x * centeredCoord.y) / max(halfSize.x * halfSize.y, 1.0);
        dispersedPx = d * rimGrad * (chromatic * cornerWeight);
    }

    float blurPx = uSurface.x;
    vec4 bg = sampleBlurred(refractedPx, blurPx, safeSize);

    // Inject prismatic spectral dispersion along curved bevel corners while
    // preserving the smooth frost blur in the interior. For crystal-clear
    // interactive droplets (blurPx == 0), use Kyant's pure 7-band dispersion
    // directly for vivid rainbow meniscus refraction.
    if (chromatic > 0.01 && dot(dispersedPx, dispersedPx) > 0.12) {
        if (blurPx < 0.5) {
            vec4 dispersed = sampleDispersed(refractedPx, dispersedPx, safeSize);
            if (dispersed.a >= 0.5) {
                bg = dispersed;
            }
        } else {
            vec4 sharpCenter = sampleBackdrop(refractedPx, safeSize);
            vec4 dispersed = sampleDispersed(refractedPx, dispersedPx, safeSize);
            if (dispersed.a >= 0.5 && sharpCenter.a >= 0.5) {
                bg.rgb = clamp(bg.rgb + (dispersed.rgb - sharpCenter.rgb) * 0.9, 0.0, 1.0);
            }
        }
    }

    // Unpremultiply safely when backdrop is usable.
    bool usable = bg.a >= 0.5;
    vec3 rgb = usable ? clamp(bg.rgb / max(bg.a, 0.001), 0.0, 1.0) : uTint.rgb;

    // Vibrancy color controls (saturation + subtle brightness lift).
    float luma = dot(rgb, vec3(0.2126, 0.7152, 0.0722));
    rgb = mix(vec3(luma), rgb, uSurface.y);
    rgb = clamp(rgb + vec3(uSurface.z), 0.0, 1.0);

    // Composite straight-alpha translucent surface tint.
    float tintAlpha = usable ? uTint.a : max(uTint.a, 0.92);
    vec3 tinted = mix(rgb, uTint.rgb, tintAlpha);

    // Internal bevel caustic sheen along the 45-degree directional light axis.
    if (edgeFactor > 0.001 && uSurface.w > 0.001) {
        const vec2 keyLight = vec2(-0.70710678, -0.70710678);
        float dLight = dot(rimGrad, keyLight);
        float keySpec = pow(max(dLight, 0.0), 2.1);
        float bounceSpec = pow(max(-dLight, 0.0), 2.4) * 0.42;
        float caustic = edgeFactor * (keySpec + bounceSpec) * uSurface.w;
        tinted = clamp(tinted + vec3(caustic), 0.0, 1.0);
    }

    fragColor = vec4(tinted, 1.0);
}
