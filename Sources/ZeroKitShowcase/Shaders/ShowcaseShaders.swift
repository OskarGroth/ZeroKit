import Foundation
import Metal
@_spi(ZeroKitGPU) import ZeroKitCore
import simd

/// Extended Showcase Metal Shading Language (MSL) shader suite (Core substrate + 40-year Apple UI Time Machine
/// eras, 8 procedural art archetypes, rainbow beachball, morphing Dock, and 3D AR crystal/desk reflection passes).
///
/// Registered by `ZeroKitShowcase` / `ZeroKitIOSShowcase` via `ShowcaseShaderSource.register()` so `ZeroKitCore`
/// remains a 100% pure, minimal Metal UI substrate.
public enum ShowcaseShaderSource {
    public static let libraryOverride = ShaderLibraryOverride(
        source: ShowcaseShaderSource.source,
        precompiledDataProvider: { expectedHash in
            ShowcaseCompiledShaders.makeDispatchDataIfCurrent(expectedSourceHash: expectedHash)
        }
    )

    /// Registers the Showcase shader library as the process default for `CompositorSharedResources`.
    public static func register() {
        CompositorSharedResources.registerShaderOverride(libraryOverride)
    }

    public static let extensionSource: String = #"""
// Showcase-only extensions composed directly on top of `ZeroKitShaderSource.sharedHeaderAndMath`,
// `ZeroKitShaderSource.sharedCorePasses`, and `ZeroKitShaderSource.uiSolidFragmentSource`.

inline void appleEraWeights(
    float era,
    float timeline,
    thread float& w84,
    thread float& w97,
    thread float& w01,
    thread float& w07,
    thread float& w12,
    thread float& w14,
    thread float& w26
) {
    float p = clamp(era, 0.0, 5.0);
    float w0 = 0.0, w1 = 0.0, w2 = 0.0, w3 = 0.0, w4 = 0.0, w5 = 0.0;
    if (p <= 1.0) {
        float t = smoothstep(0.0, 1.0, p);
        w0 = 1.0 - t; w1 = t;
    } else if (p <= 2.0) {
        float t = smoothstep(0.0, 1.0, p - 1.0);
        w1 = 1.0 - t; w2 = t;
    } else if (p <= 3.0) {
        float t = smoothstep(0.0, 1.0, p - 2.0);
        w2 = 1.0 - t; w3 = t;
    } else if (p <= 4.0) {
        float t = smoothstep(0.0, 1.0, p - 3.0);
        w3 = 1.0 - t; w4 = t;
    } else {
        float t = smoothstep(0.0, 1.0, p - 4.0);
        w4 = 1.0 - t; w5 = t;
    }
    w84 = w0;
    if (timeline > 0.5) {
        w97 = w1; w01 = w2; w07 = w3; w12 = 0.0; w14 = w4; w26 = w5;
    } else {
        w97 = 0.0; w01 = w1; w07 = w2; w12 = w3; w14 = w4; w26 = w5;
    }
}

// 2009 OS X Snow Leopard Unified Satin Silver & Smooth Translucent Aqua Gel / 2007 iPhone OS 1 Steel-Blue Gloss
inline float3 leopard2007Shade(float3 baseCol, float2 uvLocal, float2 pxPos, float timeline, float isAccent) {
    float y = saturate(uvLocal.y);
    float x = saturate(uvLocal.x);
    if (isAccent > 0.5) {
        if (timeline > 0.5) {
            // Authentic Mac OS X 10.6 Snow Leopard hue-preserving wet Aqua water-drop optics:
            // Deep saturated top rim -> luminous jewel core -> bright internal caustic bounce along lower edge!
            float3 topRim = baseCol * 0.76;
            float3 midCore = saturate(baseCol * 1.02);
            float3 botGlow = saturate(baseCol * 1.24 + float3(0.14, 0.22, 0.28));
            float3 col = mix(topRim, midCore, smoothstep(0.0, 0.50, y));
            col = mix(col, botGlow, smoothstep(0.48, 0.98, y) * 0.86);
            // Wet meniscus upper glass dome: starts just inside dark saturated top rim, peaks at y=0.12, feathers cleanly by y=0.46!
            float xCurve = smoothstep(0.0, 0.14, x) * smoothstep(1.0, 0.86, x);
            float meniscusStart = smoothstep(0.02, 0.11, y);
            float meniscusFade = pow(1.0 - smoothstep(0.10, 0.46, y), 1.35);
            float domeSpec = meniscusStart * meniscusFade * (0.58 + 0.18 * xCurve);
            float lowerCaustic = exp(-pow((y - 0.86) / 0.14, 2.0)) * 0.28 * (0.40 + 0.60 * xCurve);
            col = mix(col, float3(1.0), domeSpec);
            col += saturate(baseCol * 0.45 + float3(0.55)) * lowerCaustic;
            return saturate(col);
        }
        // 2007 iPhone OS 1 glossy Sapphire accent
        float3 topT = saturate(baseCol * 1.12 + float3(0.05));
        float3 midT = baseCol * 0.90;
        float3 botT = saturate(baseCol * 1.18 + float3(0.04, 0.09, 0.14));
        float3 col = (y < 0.50) ? mix(topT, midT, smoothstep(0.0, 0.50, y)) : mix(midT, botT, smoothstep(0.50, 1.0, y));
        float topSheen = (1.0 - smoothstep(0.0, 0.46, y)) * 0.24;
        float topEdge = (1.0 - smoothstep(0.0, 0.06, y)) * 0.22;
        return saturate(mix(col, float3(1.0), topSheen) + float3(topEdge));
    }
    if (timeline < 0.5) {
        // 2007 iPhone OS 1: Classic curved-gloss blue-steel navigation chrome (#889BB3 -> #5C7492)
        float3 topS = saturate(baseCol * 1.14 + float3(0.04));
        float3 botS = baseCol * 0.80;
        float3 col = mix(topS, botS, y);
        float halfGloss = (1.0 - smoothstep(0.46, 0.50, y)) * 0.22;
        float topHi = (1.0 - smoothstep(0.0, 0.06, y)) * 0.28;
        return saturate(mix(col, float3(1.0), halfGloss) + float3(topHi));
    }
    // 2009 OS X Snow Leopard: Smooth satin anodized aluminum gradient
    float grain = (sin(pxPos.y * 1.9 + sin(pxPos.x * 0.07) * 0.4) * 0.0025);
    float3 topAl = saturate(baseCol * 1.07 + float3(0.04));
    float3 botAl = baseCol * 0.90;
    float3 col = mix(topAl, botAl, y) + float3(grain);
    float topHi = (1.0 - smoothstep(0.0, 0.06, y)) * 0.28;
    float botSh = smoothstep(0.93, 1.0, y) * 0.05;
    return saturate(col + float3(topHi) - float3(botSh));
}

// 1997 Mac OS 8 Platinum 3D chiseled bevel shader (#E6E6E6 -> #CECECE, crisp white top/left bevel, dark bottom/right shadow)
inline float3 platinum1997Shade(float3 baseCol, float2 uvLocal, float2 pxPos, float2 rectPx, float backingScale, float isRidgeThumb) {
    float y = saturate(uvLocal.y);
    float3 col = mix(saturate(baseCol * 1.05 + float3(0.02)), baseCol * 0.90, y);
    float2 fromTL = uvLocal * rectPx;
    float2 fromBR = (1.0 - uvLocal) * rectPx;
    float bPx = max(1.0, backingScale);
    // Crisp 1pt inner bright white highlight on top & left edges
    float hiTL = step(fromTL.x, bPx * 2.2) + step(fromTL.y, bPx * 2.2);
    float shBR = step(fromBR.x, bPx * 2.2) + step(fromBR.y, bPx * 2.2);
    col = mix(col, float3(1.0), saturate(hiTL) * 0.78);
    col = mix(col, baseCol * 0.52, saturate(shBR) * 0.80);
    // Optional iconic 3 vertical grip ridges (|||) in center of Platinum slider thumbs
    if (isRidgeThumb > 0.5) {
        float dxPt = abs(uvLocal.x - 0.5) * (rectPx.x / max(backingScale, 1.0));
        float inY = step(0.24, y) * (1.0 - step(0.76, y));
        float r0 = 1.0 - smoothstep(0.3, 0.7, abs(dxPt - 0.0));
        float r1 = 1.0 - smoothstep(0.3, 0.7, abs(dxPt - 2.6));
        col = mix(col, float3(0.42), saturate(r0 + r1) * inY * 0.75);
    }
    return saturate(col);
}

// Classic Macintosh 128K / MacPaint 4x4 ordered Bayer stipple threshold (pixel-scaled for crisp Retina visibility)
inline float mac1984Bayer(float2 px, float backingScale) {
    float stepPx = max(1.5, backingScale);
    int2 cell = int2(floor(px / stepPx)) & 3;
    constexpr float kBayer[16] = {
         0.0/16.0,  8.0/16.0,  2.0/16.0, 10.0/16.0,
        12.0/16.0,  4.0/16.0, 14.0/16.0,  6.0/16.0,
         3.0/16.0, 11.0/16.0,  1.0/16.0,  9.0/16.0,
        15.0/16.0,  7.0/16.0, 13.0/16.0,  5.0/16.0
    };
    return kBayer[cell.y * 4 + cell.x];
}

// 2001 Mac OS X Aqua "lickable gel" shading for pills, circles, buttons, and controls.
// Uses true concentric rounded-capsule SDF math so upper specular dome & lower caustic
// follow the exact circular/pill contour on EVERY aspect ratio (zero rectangular corner glitches!).
inline float3 aquaGelShade(float3 baseCol, float2 uvLocal, float2 halfPt, float isAccent) {
    float y = saturate(uvLocal.y);
    float3 topCol = mix(baseCol * 0.84, baseCol * 0.66, isAccent);
    float3 midCol = mix(baseCol, baseCol * 0.90, isAccent);
    float3 botGlow = saturate(baseCol * mix(1.08, 1.24, isAccent) + float3(0.08, 0.18, 0.24) * isAccent);
    float3 col = mix(topCol, midCol, smoothstep(0.0, 0.48, y));
    col = mix(col, botGlow, smoothstep(0.46, 0.96, y));

    float2 pPt = (uvLocal - 0.5) * 2.0 * halfPt;
    float rPt = min(halfPt.x, halfPt.y);
    float straightX = max(0.0, halfPt.x - rPt);
    float capCenterY = max(0.0, halfPt.y - rPt);
    float arcR = max(1.0, rPt - 1.6);

    // Concentric upper white specular glass reflection capsule (strictly nested inside outer pill/circle arc)
    float domeInsetY = clamp(halfPt.y * 0.11, 1.0, 2.2);
    float domeHalfH = max(1.4, halfPt.y * 0.34);
    float domeCenterY = -halfPt.y + domeInsetY + domeHalfH;
    float dyDome = max(0.0, abs(domeCenterY) - capCenterY);
    float chordDome = sqrt(max(0.0, arcR * arcR - dyDome * dyDome));
    float domeHalfW = max(1.4, straightX + chordDome * 0.84);
    float domeR = min(domeHalfW, domeHalfH);
    float2 qD = abs(pPt - float2(0.0, domeCenterY)) - (float2(domeHalfW, domeHalfH) - domeR);
    float dDome = length(max(qD, 0.0)) + min(max(qD.x, qD.y), 0.0) - domeR;
    float domeMask = 1.0 - smoothstep(-1.4, 0.8, dDome);
    float domeYFrac = saturate((pPt.y - (domeCenterY - domeHalfH)) / max(2.0 * domeHalfH, 1.0));
    float domeGrad = mix(0.82, 0.10, smoothstep(0.0, 1.0, domeYFrac));
    col = mix(col, float3(1.0), domeMask * domeGrad * mix(0.62, 0.78, isAccent));

    // Concentric bottom internal caustic bounce crescent (luminous ice-cyan glow inside lower rim)
    float causHalfH = max(1.2, halfPt.y * 0.19);
    float causCenterY = halfPt.y - max(1.4, halfPt.y * 0.25);
    float dyCaus = max(0.0, abs(causCenterY) - capCenterY);
    float chordCaus = sqrt(max(0.0, arcR * arcR - dyCaus * dyCaus));
    float causHalfW = max(1.4, straightX + chordCaus * 0.78);
    float causR = min(causHalfW, causHalfH);
    float2 qC = abs(pPt - float2(0.0, causCenterY)) - (float2(causHalfW, causHalfH) - causR);
    float dCaus = length(max(qC, 0.0)) + min(max(qC.x, qC.y), 0.0) - causR;
    float caustic = (1.0 - smoothstep(-2.0, 1.2, dCaus)) * smoothstep(0.58, 0.92, y);
    col = saturate(col + float3(0.24, 0.38, 0.48) * caustic * mix(0.28, 0.56, isAccent));
    return saturate(col);
}

// 2012 iOS 6 skeuomorphic curved top-half gloss + 1px embossed bevel shading
inline float3 ios6GlossShade(float3 baseCol, float2 uvLocal, float2 pxPos, float lightMode, float isAccent) {
    float y = saturate(uvLocal.y);
    float3 topTone = saturate(baseCol * mix(1.08, 1.18, isAccent) + float3(0.03));
    float3 botTone = baseCol * mix(0.84, 0.78, isAccent);
    float3 col = mix(topTone, botTone, y);

    // Iconic curved top-half glass reflection arc
    float dx = (uvLocal.x - 0.5) * 2.0;
    float curveY = 0.48 - 0.055 * dx * dx;
    float glossBand = (1.0 - smoothstep(curveY - 0.025, curveY + 0.025, y)) * smoothstep(0.0, 0.08, y);
    float glossStrength = mix(0.18, 0.30, isAccent) * mix(0.85, 1.0, lightMode);
    col = mix(col, float3(1.0), glossBand * glossStrength * mix(1.0, 0.45, y / max(curveY, 0.1)));

    // Subtle woven linen grain on neutral chrome
    float weave = (sin(pxPos.x * 1.57) * sin(pxPos.y * 0.78) + cos(pxPos.y * 1.57) * 0.5) * 0.012 * (1.0 - isAccent);
    col = saturate(col + float3(weave));

    // Classic 1px embossed top highlight + bottom inner shadow
    float topBevel = 1.0 - smoothstep(0.0, 0.075, y);
    float botBevel = smoothstep(0.925, 1.0, y);
    col = saturate(col + float3(0.24 * topBevel) - float3(0.22 * botBevel));
    return col;
}

inline float3 sampleProceduralArt(float2 uv, float seed, float time) {
    (void)time;
    int style = int(floor(abs(seed * 13.7 + 0.01))) % 8;
    float f = fract(seed * 1.6180339);
    float2 p = uv * 2.0 - 1.0;

    if (style == 0) {
        // 0: Alpine Twilight Horizon & Lake Reflection
        float3 skyTop = mix(float3(0.05, 0.09, 0.20), float3(0.12, 0.08, 0.22), f);
        float3 skyHor = mix(float3(0.86, 0.48, 0.32), float3(0.32, 0.60, 0.78), f);
        float horizon = 0.58;
        float3 col = mix(skyTop, skyHor, smoothstep(0.0, horizon, uv.y));
        // Sun / Moon disc near horizon
        float2 sunPos = float2(0.32 + 0.36 * f, horizon - 0.14);
        float sunD = length((uv - sunPos) * float2(1.4, 1.0));
        col += mix(float3(1.0, 0.78, 0.55), float3(0.75, 0.90, 1.0), f) * (exp(-sunD * 9.0) * 0.65 + (1.0 - smoothstep(0.045, 0.055, sunD)) * 0.7);
        // Layered mountain ridges
        float m1 = horizon - 0.06 - 0.11 * sin(uv.x * 5.2 + f * 6.0) - 0.05 * cos(uv.x * 13.0);
        float m2 = horizon + 0.01 - 0.07 * sin(uv.x * 8.4 + 2.1 + f * 4.0) - 0.03 * sin(uv.x * 19.0);
        if (uv.y > m1) col = mix(col, float3(0.09, 0.13, 0.23), 0.72);
        if (uv.y > m2) col = mix(col, float3(0.04, 0.06, 0.12), 0.88);
        // Calm water reflection below horizon + shimmer band
        if (uv.y > horizon + 0.04) {
            float ry = (uv.y - horizon) / max(0.01, 1.0 - horizon);
            float3 water = mix(skyHor * 0.42, float3(0.03, 0.05, 0.10), smoothstep(0.0, 0.9, ry));
            float shimmer = exp(-abs(uv.x - sunPos.x) * 14.0) * (0.5 + 0.5 * sin(uv.y * 120.0)) * (1.0 - ry * 0.7);
            col = saturate(water + skyHor * shimmer * 0.48);
        }
        return saturate(col);
    }

    if (style == 1) {
        // 1: Swiss / Bauhaus Architectural Poster (bold crisp geometric color-blocking)
        float3 paper = mix(float3(0.93, 0.90, 0.85), float3(0.11, 0.13, 0.18), step(0.5, f));
        float3 accentA = mix(float3(0.84, 0.27, 0.18), float3(0.16, 0.46, 0.82), fract(f * 3.1));
        float3 accentB = mix(float3(0.13, 0.25, 0.45), float3(0.88, 0.64, 0.22), fract(f * 2.3));
        float3 col = paper;
        float c1 = length(p - float2(-0.22 + 0.35 * f, -0.08));
        col = mix(col, accentA, 1.0 - smoothstep(0.54, 0.56, c1));
        float c2 = length(p - float2(0.32 - 0.25 * f, 0.22));
        col = mix(col, accentB, (1.0 - smoothstep(0.36, 0.38, c2)) * 0.88);
        // Crisp intersecting architectural bar
        float barMask = (1.0 - smoothstep(0.045, 0.055, abs(p.y - (0.18 - 0.36 * f)))) * smoothstep(-0.75, -0.73, p.x);
        col = mix(col, float3(0.96, 0.94, 0.90) - paper * 0.78 + float3(0.06), barMask * 0.85);
        return saturate(col);
    }

    if (style == 2) {
        // 2: Luminous Solar Ring / Corona Eclipse
        float3 bg = float3(0.03, 0.04, 0.08);
        float2 c = p - float2((f - 0.5) * 0.28, (fract(f * 3.7) - 0.5) * 0.20);
        float r = length(c);
        float ring = exp(-pow((r - 0.48) * 14.0, 2.0));
        float outerGlow = exp(-pow((r - 0.48) * 3.2, 2.0));
        float3 corona = mix(float3(0.96, 0.58, 0.22), float3(0.24, 0.78, 0.96), step(0.45, f));
        float3 col = bg + corona * (outerGlow * 0.45 + ring * 0.95);
        // Deep velvet eclipsed core
        col = mix(col, float3(0.02, 0.025, 0.05), 1.0 - smoothstep(0.42, 0.46, r));
        return saturate(col);
    }

    if (style == 3) {
        // 3: Architectural Glass Facade Louvers (sunset reflection across precision vertical fins)
        float3 warm = mix(float3(0.86, 0.46, 0.34), float3(0.26, 0.58, 0.84), f);
        float3 cool = float3(0.06, 0.09, 0.16);
        float grad = smoothstep(-0.9, 0.9, p.x * 0.55 - p.y * 0.75);
        float3 col = mix(cool, warm, grad * 0.82);
        float fin = fract(uv.x * (14.0 + floor(f * 8.0)));
        float shade = mix(0.62, 1.18, smoothstep(0.0, 0.18, fin) * (1.0 - smoothstep(0.82, 1.0, fin)));
        float mullion = 1.0 - smoothstep(0.0, 0.04, abs(fract(uv.y * 4.0) - 0.5));
        col = col * shade;
        col = mix(col, float3(0.04, 0.05, 0.09), mullion * 0.65);
        return saturate(col);
    }

    if (style == 4) {
        // 4: Topographic Elevation Map (crisp Japanese-ink contour lines over deep slate-emerald)
        float3 bg = mix(float3(0.05, 0.09, 0.13), float3(0.07, 0.12, 0.11), f);
        float3 lineCol = mix(float3(0.38, 0.72, 0.88), float3(0.42, 0.84, 0.66), f);
        float h = sin(p.x * 2.3 + f * 5.0) * cos(p.y * 2.1 - f * 3.0)
                + 0.45 * sin((p.x * 3.8 - p.y * 2.9) + f * 2.0);
        float iso = abs(fract(h * 4.5) - 0.5);
        float majorIso = abs(fract(h * 1.5) - 0.5);
        float thin = 1.0 - smoothstep(0.0, 0.075, iso);
        float bold = 1.0 - smoothstep(0.0, 0.05, majorIso);
        float3 col = mix(bg, bg * 1.65 + lineCol * 0.12, smoothstep(-0.9, 0.9, h));
        col = mix(col, lineCol, thin * 0.34 + bold * 0.48);
        return saturate(col);
    }

    if (style == 5) {
        // 5: Soft Optical Camera Bokeh over Deep Botanical Emerald/Midnight
        float3 col = mix(float3(0.04, 0.09, 0.09), float3(0.08, 0.05, 0.12), f);
        float3 bColA = mix(float3(0.28, 0.78, 0.62), float3(0.92, 0.64, 0.36), f);
        float3 bColB = mix(float3(0.32, 0.62, 0.94), float3(0.86, 0.42, 0.62), f);
        float2 c1 = float2(-0.42 + 0.2 * f, -0.18);
        float2 c2 = float2( 0.34 - 0.15 * f,  0.22);
        float2 c3 = float2( 0.05, -0.35 + 0.3 * f);
        float2 c4 = float2(-0.18,  0.34);
        float b1 = (1.0 - smoothstep(0.24, 0.38, length(p - c1))) * 0.42;
        float b2 = (1.0 - smoothstep(0.18, 0.30, length(p - c2))) * 0.48;
        float b3 = (1.0 - smoothstep(0.12, 0.22, length(p - c3))) * 0.55;
        float b4 = (1.0 - smoothstep(0.28, 0.46, length(p - c4))) * 0.32;
        col += bColA * (b1 + b3) + bColB * (b2 + b4);
        return saturate(col);
    }

    if (style == 6) {
        // 6: Nordic Aurora Curtain over Midnight Fjord
        float3 sky = float3(0.03, 0.05, 0.10);
        float wave = sin(p.x * 2.8 + f * 6.0) * 0.24 + cos(p.x * 5.1 - f * 2.0) * 0.09;
        float dist = uv.y - (0.42 + wave);
        float curtain = exp(-max(dist, 0.0) * 18.0) * exp(-max(-dist, 0.0) * 4.5);
        float shimmer = 0.65 + 0.35 * sin(uv.x * 28.0 + f * 12.0);
        float3 aur = mix(float3(0.14, 0.84, 0.62), float3(0.46, 0.36, 0.92), smoothstep(-0.35, 0.12, dist));
        float3 col = sky + aur * curtain * shimmer * 0.95;
        float shore = 0.76 - 0.05 * sin(uv.x * 7.0 + f * 4.0);
        if (uv.y > shore) col = float3(0.02, 0.03, 0.06);
        return saturate(col);
    }

    // 7: Minimalist Warm Sandstone Monolith & Diagonal Sunlight
    float3 wall = mix(float3(0.76, 0.68, 0.59), float3(0.24, 0.28, 0.36), step(0.55, f));
    float sun = smoothstep(-0.4, 0.85, p.x * 0.65 - p.y * 0.55);
    float3 col = wall * mix(0.55, 1.15, sun);
    // Crisp dark architectural monolith casting a soft diagonal shadow
    float inBox = step(-0.28, p.x) * step(p.x, 0.22) * step(-0.55, p.y) * step(p.y, 0.55);
    float inShadow = smoothstep(-0.28, -0.22, p.x - 0.18) * (1.0 - smoothstep(0.22, 0.42, p.x - 0.18)) * smoothstep(-0.55, -0.45, p.y - 0.14);
    col *= (1.0 - inShadow * 0.32);
    float3 monoCol = mix(float3(0.14, 0.13, 0.15), float3(0.88, 0.86, 0.84), step(0.55, f));
    col = mix(col, monoCol * mix(0.85, 1.12, smoothstep(-0.28, 0.22, p.x)), inBox);
    return saturate(col);
}

fragment float4 livingBackdropFragment(
    FullscreenOut in [[stage_in]],
    constant BackdropUniforms& u [[buffer(0)]]
) {
    float2 px = in.uv * u.resolution;
    float dither = (interleavedGradientNoise(px) - 0.5) / 255.0;
    float3 base = u.baseColor.rgb;
    float outAlpha = saturate(u.baseColor.a);
    if (outAlpha <= 0.001) {
        return float4(0.0, 0.0, 0.0, 0.0);
    }

    float era = clamp(5.0 - u.pad0, 0.0, 5.0);
    float3 modernCol;
    if (u.style < 0.5) {
        modernCol = base;
    } else {
        float aspect = u.resolution.x / max(u.resolution.y, 1.0);
        float2 p = (in.uv - 0.5) * float2(aspect, 1.0);
        if (u.style > 2.5) {
            if (u.lightMode > 0.5) {
                float3 bgBase = float3(0.925, 0.935, 0.960);
                float3 washA = float3(0.80, 0.87, 0.98);
                float3 washB = float3(0.86, 0.85, 0.96);
                float w1 = exp(-dot(p - float2(-0.46, -0.28), p - float2(-0.46, -0.28)) * 1.65);
                float w2 = exp(-dot(p - float2( 0.48,  0.30), p - float2( 0.48,  0.30)) * 1.55);
                modernCol = mix(bgBase, washA, w1 * 0.55);
                modernCol = mix(modernCol, washB, w2 * 0.42);
                float2 cell = abs(fract(px / 128.0) - 0.5) * 128.0;
                float lineX = 1.0 - smoothstep(0.4, 1.35, cell.x);
                float lineY = 1.0 - smoothstep(0.4, 1.35, cell.y);
                float grid = max(lineX, lineY);
                float cross = lineX * lineY;
                float arc = 1.0 - smoothstep(0.0, 0.018, abs(length(p - float2(0.0, 0.72)) - 0.96));
                modernCol = mix(modernCol, float3(0.24, 0.30, 0.44), grid * 0.11 + cross * 0.12 + arc * 0.08);
            } else {
                float3 bgBase = float3(0.042, 0.049, 0.072);
                float3 cobalt = float3(0.095, 0.215, 0.440);
                float3 arctic = float3(0.055, 0.245, 0.320);
                float3 indigo = float3(0.165, 0.125, 0.340);
                float w1 = exp(-dot(p - float2(-0.52, -0.32), p - float2(-0.52, -0.32)) * 1.65);
                float w2 = exp(-dot(p - float2( 0.50,  0.26), p - float2( 0.50,  0.26)) * 1.55);
                float w3 = exp(-dot(p - float2( 0.08, -0.45), p - float2( 0.08, -0.45)) * 2.10);
                modernCol = mix(bgBase, cobalt, w1 * 0.72 * u.intensity);
                modernCol = mix(modernCol, arctic, w2 * 0.55 * u.intensity);
                modernCol = mix(modernCol, indigo, w3 * 0.44 * u.intensity);
                float2 cell = abs(fract(px / 128.0) - 0.5) * 128.0;
                float lineX = 1.0 - smoothstep(0.4, 1.35, cell.x);
                float lineY = 1.0 - smoothstep(0.4, 1.35, cell.y);
                float grid = max(lineX, lineY);
                float cross = lineX * lineY;
                float arc1 = 1.0 - smoothstep(0.0, 0.014, abs(length(p - float2(0.0, 0.72)) - 0.96));
                float arc2 = 1.0 - smoothstep(0.0, 0.014, abs(length(p - float2(0.0, 0.72)) - 1.24));
                modernCol = mix(modernCol, float3(0.66, 0.78, 0.98), grid * 0.10 + cross * 0.14 + (arc1 + arc2) * 0.085);
            }
        } else if (u.style > 1.5) {
            float a1 = exp(-dot(p - float2(-0.42, -0.24), p - float2(-0.42, -0.24)) * 1.7);
            float a2 = exp(-dot(p - float2( 0.44,  0.22), p - float2( 0.44,  0.22)) * 1.6);
            modernCol = base;
            modernCol = mix(modernCol, u.accentA.rgb, a1 * 0.24 * u.intensity);
            modernCol = mix(modernCol, u.accentB.rgb, a2 * 0.20 * u.intensity);
        } else {
            float field = sin(p.x * 2.1) * cos(p.y * 1.8) + 0.45 * sin(p.x * 3.2 - p.y * 2.5);
            float band = 1.0 - smoothstep(0.0, 0.055, abs(fract(field * 1.5) - 0.5));
            float wash = smoothstep(-0.9, 1.1, field);
            modernCol = mix(base, mix(base, u.accentA.rgb, 0.14 * u.intensity), wash);
            modernCol = mix(modernCol, mix(base, u.accentB.rgb, 0.18 * u.intensity), band * 0.14 * u.intensity);
        }
    }

    if (era < 4.999) {
        float w84, w97, w01, w07, w12, w14, w26;
        appleEraWeights(era, u.pad1, w84, w97, w01, w07, w12, w14, w26);

        // 1984 System 1: Authentic Macintosh 128K 50% checkerboard desktop stipple pattern!
        int2 macCell = int2(floor(px / 2.0));
        float checker = float((macCell.x + macCell.y) & 1);
        float3 col84 = mix(float3(0.75, 0.75, 0.73), float3(0.95, 0.95, 0.93), checker);

        // 1997 Mac OS 8 Platinum: Authentic cool #DDDDDD Platinum window surface with ultra-subtle architectural grain
        float platGrain = ((int(px.x) ^ int(px.y)) & 1) ? 0.008 : -0.008;
        float3 col97 = float3(0.867, 0.867, 0.867) + float3(platGrain);

        // 2001 Mac OS X Aqua: Signature 4px horizontal bright Cheetah Aqua pinstripes!
        float stripe = step(0.5, fract(px.y / 6.0));
        float3 col01 = mix(float3(0.915, 0.928, 0.952), float3(0.985, 0.990, 1.000), stripe);
        col01 *= mix(1.03, 0.95, in.uv.y);

        // 2009 OS X Snow Leopard: Clean bright unified #F0F0F2 -> #E6E7EA window canvas
        // / 2007 iPhone OS 1: Iconic UITableViewStyleGrouped vertical pinstripe blue-gray (#C5CCD4 / #CFD6DE)!
        float vPin07 = step(0.5, fract(px.x / 6.0));
        float3 col07 = (u.pad1 > 0.5)
            ? mix(float3(0.945, 0.945, 0.950), float3(0.910, 0.912, 0.920), in.uv.y)
            : mix(float3(0.773, 0.800, 0.831), float3(0.812, 0.839, 0.871), vPin07);

        // 2012 iOS 6: Authentic woven linen / subtle vertical pinstripe canvas (Light) + Dark Notification Center cross-hatch linen!
        float vPin = step(0.5, fract(px.x / 7.0));
        float weaveX = sin(px.x * 1.45) * 0.5 + 0.5;
        float weaveY = sin(px.y * 1.45) * 0.5 + 0.5;
        float linenGrain = ((weaveX * 0.5 + weaveY * 0.5) - 0.5) * 0.036;
        float3 ios6Light = mix(float3(0.788, 0.820, 0.863), float3(0.831, 0.859, 0.896), vPin) + float3(linenGrain * 0.65);
        float3 ios6Dark  = mix(float3(0.130, 0.144, 0.172), float3(0.158, 0.174, 0.205), weaveX * 0.45 + weaveY * 0.55) + float3(linenGrain);
        float3 col12 = saturate(mix(ios6Dark, ios6Light, u.lightMode));

        // 2014 OS X Yosemite (Light Mode & NSAppearanceNameVibrantDark) / iOS 7 (#EFEFF4 flat grouped light, #0D0D10 clean dark)
        float3 col14Light = (u.pad1 > 0.5)
            ? float3(0.925, 0.925, 0.928)
            : float3(0.937, 0.937, 0.957);
        float3 col14Dark = (u.pad1 > 0.5)
            ? float3(0.145, 0.148, 0.156)
            : float3(0.055, 0.055, 0.067);
        float3 col14 = mix(col14Dark, col14Light, u.lightMode);

        // iOS Dark Mode 2007->2012 crossfade: switch canvas polarity at the EXACT same 0.5 boundary as AppleUIEra.palette.isLightNow (zero dark-on-dark collapse across 2.40..2.49!)
        float w07Eff = w07;
        float w12Eff = w12;
        if (u.pad1 < 0.5 && u.lightMode < 0.5 && w07 > 0.001 && w12 > 0.001) {
            float pairSum = w07 + w12;
            float darkRatio = step(0.5, w12 / max(pairSum, 1e-4));
            w12Eff = pairSum * darkRatio;
            w07Eff = pairSum * (1.0 - darkRatio);
        }
        modernCol = col84 * w84 + col97 * w97 + col01 * w01 + col07 * w07Eff + col12 * w12Eff + col14 * w14 + modernCol * w26;
    }

    float3 c = saturate(modernCol + dither);
    return float4(c * outAlpha, outAlpha);
}

// ============================================================================
// Pass 1/2: Homogeneous Perspective-Correct 3D Card & Media Renderer
// ============================================================================

vertex CardVertexOut cardSurfaceVertex(
    uint vid [[vertex_id]],
    uint iid [[instance_id]],
    const device CardInstance* instances [[buffer(0)]],
    constant UIFrameUniforms& frame [[buffer(1)]]
) {
    float2 resolution = frame.resolution;
    CardInstance inst = instances[iid];

    float2 corners[6] = {
        float2(-1.0, -1.0), float2( 1.0, -1.0), float2(-1.0,  1.0),
        float2( 1.0, -1.0), float2( 1.0,  1.0), float2(-1.0,  1.0)
    };
    float2 c = corners[vid];

    float scale = inst.params1.z > 0.01 ? inst.params1.z : 1.0;
    float backingScale = max(1.0, inst.params3.w);
    float hoverAmt = inst.params0.z;
    float ambientSigmaPt = mix(12.0, 26.0, hoverAmt);
    float ambientOffsetYPt = mix(6.0, 18.0, hoverAmt);
    float shadowMargin = (inst.params1.w > 0.01 ? (ambientSigmaPt * 4.4 + ambientOffsetYPt) : 2.0) * backingScale;

    float2 halfSize = inst.rect.zw * 0.5 * scale;
    float2 expandedHalf = halfSize + float2(shadowMargin);
    float2 local = c * expandedHalf;

    // 3D perspective hover tilt (Apple TV / Showcase parallax)
    float maxTilt = inst.params4.w;
    float tiltX = -inst.params1.y * maxTilt * hoverAmt;
    float tiltY =  inst.params1.x * maxTilt * hoverAmt;

    float3 p3 = float3(local.x, local.y, 0.0);
    float cy = cos(tiltY), sy = sin(tiltY);
    p3 = float3(p3.x * cy + p3.z * sy, p3.y, -p3.x * sy + p3.z * cy);
    float cx = cos(tiltX), sx = sin(tiltX);
    p3 = float3(p3.x, p3.y * cx - p3.z * sx, p3.y * sx + p3.z * cx);

    float focal = max(max(halfSize.x, halfSize.y) * 5.2, 900.0 * backingScale);
    float clipW = max(focal - p3.z, 200.0) / focal;
    float2 projected = p3.xy / clipW;

    float2 center = inst.rect.xy + inst.rect.zw * 0.5;
    float2 localClipPos = center + projected;
    float2 pixelPos = localClipPos;
    if (abs(inst.xform.z) > 1e-5 || abs(inst.xform.w - 1.0) > 1e-5) {
        float2 rd = pixelPos - inst.xform.xy;
        pixelPos = inst.xform.xy + float2(rd.x * inst.xform.w - rd.y * inst.xform.z,
                                          rd.x * inst.xform.z + rd.y * inst.xform.w);
    }

    float2 ndc = (pixelPos / max(resolution, float2(1.0))) * 2.0 - 1.0;
    ndc.y = -ndc.y;

    CardVertexOut out;
    // True homogeneous w = clipW guarantees 100% perspective-correct 1/w interpolation (zero affine bend!)
    out.position = float4(ndc * clipW, 0.0, clipW);
    out.localPx = local;
    out.cardHalfPx = halfSize;
    out.cardUV = (local + halfSize) / max(halfSize * 2.0, float2(1.0));
    out.screenUV = pixelPos / max(resolution, float2(1.0));
    out.pixelPos = pixelPos;
    out.localClipPos = localClipPos;
    out.clipRect = inst.clipRect;
    out.uvRect = inst.uvRect;
    out.borderColor = inst.borderColor;
    out.tintColor = inst.tintColor;
    out.params0 = inst.params0;
    out.params1 = inst.params1;
    out.params2 = inst.params2;
    out.params3 = inst.params3;
    out.params4 = inst.params4;
    out.styleAux.x = clamp(5.0 - frame.aux.x, 0.0, 5.0);
    out.styleAux.y = frame.aux.w;
    return out;
}

fragment float4 cardSurfaceFragment(
    CardVertexOut in [[stage_in]],
    texture2d<float> rgbaTex [[texture(0)]],
    texture2d<float> videoYTex [[texture(1)]],
    texture2d<float> videoCbCrTex [[texture(2)]]
) {
    if (isClippedDual(in.position.xy, in.localClipPos, in.clipRect)) {
        discard_fragment();
    }

    constexpr sampler s(address::clamp_to_edge, filter::linear, mip_filter::linear);

    float scale = in.params1.z > 0.01 ? in.params1.z : 1.0;
    float radius = in.params0.x * scale;
    float borderW = in.params0.y;
    float hoverAmt = in.params0.z;
    float opacity = in.params0.w;
    float shadowStrength = in.params1.w;
    float mediaMode = in.params2.x;
    float mediaFade = in.params2.y;
    float artSeed = in.params2.z;
    float time = in.params2.w;
    float captionBlurH = in.params3.x * scale;
    float scrimStrength = in.params3.y;
    float shimmerActive = in.params3.z;
    float backingScale = max(1.0, in.params3.w);
    float videoFade = in.params4.x;
    float selRingW = in.params4.y;

    // 0. First-Class Textured Rounded-Rect Quad (`mediaMode > 5.5`, matches ZeroKitCore `ctx.addTexture`):
    if (mediaMode > 5.5) {
        float d = sdRoundedRect(in.localPx, in.cardHalfPx, radius);
        float aa = max(fwidth(d), 0.75);
        bool isAxisAlignedZeroRadius = (radius <= 0.25)
            && (abs(dfdx(in.localPx.y)) < 1e-3)
            && (abs(dfdy(in.localPx.x)) < 1e-3);
        float quadMask = isAxisAlignedZeroRadius
            ? (d <= 0.0005 ? 1.0 : 0.0)
            : (1.0 - smoothstep(-aa * 0.65, aa * 0.65, d));
        if (quadMask <= 0.001) {
            discard_fragment();
        }
        float2 suv = mix(in.uvRect.xy, in.uvRect.zw, clamp(in.cardUV, 0.0, 1.0));
        constexpr sampler sNearest(address::clamp_to_edge, filter::nearest, mip_filter::none);
        float alphaMode = in.params2.z;
        float3 sampledRGB;
        float sampledA;
        if (alphaMode < 0.5 && shimmerActive <= 0.5) {
            float2 texDim = max(float2(rgbaTex.get_width(), rgbaTex.get_height()), float2(1.0));
            float2 fCoord = suv * texDim - 0.5;
            float2 f = fract(fCoord);
            float2 base = (floor(fCoord) + 0.5) / texDim;
            float2 stepUV = 1.0 / texDim;
            float4 t00 = zkSanitize4(rgbaTex.sample(sNearest, clamp(base, float2(0.0), float2(1.0))));
            float4 t10 = zkSanitize4(rgbaTex.sample(sNearest, clamp(base + float2(stepUV.x, 0.0), float2(0.0), float2(1.0))));
            float4 t01 = zkSanitize4(rgbaTex.sample(sNearest, clamp(base + float2(0.0, stepUV.y), float2(0.0), float2(1.0))));
            float4 t11 = zkSanitize4(rgbaTex.sample(sNearest, clamp(base + stepUV, float2(0.0), float2(1.0))));
            float w00 = (1.0 - f.x) * (1.0 - f.y);
            float w10 = f.x * (1.0 - f.y);
            float w01 = (1.0 - f.x) * f.y;
            float w11 = f.x * f.y;
            float a00 = saturate(t00.a), a10 = saturate(t10.a), a01 = saturate(t01.a), a11 = saturate(t11.a);
            sampledA = w00 * a00 + w10 * a10 + w01 * a01 + w11 * a11;
            float3 premulSum = max(t00.rgb, float3(0.0)) * (w00 * a00)
                             + max(t10.rgb, float3(0.0)) * (w10 * a10)
                             + max(t01.rgb, float3(0.0)) * (w01 * a01)
                             + max(t11.rgb, float3(0.0)) * (w11 * a11);
            sampledRGB = (sampledA > 1e-5) ? (premulSum / sampledA) : float3(0.0);
        } else {
            float4 tex = zkSanitize4((shimmerActive > 0.5) ? rgbaTex.sample(sNearest, suv) : rgbaTex.sample(s, suv));
            if (alphaMode >= 1.5) {
                sampledRGB = max(tex.rgb, float3(0.0));
                sampledA = 1.0;
            } else if (alphaMode >= 0.5) {
                sampledA = saturate(tex.a);
                sampledRGB = (sampledA > 1e-5) ? max(tex.rgb / sampledA, float3(0.0)) : float3(0.0);
            } else {
                sampledRGB = max(tex.rgb, float3(0.0));
                sampledA = saturate(tex.a);
            }
        }
        float3 outRGB = sampledRGB * max(in.tintColor.rgb, float3(0.0));
        float outA = saturate(sampledA * saturate(in.tintColor.a));
        if (borderW > 0.05 && in.borderColor.a > 0.001) {
            float rim = smoothstep(-borderW - 0.85, -borderW * 0.35, d) * (1.0 - smoothstep(-0.35, 0.5, d));
            float bA = rim * saturate(in.borderColor.a);
            float compA = bA + outA * (1.0 - bA);
            outRGB = (compA > 1e-5)
                ? (in.borderColor.rgb * bA + outRGB * outA * (1.0 - bA)) / compA
                : float3(0.0);
            outA = compA;
        }
        float finalA = saturate(quadMask * outA * opacity);
        if (finalA <= 0.001) {
            discard_fragment();
        }
        return float4(outRGB, finalA);
    }

    // 0A. Single-Pass Dual-Texture GPU Morphological Icon Morph (`mediaMode > 4.5`):
    // Morphs two archival `.icns` textures (texA in rgbaTex, texB in chromaTex/videoY) in ONE fragment pass
    // with optical melt-blur, un-haloed premultiplied color interpolation, and morphological silhouette squeezing
    // so e.g. 2014 Circle Safari literally melts into 2026 Squircle Safari as ONE shape (zero double-sticker edges!).
    if (mediaMode > 4.5) {
        if (in.cardUV.x < 0.0 || in.cardUV.x > 1.0 || in.cardUV.y < 0.0 || in.cardUV.y > 1.0) {
            discard_fragment();
        }
        float t = saturate(mediaFade);
        float midPulse = sin(t * 3.14159265);
        float2 suv = mix(in.uvRect.xy, in.uvRect.zw, clamp(in.cardUV, 0.0, 1.0));
        // Gentle optical breath-scale around center so shapes smoothly settle into each other
        float2 uvA = (suv - 0.5) * (1.0 - 0.045 * t * (1.0 - t) * 2.0) + 0.5;
        float2 uvB = (suv - 0.5) * (1.0 + 0.045 * (1.0 - t) * t * 2.0) + 0.5;

        constexpr sampler sNearest(address::clamp_to_edge, filter::nearest, mip_filter::none);
        bool nearA = (shimmerActive > 0.5);
        bool nearB = (in.params4.z > 0.5);
        float4 sA = nearA ? rgbaTex.sample(sNearest, clamp(uvA, 0.0, 1.0)) : rgbaTex.sample(s, clamp(uvA, 0.0, 1.0));
        float4 sB = nearB ? videoYTex.sample(sNearest, clamp(uvB, 0.0, 1.0)) : videoYTex.sample(s, clamp(uvB, 0.0, 1.0));

        // 8-tap ring SDF approximation of BOTH icon silhouettes: converts binary `.icns` alpha masks into smooth
        // distance fields so `mix(sdfA, sdfB, t) == 0.5` forms ONE single liquid-morphing contour with ZERO double-sticker edges!
        float sdfR = 0.045 * midPulse;
        float sdfA = sA.a;
        float sdfB = sB.a;
        float2 gradA = float2(0.0);
        float2 gradB = float2(0.0);
        if (sdfR > 0.002) {
            const float2 dirs[8] = {
                float2( 1.0,  0.0), float2(-1.0,  0.0), float2( 0.0,  1.0), float2( 0.0, -1.0),
                float2( 0.7071,  0.7071), float2(-0.7071,  0.7071), float2( 0.7071, -0.7071), float2(-0.7071, -0.7071)
            };
            float sumA = sA.a * 2.0;
            float sumB = sB.a * 2.0;
            for (int k = 0; k < 8; k++) {
                float2 d1 = dirs[k] * sdfR;
                float2 d2 = dirs[k] * (sdfR * 2.1);
                float a1 = rgbaTex.sample(s, clamp(uvA + d1, 0.0, 1.0)).a;
                float a2 = rgbaTex.sample(s, clamp(uvA + d2, 0.0, 1.0)).a;
                float b1 = videoYTex.sample(s, clamp(uvB + d1, 0.0, 1.0)).a;
                float b2 = videoYTex.sample(s, clamp(uvB + d2, 0.0, 1.0)).a;
                sumA += a1 + a2 * 0.55;
                sumB += b1 + b2 * 0.55;
                gradA += dirs[k] * (a1 + a2 * 0.5);
                gradB += dirs[k] * (b1 + b2 * 0.5);
            }
            sdfA = sumA / 14.4;
            sdfB = sumB / 14.4;
        }

        // Optical-flow UV advection along silhouette gradient difference so interior features stretch into the morphing contour!
        float2 flowA = clamp((gradA - gradB) * (0.010 * t * midPulse), -0.04, 0.04);
        float2 flowB = clamp((gradB - gradA) * (0.010 * (1.0 - t) * midPulse), -0.04, 0.04);
        float2 fUvA = clamp(uvA + flowA, 0.0, 1.0);
        float2 fUvB = clamp(uvB + flowB, 0.0, 1.0);
        if (sdfR > 0.002) {
            sA = nearA ? rgbaTex.sample(sNearest, fUvA) : rgbaTex.sample(s, fUvA);
            sB = nearB ? videoYTex.sample(sNearest, fUvB) : videoYTex.sample(s, fUvB);
        }

        // Micro optical melt kernel at morph peak (0 blur at t=0 and t=1 -> razor sharp!)
        float meltR = midPulse * 0.012;
        if (meltR > 0.0015) {
            float4 a1 = rgbaTex.sample(s, clamp(fUvA + float2( meltR, 0.0), 0.0, 1.0));
            float4 a2 = rgbaTex.sample(s, clamp(fUvA + float2(-meltR, 0.0), 0.0, 1.0));
            float4 a3 = rgbaTex.sample(s, clamp(fUvA + float2(0.0,  meltR), 0.0, 1.0));
            float4 a4 = rgbaTex.sample(s, clamp(fUvA + float2(0.0, -meltR), 0.0, 1.0));
            float4 b1 = videoYTex.sample(s, clamp(fUvB + float2( meltR, 0.0), 0.0, 1.0));
            float4 b2 = videoYTex.sample(s, clamp(fUvB + float2(-meltR, 0.0), 0.0, 1.0));
            float4 b3 = videoYTex.sample(s, clamp(fUvB + float2(0.0,  meltR), 0.0, 1.0));
            float4 b4 = videoYTex.sample(s, clamp(fUvB + float2(0.0, -meltR), 0.0, 1.0));
            float blurMix = midPulse * 0.45;
            sA = mix(sA, (sA + a1 + a2 + a3 + a4) * 0.2, nearA ? 0.0 : blurMix);
            sB = mix(sB, (sB + b1 + b2 + b3 + b4) * 0.2, nearB ? 0.0 : blurMix);
        }

        float3 rgbA = (sA.a > 0.004) ? saturate(sA.rgb / sA.a) : float3(0.0);
        float3 rgbB = (sB.a > 0.004) ? saturate(sB.rgb / sB.a) : float3(0.0);
        if (selRingW > 0.5) rgbA = 1.0 - rgbA;
        if (videoFade > 0.5) rgbB = 1.0 - rgbB;

        // Single sharp iso-contour at 0.50 of the interpolated SDF alpha field -> ONE clean liquid-morphing silhouette!
        float sdfBlend = mix(sdfA, sdfB, t);
        float isoAlpha = smoothstep(0.40, 0.60, sdfBlend);
        float exactAlpha = mix(sA.a, sB.a, t);
        float aMorph = mix(exactAlpha, isoAlpha, smoothstep(0.05, 0.35, midPulse));
        float a = aMorph * opacity;
        if (scrimStrength > 0.001) {
            a *= pow(saturate(1.0 - in.cardUV.y), 1.65) * scrimStrength;
        }
        if (a <= 0.002) {
            discard_fragment();
        }
        float wA = sA.a * (1.0 - t);
        float wB = sB.a * t;
        float3 rgb = (rgbA * wA + rgbB * wB) / max(wA + wB, 1e-4);
        return float4(saturate(rgb), saturate(a));
    }

    // 0B. Transparent RGBA Sprite / Real `.icns` Icon Fast-Path (`mediaMode > 3.5`):
    // Preserves crisp alpha transparency, supports vertical flip via `uvRect`, optional 1-bit inversion (`selRingW > 0.5`),
    // optional Leopard 3D Dock mirror fade (`scrimStrength > 0.001`), and nearest-neighbor sampling (`shimmerActive > 0.5`).
    if (mediaMode > 3.5) {
        if (in.cardUV.x < 0.0 || in.cardUV.x > 1.0 || in.cardUV.y < 0.0 || in.cardUV.y > 1.0) {
            discard_fragment();
        }
        float2 suv = mix(in.uvRect.xy, in.uvRect.zw, clamp(in.cardUV, 0.0, 1.0));
        constexpr sampler sNearest(address::clamp_to_edge, filter::nearest, mip_filter::none);
        float4 tex = zkSanitize4((shimmerActive > 0.5) ? rgbaTex.sample(sNearest, suv) : rgbaTex.sample(s, suv));
        float a = tex.a * opacity;
        if (scrimStrength > 0.001) {
            a *= pow(saturate(1.0 - in.cardUV.y), 1.65) * scrimStrength;
        }
        if (a <= 0.002) {
            discard_fragment();
        }
        // Un-premultiply if loaded via premultiplied RGBA8 so straight-alpha pipeline has ZERO dark edge fringes!
        float3 rgb = (tex.a > 0.004) ? saturate(tex.rgb / tex.a) : float3(0.0);
        if (selRingW > 0.5) {
            rgb = 1.0 - rgb;
        }
        return float4(rgb, saturate(a));
    }
    float dimAmount = in.params4.z;

    float d = sdRoundedRect(in.localPx, in.cardHalfPx, radius);
    float aa = max(fwidth(d), 0.75);

    // 1. Dual-layer physical Gaussian drop shadow (tight contact + wide ambient) with 2-tap TPDF dither
    float4 outColor = float4(0.0);
    if (shadowStrength > 0.001 && d > -1.0) {
        float contactY = mix(1.5, 4.0, hoverAmt) * backingScale;
        float contactSigma = mix(2.5, 6.0, hoverAmt) * backingScale;
        float contactA = gaussianShadowAlpha(in.localPx - float2(0.0, contactY), in.cardHalfPx, radius, contactSigma) * mix(0.14, 0.24, hoverAmt);

        float ambientY = mix(6.0, 18.0, hoverAmt) * backingScale;
        float ambientSigma = mix(12.0, 26.0, hoverAmt) * backingScale;
        float ambientA = gaussianShadowAlpha(in.localPx - float2(0.0, ambientY), in.cardHalfPx, radius, ambientSigma) * mix(0.14, 0.34, hoverAmt);

        float combined = saturate(contactA + ambientA * (1.0 - contactA * 0.5));
        float shadowAlpha = combined * shadowStrength * smoothstep(-1.0, 1.5, d);
        if (shadowAlpha > 0.001) {
            float tpdf = (interleavedGradientNoise(in.position.xy) - interleavedGradientNoise(in.position.xy + float2(17.0, 31.0))) / 255.0;
            shadowAlpha = saturate(shadowAlpha + tpdf);
        }
        outColor = float4(0.0, 0.0, 0.0, shadowAlpha * opacity);
    }

    // Zero-radius axis-aligned cards use exact binary coverage (eliminates 1px Porter-Duff 0.75 crease on abutting strips)
    bool isAxisAlignedZeroRadius = (radius <= 0.25)
        && (abs(dfdx(in.localPx.y)) < 1e-3)
        && (abs(dfdy(in.localPx.x)) < 1e-3);
    float cardMask = isAxisAlignedZeroRadius
        ? (d <= 0.0005 ? 1.0 : 0.0)
        : (1.0 - smoothstep(-aa * 0.65, aa * 0.65, d));
    if (cardMask <= 0.001) {
        if (outColor.a <= 0.001) discard_fragment();
        return outColor;
    }

    // 2. Sample media: solid/shimmer, RGBA texture, zero-copy YCbCr 420v video, or procedural art
    float2 mediaCardUV = clamp(in.cardUV, 0.0, 1.0);
    float2 uv = mix(in.uvRect.xy, in.uvRect.zw, mediaCardUV);
    float3 baseRGB = in.tintColor.rgb;

    if (shimmerActive > 0.5 && mediaFade < 0.99) {
        float diag = (in.cardUV.x * 0.72 + in.cardUV.y * 0.28) - fract(time * 0.55) * 2.2 + 0.6;
        float band = exp(-diag * diag * 16.0);
        baseRGB += float3(0.065 * band);
    }

    if (mediaMode > 2.5) {
        baseRGB = sampleProceduralArt(mediaCardUV, artSeed, time);
    } else if (mediaMode > 0.5) {
        float3 texRGB = zkSanitize4(rgbaTex.sample(s, uv)).rgb;
        baseRGB = mix(baseRGB, texRGB, mediaFade);
    }

    if (mediaMode > 1.5 && mediaMode < 2.5 && videoFade > 0.005) {
        float yVal = videoYTex.sample(s, uv).r;
        float2 cbcr = videoCbCrTex.sample(s, uv).rg;
        float3 vidRGB = ycbcrToDisplayP3(yVal, cbcr);
        baseRGB = mix(baseRGB, vidRGB, videoFade);
    }

    // 3. Optional bottom isotropic Vogel-disk hover caption blur or reading scrim
    if (captionBlurH > 1.0) {
        float distFromBottom = (in.cardHalfPx.y - in.localPx.y);
        float capT = 1.0 - smoothstep(0.0, captionBlurH, distFromBottom);
        if (capT > 0.002) {
            float eased = capT * capT * (3.0 - 2.0 * capT);
            if (mediaMode > 0.5 && mediaMode < 2.5) {
                float2 uvSpan = in.uvRect.zw - in.uvRect.xy;
                float2 rUV = uvSpan * float2(0.016, 0.022);
                float2 offsets[9] = {
                    float2( 0.000,  0.000), float2( 0.420,  0.000), float2(-0.310,  0.290),
                    float2(-0.110, -0.410), float2( 0.620,  0.520), float2(-0.740,  0.340),
                    float2(-0.560, -0.620), float2( 0.340, -0.740), float2( 0.850, -0.200)
                };
                float weights[9] = { 0.22, 0.13, 0.13, 0.13, 0.085, 0.085, 0.08, 0.075, 0.065 };
                bool hasLiveVid = (mediaMode > 1.5 && mediaMode < 2.5 && videoFade > 0.005);
                float3 bl = float3(0.0);
                for (int k = 0; k < 9; ++k) {
                    float2 suv = clamp(uv + offsets[k] * rUV, in.uvRect.xy, in.uvRect.zw);
                    float3 sampleRGB = mix(in.tintColor.rgb, zkSanitize4(rgbaTex.sample(s, suv, level(1.8))).rgb, mediaFade);
                    if (hasLiveVid) {
                        float sy = videoYTex.sample(s, suv).r;
                        float2 scb = videoCbCrTex.sample(s, suv).rg;
                        sampleRGB = mix(sampleRGB, ycbcrToDisplayP3(sy, scb), videoFade);
                    }
                    bl += sampleRGB * weights[k];
                }
                bl = mix(bl, float3(0.02, 0.02, 0.025), 0.28);
                baseRGB = mix(baseRGB, bl, eased);
            } else {
                baseRGB = mix(baseRGB, float3(0.02, 0.02, 0.03), eased * 0.48);
            }
        }
    } else if (scrimStrength > 0.001) {
        float scrimT = smoothstep(0.45, 1.0, in.cardUV.y);
        baseRGB = mix(baseRGB, float3(0.0), scrimT * scrimStrength);
    }

    // 4. Cursor-tracked Apple TV specular highlight
    if (hoverAmt > 0.005) {
        float2 specCenter = (in.params1.xy + 1.0) * 0.5;
        float2 aspectDelta = (in.cardUV - specCenter) * float2(in.cardHalfPx.x / max(in.cardHalfPx.y, 1.0), 1.0);
        float distSpec = length(aspectDelta);
        float spec = exp(-distSpec * distSpec * 3.8) * 0.12 * hoverAmt;
        baseRGB = saturate(baseRGB + float3(spec));
    }

    // 4B. 40-Year Apple UI Era Media Transformation (1984 1-bit Bayer stipple art, 2001 Aqua glass glint, 2007/2012 bevel)
    if (in.styleAux.x < 4.999) {
        float w84, w97, w01, w07, w12, w14, w26;
        appleEraWeights(in.styleAux.x, in.styleAux.y, w84, w97, w01, w07, w12, w14, w26);
        if (w84 > 0.001) {
            float luma = dot(baseRGB, float3(0.2126, 0.7152, 0.0722));
            float thresh = mac1984Bayer(in.pixelPos, backingScale);
            float mono = step(thresh, pow(saturate(luma), 0.90));
            float3 col84 = mix(float3(0.02, 0.02, 0.02), float3(0.98, 0.98, 0.96), mono);
            baseRGB = mix(baseRGB, col84, w84);
        }
        if (w97 > 0.001) {
            float2 dEdge = min(in.cardUV, 1.0 - in.cardUV) * in.cardHalfPx * 2.0 / backingScale;
            float inBevel = 1.0 - smoothstep(0.5, 1.6, min(dEdge.x, dEdge.y));
            baseRGB = mix(baseRGB, float3(0.45), inBevel * 0.55 * w97);
        }
        if (w01 > 0.001 || w07 > 0.001 || w12 > 0.001) {
            float y = saturate(in.cardUV.y);
            float topGloss = (1.0 - smoothstep(0.0, 0.34, y)) * 0.14 * (w01 + w07 * 0.65 + w12 * 0.85);
            float topBevel = (1.0 - smoothstep(0.0, 0.025, y)) * 0.20 * (w01 * 0.8 + w07 * 0.7 + w12);
            baseRGB = saturate(baseRGB + float3(topGloss + topBevel));
        }
    }

    // 5. Crisp hairline or focus selection ring
    if (selRingW > 0.1) {
        float innerRing = smoothstep(-selRingW - 0.8, -selRingW, d) * (1.0 - smoothstep(-0.5, 0.5, d));
        baseRGB = mix(baseRGB, in.borderColor.rgb, innerRing * in.borderColor.a);
    } else if (borderW > 0.05 && in.borderColor.a > 0.001) {
        float rim = smoothstep(-borderW - 0.85, -borderW * 0.35, d) * (1.0 - smoothstep(-0.35, 0.5, d));
        baseRGB = mix(baseRGB, in.borderColor.rgb, rim * in.borderColor.a);
    }

    float surfaceAlpha = (mediaMode > 0.5 && mediaMode < 2.5)
        ? mix(saturate(in.tintColor.a), 1.0, saturate(mediaFade))
        : saturate(in.tintColor.a);
    float finalAlpha = opacity * surfaceAlpha * (1.0 - dimAmount * 0.6);
    float4 cardCol = float4(baseRGB, cardMask * finalAlpha);
    float outA = cardCol.a + outColor.a * (1.0 - cardCol.a);
    float3 outRGB = (cardCol.rgb * cardCol.a + outColor.rgb * outColor.a * (1.0 - cardCol.a)) / max(outA, 1e-5);
    return float4(outRGB, outA);
}

// ============================================================================
// Pass 3: Unified UI Surface, 1:1 Apple Liquid Glass & Analytical Shadows
// ============================================================================

vertex UIVertexOut uiSurfaceVertex(
    uint vid [[vertex_id]],
    uint iid [[instance_id]],
    const device UIInstance* instances [[buffer(0)]],
    constant UIFrameUniforms& frame [[buffer(1)]]
) {
    UIInstance inst = instances[iid];
    float2 resolution = max(frame.resolution, float2(1.0));
    float2 corners[6] = {
        float2(0.0, 0.0), float2(1.0, 0.0), float2(0.0, 1.0),
        float2(1.0, 0.0), float2(1.0, 1.0), float2(0.0, 1.0)
    };
    float2 uv = corners[vid];
    float isGlass = ((inst.params0.z > 0.5 && inst.params0.z < 1.5) || inst.params0.z > 6.5) ? 1.0 : 0.0;
    float padPx = isGlass * 1.5 * max(inst.params1.w, 1.0);
    float2 paddedSize = inst.rect.zw + float2(padPx * 2.0);
    float2 localTL = uv * paddedSize - float2(padPx);
    float2 px = inst.rect.xy + localTL;
    if (abs(inst.xform.z) > 1e-5 || abs(inst.xform.w - 1.0) > 1e-5) {
        float2 rd = px - inst.xform.xy;
        px = inst.xform.xy + float2(rd.x * inst.xform.w - rd.y * inst.xform.z,
                                    rd.x * inst.xform.z + rd.y * inst.xform.w);
    }
    float2 screenPx;
    float4 clipPos = projectStage3DClip(px, 0.0, resolution, frame, screenPx);

    UIVertexOut out;
    out.position = clipPos;
    out.localPos = localTL - inst.rect.zw * 0.5;
    out.localTopLeft = localTL;
    out.screenUV = screenPx / resolution;
    out.sampleUV = out.screenUV * frame.uvScale;
    out.uvScale = frame.uvScale;
    out.pixelPos = screenPx;
    out.invRes = frame.uvScale / resolution;
    out.rect = inst.rect;
    out.clipRect = inst.clipRect;
    out.fillColor = inst.fillColor;
    out.fillColorBottom = inst.fillColorBottom;
    out.borderColor = inst.borderColor;
    out.params0 = inst.params0;
    out.params1 = inst.params1;
    out.params2 = inst.params2;
    out.params3 = inst.params3;
    out.params4 = inst.params4;
    out.styleAux.x = clamp(5.0 - frame.aux.x, 0.0, 5.0);
    out.styleAux.y = frame.aux.w;
    return out;
}

// Exact circular-arc rounded rect SDF returning float3(dist, normal.x, normal.y) for continuousCorners == false.
inline float3 sdCircularRoundedRectWithNormal(float2 p, float2 halfSize, float radius) {
    float r = clamp(radius, 0.0, max(min(halfSize.x, halfSize.y), 0.5));
    float2 sgn = float2(p.x >= 0.0 ? 1.0 : -1.0, p.y >= 0.0 ? 1.0 : -1.0);
    float2 q = abs(p) - (halfSize - float2(r));
    float2 qPos = max(q, float2(0.0));
    float qLen = length(qPos);
    float d = qLen + min(max(q.x, q.y), 0.0) - r;
    float2 n = (qLen > 1e-6)
        ? (qPos / qLen) * sgn
        : ((q.x > q.y) ? float2(sgn.x, 0.0) : float2(0.0, sgn.y));
    return float3(d, n.x, n.y);
}

// Programmable CoreUI / QuartzCore compositing blend stage matching MaterialBlendMode (0..8).
inline float3 applyMaterialBlend(float3 dst, float4 src, float modeF) {
    float a = saturate(src.a);
    if (a <= 0.0005) return dst;
    float3 s = saturate(src.rgb);
    int bm = int(modeF + 0.5);
    if (bm == 1) {
        return saturate(dst + s * a);
    } else if (bm == 2) {
        return saturate(dst - (float3(1.0) - s) * a);
    } else if (bm == 3) {
        float3 dodged = select(min(float3(1.0), dst / max(float3(1.0) - s, float3(1e-4))), float3(1.0), s >= float3(0.9999));
        return saturate(mix(dst, dodged, a));
    } else if (bm == 4) {
        float3 burned = select(float3(1.0) - min(float3(1.0), (float3(1.0) - dst) / max(s, float3(1e-4))), float3(0.0), s <= float3(0.0001));
        return saturate(mix(dst, burned, a));
    } else if (bm == 5) {
        float3 dLow = ((16.0 * dst - 12.0) * dst + 4.0) * dst;
        float3 dFunc = select(sqrt(max(dst, float3(0.0))), dLow, dst <= float3(0.25));
        float3 darkBranch = dst - (1.0 - 2.0 * s) * dst * (1.0 - dst);
        float3 lightBranch = dst + (2.0 * s - 1.0) * (dFunc - dst);
        return saturate(mix(dst, select(lightBranch, darkBranch, s <= float3(0.5)), a));
    } else if (bm == 6) {
        float3 ov = select(float3(1.0) - 2.0 * (float3(1.0) - dst) * (float3(1.0) - s), 2.0 * dst * s, dst < float3(0.5));
        return saturate(mix(dst, ov, a));
    } else if (bm == 7) {
        return saturate(mix(dst, dst * s, a));
    } else if (bm == 8) {
        return saturate(mix(dst, float3(1.0) - (float3(1.0) - dst) * (float3(1.0) - s), a));
    }
    return saturate(mix(dst, s, a));
}

// ============================================================================
// Calibrated Liquid Glass Optical Helpers (macOS 26/27 Visual Parity)
// ============================================================================

fragment float4 uiSurfaceFragment(
    UIVertexOut in [[stage_in]],
    constant LiquidFieldUniforms& liquidField [[buffer(0)]],
    texture2d<float> glassMipTex [[texture(0)]],
    texture2d<float> sceneTex [[texture(1)]]
) {
    if (isClippedDual(in.position.xy, in.rect.xy + in.localTopLeft, in.clipRect)) {
        discard_fragment();
    }

    constexpr sampler s(address::clamp_to_edge, filter::linear);
    constexpr sampler sMip(address::clamp_to_edge, filter::linear, mip_filter::linear);

    float2 halfSize = in.rect.zw * 0.5;
    float radius = in.params0.x;
    float borderW = in.params0.y;
    float mode = in.params0.z;
    float opacity = in.params0.w;
    float lightMode = in.params1.x;
    float glassStrength = in.params1.y;

    // Mode 12: Programmable Optical SurfaceMaterial (synced 1:1 with ZeroKitShaders.swift)
    if (mode > 11.5) {
        float backing = max(in.params1.w, 1.0);
        float2 pPt = in.localPos / backing;
        float2 halfPt = max(halfSize / backing, float2(1.0));
        float rPt = clamp(radius / backing, 0.0, min(halfPt.x, halfPt.y));

        float3 sdf = (in.params4.y > 0.5 && rPt > 0.5)
            ? appleSupercircleSDF(pPt, halfPt, rPt)
            : sdCircularRoundedRectWithNormal(pPt, halfPt, rPt);
        float dPt = sdf.x;
        float2 nrm = sdf.yz;
        float negD = max(0.0, -dPt);
        float aaPt = max(fwidth(dPt), 1.0 / backing);
        float innerCov = saturate(0.5 - dPt / aaPt);

        float outerW = min(max(0.0, in.params4.x), 1.25);
        float outerMask = (outerW > 0.01 && in.params3.a > 0.001)
            ? (saturate((dPt + aaPt * 0.5) / aaPt) * saturate((outerW - dPt) / aaPt + 0.5))
            : 0.0;
        if (innerCov <= 0.002 && outerMask <= 0.002) {
            discard_fragment();
        }

        float2 minUV = float2(0.0005);
        float2 maxUV = max(in.uvScale - float2(0.0005), float2(0.002));
        float blurRadiusPt = max(0.0, in.params1.x);
        float saturation = max(0.0, in.params1.y);
        float brightness = clamp(in.params1.z, -1.0, 1.0);
        float refraction = max(0.0, in.params2.x);
        float noiseGrain = max(0.0, in.params2.y);
        float increaseContrastF = in.params4.z;

        float2 sampleUV = in.sampleUV;
        if (refraction > 0.001) {
            float dispPt = appleRefractionOffset(negD, 1.0 / 20.0, -28.0 * refraction);
            float2 dispDir = nrm * (backing * in.invRes);
            sampleUV = clamp(in.sampleUV + dispPt * dispDir, minUV, maxUV);
        } else {
            sampleUV = clamp(sampleUV, minUV, maxUV);
        }

        float3 col;
        float bgAlpha;
        if (blurRadiusPt < 0.05) {
            float4 sharpRaw = zkSanitize4(sceneTex.sample(s, sampleUV), float4(0.0));
            bgAlpha = saturate(sharpRaw.a);
            col = (bgAlpha > 1e-4) ? saturate(sharpRaw.rgb / bgAlpha) : float3(0.0);
        } else if (blurRadiusPt < 2.0) {
            float4 sharpRaw = zkSanitize4(sceneTex.sample(s, sampleUV), float4(0.0));
            float4 bRaw = zkSanitize4(glassMipTex.sample(sMip, sampleUV, level(0.0)), float4(0.0));
            float tBlur = saturate(blurRadiusPt * 0.5);
            float sharpA = saturate(sharpRaw.a);
            float blurA = saturate(bRaw.a);
            float3 sharp = (sharpA > 1e-4) ? saturate(sharpRaw.rgb / sharpA) : float3(0.0);
            float3 blurred = (blurA > 1e-4) ? saturate(bRaw.rgb / blurA) : float3(0.0);
            col = mix(sharp, blurred, tBlur);
            bgAlpha = mix(sharpA, blurA, tBlur);
        } else {
            float lod = appleBlurRadiusToLod(blurRadiusPt);
            float4 bRaw = zkSanitize4(glassMipTex.sample(sMip, sampleUV, level(lod)), float4(0.0));
            bgAlpha = saturate(bRaw.a);
            col = (bgAlpha > 1e-4) ? saturate(bRaw.rgb / bgAlpha) : float3(0.0);
        }

        float luma = dot(col, float3(0.2126, 0.7152, 0.0722));
        col = saturate(mix(float3(luma), col, saturation) + float3(brightness));

        col = applyMaterialBlend(col, in.fillColorBottom, in.params2.z);
        col = applyMaterialBlend(col, in.fillColor, in.params2.w);

        float gn = interleavedGradientNoise(in.position.xy) - 0.5;
        col = saturate(col + float3(gn * (noiseGrain + 1.0 / 255.0)));

        float specAmt = 0.0;
        if (refraction > 0.05) {
            float edgeT = saturate(1.0 - negD / 2.2);
            float specDir = pow(saturate(abs(nrm.y)), 1.4);
            specAmt = edgeT * specDir * min(refraction, 1.2) * (in.params4.w > 0.5 ? 0.24 : 0.16);
            col = saturate(col + float3(specAmt));
        }

        float contrastBoost = (increaseContrastF > 0.5) ? 1.45 : 1.0;
        float innerW = max(0.0, borderW / backing);
        float innerRimAlpha = 0.0;
        if (innerW > 0.01 && in.borderColor.a > 0.001) {
            float innerBand = saturate((innerW - negD) / aaPt + 0.5);
            innerRimAlpha = saturate(innerBand * in.borderColor.a * contrastBoost);
            col = mix(col, in.borderColor.rgb, innerRimAlpha);
        }

        float fillAlpha = 1.0 - (1.0 - saturate(in.fillColorBottom.a)) * (1.0 - saturate(in.fillColor.a));
        float surfaceAlpha = saturate(max(bgAlpha, max(fillAlpha, max(innerRimAlpha, specAmt))));
        float effInnerA = innerCov * surfaceAlpha;

        float outRimA = saturate(outerMask * in.params3.a * contrastBoost) * (1.0 - innerCov);
        float totalA = saturate(effInnerA + outRimA);
        if (totalA <= 0.002) {
            discard_fragment();
        }
        float3 finalRGB = (col * effInnerA + in.params3.rgb * outRimA) / max(totalA, 1e-4);
        return float4(saturate(finalRGB), totalA * opacity);
    }

    // Mode 11: Analytical GPU Vector Capsule Stroke, Circular Arc (solid/dashed), Area Fill & Filled Triangle SDF
    if (mode > 10.5) {
        float aa = max(1.0, 0.75 * max(in.params1.w, 1.0));
        // Untransformed primitive pixel coordinate so withRigidBody rotations transform Mode 11 primitives cleanly
        float2 evalPos = in.rect.xy + in.localTopLeft;
        float subMode = in.params4.x;
        float capStyle = in.params4.y;    // 0 = round, 1 = butt
        float glowPx = max(0.0, in.params4.z);

        // SubMode 4: True single-quad analytical GPU Cubic Bezier SDF (zero joint beads, zero glow double-blending, infinite zoom!)
        if (subMode > 3.5) {
            float2 p0 = in.params2.xy;
            float2 p1 = in.params2.zw;
            float2 p2 = in.params3.xy;
            float2 p3 = in.params3.zw;
            float halfW = max(0.35, in.params0.x);
            float2 c = 3.0 * (p1 - p0);
            float2 b = 3.0 * (p2 - p1) - c;
            float2 a = p3 - p0 - c - b;

            constexpr int N = 24;
            constexpr float invN = 1.0 / float(N);
            float segD2[N];
            float segT[N];
            float2 prevPt = p0;
            for (int seg = 0; seg < N; ++seg) {
                float t1 = float(seg + 1) * invN;
                float2 currPt = ((a * t1 + b) * t1 + c) * t1 + p0;
                float2 e = currPt - prevPt;
                float eLen2 = dot(e, e);
                float u = (eLen2 > 1e-5) ? saturate(dot(evalPos - prevPt, e) / eLen2) : 0.0;
                float2 dv = evalPos - (prevPt + e * u);
                segD2[seg] = dot(dv, dv);
                segT[seg] = (float(seg) + u) * invN;
                prevPt = currPt;
            }

            float bestD2[3] = { 1e30, 1e30, 1e30 };
            float bestT[3]  = { 0.0, 0.5, 1.0 };
            for (int seg = 0; seg < N; ++seg) {
                float d = segD2[seg];
                bool isLocalMin = (seg == 0 || d <= segD2[seg - 1]) && (seg == N - 1 || d <= segD2[seg + 1]);
                if (!isLocalMin) continue;
                float ts = segT[seg];
                if (d < bestD2[0]) {
                    bestD2[2] = bestD2[1]; bestT[2] = bestT[1];
                    bestD2[1] = bestD2[0]; bestT[1] = bestT[0];
                    bestD2[0] = d;         bestT[0] = ts;
                } else if (d < bestD2[1]) {
                    bestD2[2] = bestD2[1]; bestT[2] = bestT[1];
                    bestD2[1] = d;         bestT[1] = ts;
                } else if (d < bestD2[2]) {
                    bestD2[2] = d;         bestT[2] = ts;
                }
            }

            float t = bestT[0];
            float curDist2 = 1e30;
            for (int branch = 0; branch < 3; ++branch) {
                if (bestD2[branch] >= 1e29) break;
                float tb = bestT[branch];
                float2 q = ((a * tb + b) * tb + c) * tb + p0;
                float2 diff = q - evalPos;
                float d2b = dot(diff, diff);
                for (int iter = 0; iter < 4; ++iter) {
                    float2 d1 = (3.0 * a * tb + 2.0 * b) * tb + c;
                    float2 d2 = 6.0 * a * tb + 2.0 * b;
                    float denom = dot(d1, d1) + dot(diff, d2);
                    if (abs(denom) <= 1e-4) break;
                    float stepT = clamp(dot(diff, d1) / denom, -invN, invN);
                    float tCand = clamp(tb - stepT, 0.0, 1.0);
                    float2 qCand = ((a * tCand + b) * tCand + c) * tCand + p0;
                    float2 diffCand = qCand - evalPos;
                    float d2Cand = dot(diffCand, diffCand);
                    if (d2Cand <= d2b) {
                        tb = tCand;
                        q = qCand;
                        diff = diffCand;
                        d2b = d2Cand;
                    } else {
                        break;
                    }
                }
                if (d2b < curDist2) {
                    curDist2 = d2b;
                    t = tb;
                }
            }

            float dPx = sqrt(max(curDist2, 0.0)) - halfW;
            float coreAlpha = saturate(0.5 - dPx / aa);
            float glowAlpha = (glowPx > 0.5 && dPx > 0.0)
                ? exp(-dPx * dPx / max(glowPx * glowPx * 0.45, 1.0)) * 0.42
                : 0.0;
            float alpha = saturate(max(coreAlpha, glowAlpha));
            if (alpha <= 0.002) discard_fragment();
            float4 col = (in.fillColorBottom.a >= 0.0) ? mix(in.fillColor, in.fillColorBottom, t) : in.fillColor;
            return float4(max(col.rgb, float3(0.0)), col.a * alpha * opacity);
        }

        // SubMode 3: Exact analytical 2D triangle SDF (filled + vertical gradient + inner border + zero-seam convex polygon edge mask)
        if (subMode > 2.5) {
            float2 p0 = in.params2.xy;
            float2 p1 = in.params2.zw;
            float2 p2 = in.params3.xy;
            float triBorderW = max(0.0, in.params3.z);
            int internalMask = int(in.params3.w + 0.5);
            float2 e0 = p1 - p0;
            float2 e1 = p2 - p1;
            float2 e2 = p0 - p2;
            float area2 = e0.x * e2.y - e0.y * e2.x;
            if (abs(area2) < 1e-3) {
                discard_fragment();
            }
            float2 v0 = evalPos - p0;
            float2 v1 = evalPos - p1;
            float2 v2 = evalPos - p2;
            float2 pq0 = v0 - e0 * saturate(dot(v0, e0) / max(dot(e0, e0), 1e-5));
            float2 pq1 = v1 - e1 * saturate(dot(v1, e1) / max(dot(e1, e1), 1e-5));
            float2 pq2 = v2 - e2 * saturate(dot(v2, e2) / max(dot(e2, e2), 1e-5));
            float sgn = (area2 >= 0.0) ? 1.0 : -1.0;

            bool discardInternal = false;
            float2 dMin = float2(1e12, 1e12);

            // Edge 0: p0 -> p1
            if ((internalMask & 1) != 0) {
                bool canon = (p0.x < p1.x) || (p0.x == p1.x && p0.y < p1.y);
                float2 a = canon ? p0 : p1;
                float2 b = canon ? p1 : p0;
                float c = (evalPos.x - a.x) * (b.y - a.y) - (evalPos.y - a.y) * (b.x - a.x);
                float side = (canon ? sgn : -sgn) * c;
                if (canon ? (side < 0.0) : (side <= 0.0)) { discardInternal = true; }
            } else {
                dMin = min(dMin, float2(dot(pq0, pq0), sgn * (v0.x * e0.y - v0.y * e0.x)));
            }

            // Edge 1: p1 -> p2
            if ((internalMask & 2) != 0) {
                bool canon = (p1.x < p2.x) || (p1.x == p2.x && p1.y < p2.y);
                float2 a = canon ? p1 : p2;
                float2 b = canon ? p2 : p1;
                float c = (evalPos.x - a.x) * (b.y - a.y) - (evalPos.y - a.y) * (b.x - a.x);
                float side = (canon ? sgn : -sgn) * c;
                if (canon ? (side < 0.0) : (side <= 0.0)) { discardInternal = true; }
            } else {
                dMin = min(dMin, float2(dot(pq1, pq1), sgn * (v1.x * e1.y - v1.y * e1.x)));
            }

            // Edge 2: p2 -> p0
            if ((internalMask & 4) != 0) {
                bool canon = (p2.x < p0.x) || (p2.x == p0.x && p2.y < p0.y);
                float2 a = canon ? p2 : p0;
                float2 b = canon ? p0 : p2;
                float c = (evalPos.x - a.x) * (b.y - a.y) - (evalPos.y - a.y) * (b.x - a.x);
                float side = (canon ? sgn : -sgn) * c;
                if (canon ? (side < 0.0) : (side <= 0.0)) { discardInternal = true; }
            } else {
                dMin = min(dMin, float2(dot(pq2, pq2), sgn * (v2.x * e2.y - v2.y * e2.x)));
            }

            float dPx = -sqrt(max(0.0, dMin.x)) * (dMin.y >= 0.0 ? 1.0 : -1.0);
            float triAA = max(fwidth(dPx), 0.75);
            if (discardInternal) {
                discard_fragment();
            }
            float cov = saturate(0.5 - dPx / triAA);
            if (cov <= 0.002) {
                discard_fragment();
            }
            float vT = saturate((evalPos.y - in.rect.y) / max(in.rect.w, 1.0));
            float4 col = (in.fillColorBottom.a >= 0.0) ? mix(in.fillColor, in.fillColorBottom, vT) : in.fillColor;
            if (triBorderW > 0.25 && in.borderColor.a > 0.002) {
                float borderBand = saturate((dPx + triBorderW) / triAA + 0.5) * in.borderColor.a;
                float outA = borderBand + col.a * (1.0 - borderBand);
                float3 outRGB = (outA > 1e-4)
                    ? (in.borderColor.rgb * borderBand + col.rgb * col.a * (1.0 - borderBand)) / outA
                    : col.rgb;
                col = float4(outRGB, outA);
            }
            float finalA = col.a * cov * opacity;
            if (finalA <= 0.002) {
                discard_fragment();
            }
            return float4(max(col.rgb, float3(0.0)), saturate(finalA));
        }

        // SubMode 2: Analytical trapezoid area-fill under/over a monotonic-X curve/sparkline
        if (subMode > 1.5) {
            float2 a = in.params2.xy;
            float2 b = in.params2.zw;
            float yBase = in.params3.x;
            float gradMinY = in.params3.y;
            float gradMaxY = max(in.params3.z, gradMinY + 1.0);
            float xLo = min(a.x, b.x);
            float xHi = max(a.x, b.x);
            if (evalPos.x < xLo || evalPos.x >= xHi) {
                discard_fragment();
            }
            float2 pL = (a.x <= b.x) ? a : b;
            float2 pR = (a.x <= b.x) ? b : a;
            float dx = max(pR.x - pL.x, 1e-4);
            float tX = saturate((evalPos.x - pL.x) / dx);
            float yLine = mix(pL.y, pR.y, tX);
            float spanH = abs(yBase - yLine);
            float heightAtten = saturate(spanH / aa);
            if (heightAtten <= 0.002) discard_fragment();
            float2 seg = pR - pL;
            float segLen = max(length(seg), 1e-4);
            float2 nDown = float2(-seg.y, seg.x) / segLen;
            float dFromCurve = dot(evalPos - pL, nDown);
            float isAboveBase = (yLine <= yBase) ? 1.0 : -1.0;
            float curveMask = smoothstep(-aa * 0.5, aa * 0.5, dFromCurve * isAboveBase);
            float baseMask = smoothstep(-aa * 0.5, aa * 0.5, (yBase - evalPos.y) * isAboveBase);
            float mask = curveMask * baseMask * heightAtten;
            if (mask <= 0.002) discard_fragment();
            float vT = saturate((evalPos.y - gradMinY) / (gradMaxY - gradMinY));
            float4 col = (in.fillColorBottom.a >= 0.0) ? mix(in.fillColor, in.fillColorBottom, vT) : in.fillColor;
            return float4(max(col.rgb, float3(0.0)), col.a * mask * opacity);
        }

        float dPx = 1e6;
        float gradT = 0.0;
        float dashMask = 1.0;

        if (subMode < 0.5) {
            float2 a = in.params2.xy;
            float2 b = in.params2.zw;
            float halfW = max(0.35, in.params3.x);
            float2 pa = evalPos - a;
            float2 ba = b - a;
            float baLen2 = dot(ba, ba);
            if (baLen2 < 1e-4) {
                if (capStyle > 0.5) {
                    discard_fragment();
                }
                dPx = length(pa) - halfW;
                gradT = 0.0;
            } else {
                float baLen = sqrt(baLen2);
                float clampedT = saturate(dot(pa, ba) / baLen2);
                gradT = clampedT;
                if (capStyle > 0.5) {
                    float2 dir = ba / baLen;
                    float along = dot(pa, dir);
                    float perp = abs(pa.x * (-dir.y) + pa.y * dir.x);
                    float endDist = max(-along, along - baLen);
                    float dx = max(endDist, 0.0);
                    float dy = max(perp - halfW, 0.0);
                    dPx = (endDist < 0.0 && perp < halfW) ? max(endDist, perp - halfW) : length(float2(dx, dy));
                } else {
                    dPx = length(pa - ba * clampedT) - halfW;
                }
                float dashLen = in.params3.y;
                float dashGap = in.params3.z;
                if (dashLen > 0.5 && dashGap > 0.5) {
                    float period = dashLen + dashGap;
                    float rawS = clampedT * baLen + in.params3.w;
                    float u = fmod(fmod(rawS + dashGap * 0.5, period) + period, period) - dashGap * 0.5;
                    float dDash = min(u, dashLen - u);
                    dashMask = smoothstep(-aa * 0.5, aa * 0.5, dDash);
                }
            }
        } else {
            float2 center = in.params2.xy;
            float arcR = max(1.0, in.params2.z);
            float halfW = max(0.35, in.params2.w);
            float startA = in.params3.x;
            float sweepA = in.params3.y;
            float absSweep = abs(sweepA);
            float2 rel = evalPos - center;
            float distC = length(rel);
            float pixA = atan2(rel.y, rel.x);
            float signedDelta = (sweepA >= 0.0) ? (pixA - startA) : (startA - pixA);
            float twoPi = 6.2831853;
            float wrapped = fmod(fmod(signedDelta, twoPi) + twoPi, twoPi);
            bool isFullCircle = (absSweep >= twoPi - 1e-3);
            float arcDistPx = wrapped * arcR;
            if (isFullCircle) {
                dPx = abs(distC - arcR) - halfW;
                gradT = wrapped / twoPi;
            } else if (wrapped <= absSweep) {
                dPx = abs(distC - arcR) - halfW;
                gradT = wrapped / max(absSweep, 1e-4);
            } else {
                float endA = startA + sweepA;
                float2 u0 = float2(cos(startA), sin(startA));
                float2 u1 = float2(cos(endA), sin(endA));
                float d0, d1;
                if (capStyle > 0.5) {
                    float rMin = max(0.0, arcR - halfW);
                    float rMax = arcR + halfW;
                    float proj0 = clamp(dot(rel, u0), rMin, rMax);
                    float proj1 = clamp(dot(rel, u1), rMin, rMax);
                    d0 = length(rel - u0 * proj0);
                    d1 = length(rel - u1 * proj1);
                    dPx = min(d0, d1);
                } else {
                    d0 = length(rel - u0 * arcR);
                    d1 = length(rel - u1 * arcR);
                    dPx = min(d0, d1) - halfW;
                }
                gradT = (d0 < d1) ? 0.0 : 1.0;
                float totalArcPx = absSweep * arcR;
                float insetPx = min(aa * 0.6, totalArcPx * 0.5);
                arcDistPx = (d0 < d1) ? insetPx : max(0.0, totalArcPx - insetPx);
            }
            float dashLen = in.params3.z;
            float dashGap = in.params3.w;
            if (dashLen > 0.5 && dashGap > 0.5) {
                float period = dashLen + dashGap;
                float effDashLen = dashLen;
                float effDashGap = dashGap;
                if (isFullCircle) {
                    float circ = twoPi * arcR;
                    float count = max(1.0, round(circ / period));
                    float duty = dashLen / period;
                    period = circ / count;
                    effDashLen = period * duty;
                    effDashGap = period - effDashLen;
                }
                float arcS = arcDistPx + in.params4.w;
                float u = fmod(fmod(arcS + effDashGap * 0.5, period) + period, period) - effDashGap * 0.5;
                float dDash = min(u, effDashLen - u);
                dashMask = smoothstep(-aa * 0.5, aa * 0.5, dDash);
            }
        }

        float coreAlpha = saturate(0.5 - dPx / aa) * dashMask;
        float glowAlpha = (glowPx > 0.5 && dPx > 0.0)
            ? exp(-dPx * dPx / max(glowPx * glowPx * 0.45, 1.0)) * 0.42 * dashMask
            : 0.0;
        float alpha = saturate(max(coreAlpha, glowAlpha));
        if (alpha <= 0.002) discard_fragment();
        float4 col = (in.fillColorBottom.a >= 0.0) ? mix(in.fillColor, in.fillColorBottom, gradT) : in.fillColor;
        return float4(max(col.rgb, float3(0.0)), col.a * alpha * opacity);
    }

    // Mode 10: N-Body Calibrated Apple Liquid Glass SDF Field (up to 10 live capsules + capillary ripple waves!)
    // Uses ZeroKit's exact macOS 27 calibrated Apple Liquid Glass optics (0.31/255 MAE): variable-blur inner refraction,
    // 2-tap BlurFill, outer refraction, MaxLuma + decoupled FaceColorMatrix, edge bleed, erfc ring shadow,
    // @2 CASDFKeyFillHighlightEffect + vibrant rim + meniscus catch-light, and 0.5pt outer bevel (ZERO fake plastic blobs!).
    if (mode > 9.5) {
        float backing = max(in.params1.w, 1.0);
        float gs = saturate(glassStrength);
        float2 pPt = (in.rect.xy + in.localTopLeft) / backing;
        float meniscus = 0.0;
        float dPt = evalLiquidFieldSDF(pPt, liquidField, meniscus);
        float aaPt = max(fwidth(dPt), 1e-4);
        float coverage = saturate(0.5 - dPt / aaPt);

        float userFrost = saturate(liquidField.meta.z);
        float reduceTransp = in.params2.x;

        // Smooth SDF gradient + traveling capillary ripple wave perturbation
        float eps = 0.55;
        float tmpM = 0.0;
        float dx = evalLiquidFieldSDF(pPt + float2(eps, 0.0), liquidField, tmpM) - dPt;
        float dy = evalLiquidFieldSDF(pPt + float2(0.0, eps), liquidField, tmpM) - dPt;
        float2 baseNrm = normalize(float2(dx, dy) + float2(1e-5, 0.0));

        int rCount = min(3, int(liquidField.meta.w + 0.5));
        float2 rippleNrm = float2(0.0);
        for (int ri = 0; ri < rCount; ++ri) {
            float4 rp = liquidField.ripples[ri];
            if (rp.w > 0.002 && rp.z < 1.8) {
                float2 dv = pPt - rp.xy;
                float dist = length(dv);
                float front = rp.z * 210.0;
                float env = exp(-rp.z * 2.8) * exp(-abs(dist - front) * 0.024) * rp.w;
                float wave = sin(dist * 0.24 - rp.z * 17.0) * env;
                rippleNrm += (dv / max(dist, 2.0)) * wave * 0.24;
            }
        }
        float2 nrm = normalize(baseNrm + rippleNrm);

        // Clean grounded SDF drop shadow outside the fused glass silhouette
        float shadMen = 0.0;
        float dShad = evalLiquidFieldSDF(pPt - float2(0.0, 9.0), liquidField, shadMen);
        float shadAlpha = smoothstep(22.0, -2.0, dShad) * mix(0.42, 0.16, lightMode) * (1.0 - coverage);

        // Exact Apple `glass_background` outer 0.5pt dark bevel (`stroke_mode = 1`, Schlick p = 0.5)
        float kfhBg = 0.0;
        if (dPt >= -aaPt && dPt < 0.5 + aaPt) {
            float bgEdge = saturate(dPt / aaPt + 0.5) * saturate((0.5 - dPt) / aaPt + 0.5);
            float tB = saturate(dPt / 0.5);
            float fallB = (tB < 1.0) ? (0.25 + 0.75 * (1.0 - tB)) : 0.0;
            float cosSpread = mix(0.25881904, -0.10452846, lightMode);
            float invSpread = 1.0 / max(1.0 - cosSpread, 1e-6);
            float ndotlBg = -nrm.y;
            float lkB = saturate(( ndotlBg - cosSpread) * invSpread) * fallB * bgEdge;
            float lfB = saturate((-ndotlBg - cosSpread) * invSpread) * fallB * bgEdge;
            kfhBg = (lkB / max(1.0 + 0.5 * (1.0 - lkB), 1e-6) + lfB / max(1.0 + 0.5 * (1.0 - lfB), 1e-6)) * gs;
        }
        if (coverage <= 0.002 && kfhBg <= 1e-5 && shadAlpha <= 0.002) discard_fragment();

        float2 minUV = float2(0.001);
        float2 maxUV = max(in.uvScale - float2(0.001), float2(0.002));
        float2 dispDir = nrm * backing * in.invRes;
        float2 texSize0 = float2(float(max(1u, glassMipTex.get_width(0))), float(max(1u, glassMipTex.get_height(0))));
        float2 quarterTexel = float2(0.25) / texSize0;

        float3 col = float3(0.0);
        if (coverage > 0.002) {
            if (reduceTransp > 0.5) {
                col = (lightMode > 0.5) ? float3(0.92, 0.94, 0.97) : float3(0.16, 0.19, 0.25);
            } else {
                float negD = -dPt;
                float innerDisp = appleRefractionOffset(negD, 1.0 / 20.0, -60.0 * gs);
                float2 refrUV = clamp(in.sampleUV + innerDisp * dispDir, minUV, maxUV);

                // Step 1: Variable-blur inner refraction (frost=0 Apple Clear Glass -> frost=1 Apple Regular Glass)
                float refrD = innerDisp + dPt;
                float bd0 = -36.0;
                float bd1 = -1.0;
                float s0 = saturate((refrD - bd0) / max(bd1 - bd0, 1e-4));
                float s1 = saturate((refrD - bd1) / 1.0);
                float blurAlpha = 0.8 - s0 * 0.4 - s1 * (-0.1);
                float effBlurR = blurAlpha * 5.0 * userFrost;
                float baseLod = appleBlurRadiusToLod(effBlurR);
                float4 baseRaw = (effBlurR < 0.25)
                    ? zkSanitize4(sceneTex.sample(s, refrUV))
                    : glassMipTex.sample(sMip, refrUV, level(baseLod));
                float3 baseRGB = baseRaw.rgb / max(baseRaw.a, 1e-6);

                // Step 2: BlurFill (2-tap diagonal mip lookup at r=8, scaled by frost)
                float bfLod = appleBlurRadiusToLod(mix(1.5, 8.0, userFrost));
                float2 bfOff = float2(bfLod) * quarterTexel;
                float4 bf0 = glassMipTex.sample(sMip, clamp(in.sampleUV + bfOff, minUV, maxUV), level(bfLod));
                float4 bf1 = glassMipTex.sample(sMip, clamp(in.sampleUV - bfOff, minUV, maxUV), level(bfLod));
                float4 bfAvg = (bf0 + bf1) * 0.5;
                float3 bfRGB = bfAvg.rgb / max(bfAvg.a, 1e-6);

                float3 blendedDark = 0.9 * min(baseRGB, bfRGB) + 0.1 * baseRGB;
                float3 blendedLight = 0.9 * max(baseRGB, bfRGB) + 0.1 * baseRGB;
                float3 faceRGB = mix(mix(blendedDark, blendedLight, lightMode), bfRGB, 0.5 * userFrost);

                // Step 3: Outer Refraction (+49/39.2, opacity 0.6 on d in [-1, 0])
                float outerDisp = appleRefractionOffset(negD, 1.0 / 39.2, 49.0 * gs);
                float4 outerRaw = glassMipTex.sample(sMip, clamp(in.sampleUV + outerDisp * dispDir, minUV, maxUV), level(max(0.0, baseLod - 0.5)));
                float3 outerRGB = outerRaw.rgb / max(outerRaw.a, 1e-6);
                float rt = saturate(dPt + 1.0) * 0.6;
                faceRGB = mix(faceRGB, outerRGB, rt);

                // Step 4: MaxLuma Soft Compression + Decoupled Luma/Chroma FaceColorMatrix
                float darkMlc = mix(0.25, 0.65, userFrost);
                float3 darkPre = appleApplyMaxLuma(faceRGB, darkMlc);
                float3 darkCol = appleApplyGlassMatrix(darkPre, 1.125, mix(0.04, 0.125, userFrost), 1.3, float4(0.0));
                float3 lightPre = appleApplyMaxLuma(faceRGB, 1.0 - 0.94);
                float3 lightCol = appleApplyGlassMatrix(lightPre, 1.03, mix(0.16, 0.40, userFrost), 1.2, float4(1.0, 1.0, 1.0, mix(0.06, 0.20, userFrost)));
                col = mix(darkCol, lightCol, lightMode);

                // Step 5: Edge Bleed (68.6pt, op=0.8 Dark / 0.5 Light, scaled by frost)
                float bleedOp = mix(0.8, 0.5, lightMode) * userFrost;
                if (bleedOp > 0.001) {
                    float bleedDisp = appleRefractionOffset(negD, 1.0 / 68.6, 68.6 * gs);
                    float lodBleed = appleBlurRadiusToLod(68.6);
                    float4 bRaw = glassMipTex.sample(sMip, clamp(in.sampleUV + bleedDisp * dispDir, minUV, maxUV), level(lodBleed));
                    float3 bRGB = bRaw.rgb / max(bRaw.a, 1e-6);
                    float3 bCmDark = appleApplyGlassMatrix(bRGB, 0.5, 0.125, 1.0, float4(0.0));
                    float3 bCmLight = appleApplyGlassMatrix(bRGB, 1.0, 0.9, 1.2, float4(0.0));
                    float3 bCm = mix(bCmDark, bCmLight, lightMode);
                    float bDist = saturate(1.0 - dPt);
                    float fLuma = saturate(dot(col, float3(0.2125, 0.7154, 0.0721)));
                    float dl = mix(1.0 - fLuma, fLuma, lightMode);
                    float tm = (dl * dl) * bDist;
                    float bw = (tm * tm) * bleedOp;
                    col = mix(col, bCm, bw);
                }

                // Step 6: Ring Shadow (offset +8pt down along fused N-body SDF, stroke 4pt, blur 5pt, opacity 0.06)
                float rsMen = 0.0;
                float rsD = evalLiquidFieldSDF(pPt - float2(0.0, 8.0), liquidField, rsMen);
                float rd0 = rsD / 5.0;
                float rsBand = saturate(appleApproxErfcHalf(rd0 * 0.7071) - appleApproxErfcHalf((rd0 + 0.8) * 0.7071));
                col *= (1.0 - 0.06 * rsBand);

                // Step 7: Exact @2 CASDFKeyFillHighlightEffect + appleVibrantRimColor + meniscus catch-light
                float ndotl = -nrm.y;
                float tS = saturate(negD / 1.0);
                float fS = (tS < 1.0) ? (0.25 + 0.75 * (1.0 - tS)) : 0.0;
                float aaS = saturate(negD / aaPt + 0.5) * saturate((1.0 - negD) / aaPt + 0.5);
                float lkS = saturate(ndotl) * fS * aaS;
                float lfS = saturate(-ndotl) * fS * aaS;

                float spDiff = cos(1.5707963 * 0.65);
                float invSpDiff = 1.0 / max(1.0 - spDiff, 1e-6);
                float tD = saturate(negD / 8.0);
                float fD = 1.0 - tD;
                float aaD = saturate(negD / aaPt + 0.5) * saturate((8.0 - negD) / aaPt + 0.5);
                float lkD = saturate(( ndotl - spDiff) * invSpDiff) * fD * aaD;
                float lfD = saturate((-ndotl - spDiff) * invSpDiff) * fD * aaD;
                float dk = lkD / max(1.0 + 11.3333 * (1.0 - lkD), 1e-6);
                float df = lfD / max(1.0 + 11.3333 * (1.0 - lfD), 1e-6);

                float menRim = meniscus * fS * aaS * 0.35;
                float rimA = saturate((lkS + lfS + dk + df + menRim) * gs);
                float3 vDst = appleVibrantRimColor(col);
                col = saturate(col * (1.0 - rimA) + vDst * rimA);
                float edrBoost10 = (in.styleAux.x >= 4.999) ? max(0.0, in.params2.z) : 0.0;
                if (edrBoost10 > 0.001) {
                    col += float3((lkS + lfS + menRim) * gs * edrBoost10);
                }
            }
        }

        // Step 8: Composite fused calibrated Liquid Glass + 0.5pt outer dark bevel + grounded shadow
        if (in.styleAux.x >= 4.999 && kfhBg > 1e-5 && coverage < 0.999) {
            float4 bgM0Raw = glassMipTex.sample(sMip, clamp(in.sampleUV, minUV, maxUV), level(0.0));
            float3 bgM0 = bgM0Raw.rgb / max(bgM0Raw.a, 1e-6);
            float3 bgCmDark = appleApplyGlassMatrix(appleApplyMaxLuma(bgM0, 1.0 - 0.35), 1.125, 0.125, 1.3, float4(0.0));
            float3 bgCmLight = appleApplyGlassMatrix(appleApplyMaxLuma(bgM0, 1.0 - 0.94), 1.03, 0.40, 1.2, float4(1.0, 1.0, 1.0, 0.2));
            float3 bgCm = min(mix(bgCmDark, bgCmLight, lightMode), bgM0);
            float3 ext = mix(bgM0, bgCm, kfhBg);
            float3 darkened = saturate(ext * (1.0 + (-0.25 * kfhBg) * (3.0 - 2.0 * ext)));
            float extA = (1.0 - coverage) * kfhBg;
            float outA = saturate(coverage + extA + shadAlpha);
            if (outA <= 0.001) discard_fragment();
            float3 outRGB = (col * coverage + darkened * extA) / outA;
            return float4((in.styleAux.x >= 4.999 && in.params2.z > 0.001) ? max(outRGB, float3(0.0)) : saturate(outRGB), outA * opacity);
        }

        if (in.styleAux.x < 4.999 && coverage > 0.002) {
            float w84, w97, w01, w07, w12, w14, w26;
            appleEraWeights(in.styleAux.x, in.styleAux.y, w84, w97, w01, w07, w12, w14, w26);
            float2 uvM = clamp(in.localTopLeft / max(in.rect.zw, float2(1.0)), 0.0, 1.0);
            float4 fRaw = glassMipTex.sample(sMip, clamp(in.sampleUV, minUV, maxUV), level(2.8));
            float3 c14 = mix(fRaw.rgb / max(fRaw.a, 1e-6), mix(float3(0.14, 0.15, 0.17), float3(0.96, 0.97, 0.99), lightMode), 0.65);
            float hair14 = saturate((-dPt) / aaPt + 0.5) * (1.0 - smoothstep(0.50, 1.05, -dPt));
            c14 = mix(c14, mix(float3(1.0), float3(0.0), lightMode), hair14 * 0.22);
            float3 c12 = ios6GlossShade(mix(float3(0.11, 0.30, 0.68), float3(0.12, 0.34, 0.74), lightMode), uvM, in.pixelPos, lightMode, 0.85);
            float3 c07 = leopard2007Shade(in.styleAux.y > 0.5 ? float3(0.14, 0.45, 0.90) : float3(0.09, 0.34, 0.76), uvM, in.pixelPos, in.styleAux.y, 1.0);
            float3 c01 = aquaGelShade(in.styleAux.y > 0.5 ? float3(0.10, 0.46, 0.94) : float3(0.06, 0.32, 0.76), uvM, float2(64.0, 64.0), 1.0);
            float3 c97 = platinum1997Shade(float3(0.84, 0.84, 0.86), uvM, in.pixelPos, in.rect.zw, backing, 0.0);
            float rim84 = saturate((-dPt) / aaPt + 0.5) * (1.0 - smoothstep(1.6, 2.2, -dPt));
            float3 c84 = mix(float3(1.0, 1.0, 0.98), float3(0.0), rim84);
            col = saturate(c84 * w84 + c97 * w97 + c01 * w01 + c07 * w07 + c12 * w12 + c14 * w14 + col * w26);
        }

        float outA = saturate(coverage + shadAlpha);
        if (outA <= 0.002) discard_fragment();
        float3 finalRGB = (col * coverage) / max(outA, 1e-4);
        float dither = (interleavedGradientNoise(in.position.xy) - 0.5) / 255.0;
        return float4((in.styleAux.x >= 4.999 && in.params2.z > 0.001) ? max(finalRGB + dither, float3(0.0)) : saturate(finalRGB + dither), outA * opacity);
    }

    // Mode 9: True Analytical Ray-Traced 3D Refractive Crystal Sphere (morphs seamlessly 2D Liquid Glass <-> 3D Zeiss Crystal Sphere!)
    if (mode > 8.5) {
        float R = max(min(halfSize.x, halfSize.y), 2.0);
        float2 p = in.localPos / R;
        float r2 = dot(p, p);
        float r = sqrt(r2);
        float aa = max(1.6 / R, fwidth(r));
        float sphereMask = 1.0 - smoothstep(1.0 - aa, 1.0 + aa * 0.25, r);
        if (sphereMask <= 0.001) {
            discard_fragment();
        }
        float morph = saturate(in.params2.x);
        float yaw = in.params2.y;
        float pitch = in.params2.z;
        float reduceTransp = in.params2.w;
        float hovered = in.params1.y;
        float z = sqrt(max(0.0, 1.0 - min(r2, 0.9999)));
        float3 N = normalize(float3(p.x, -p.y, max(0.03, z)));
        float3 V = float3(0.0, 0.0, 1.0);
        float ndotv = saturate(N.z);

        // Real Snell double-refraction + RGB chromatic dispersion sampling live sceneTex (3D extruded serif letters!)
        float3 refracted;
        if (reduceTransp > 0.5) {
            refracted = (lightMode > 0.5) ? float3(0.88, 0.91, 0.96) : float3(0.14, 0.17, 0.24);
        } else {
            // Convex glass magnification in center + smooth optical edge bending near grazing equator
            float lensPower = mix(0.20, 0.58, morph);
            float edgeBend = 1.0 + (1.0 - z) * mix(0.55, 1.95, morph);
            float2 baseShift = -N.xy * lensPower * edgeBend * halfSize * in.invRes;
            float disp = mix(0.02, 0.068, morph) * (0.20 + 0.80 * (1.0 - z));
            float2 uvMin = float2(0.001);
            float2 uvMax = max(uvMin + float2(0.001), in.uvScale - float2(0.001));
            float2 uvR = clamp(in.sampleUV + baseShift * (1.0 - disp), uvMin, uvMax);
            float2 uvG = clamp(in.sampleUV + baseShift,                uvMin, uvMax);
            float2 uvB = clamp(in.sampleUV + baseShift * (1.0 + disp), uvMin, uvMax);
            float3 sharpRefr = float3(
                sceneTex.sample(s, uvR).r,
                sceneTex.sample(s, uvG).g,
                sceneTex.sample(s, uvB).b
            );
            float3 blurRefr = float3(
                glassMipTex.sample(sMip, uvR, level(mix(1.6, 1.1, morph))).r,
                glassMipTex.sample(sMip, uvG, level(mix(1.6, 1.1, morph))).g,
                glassMipTex.sample(sMip, uvB, level(mix(1.6, 1.1, morph))).b
            );
            float blurMix = mix(0.34, 0.08 + 0.42 * pow(1.0 - z, 1.5), morph);
            refracted = mix(sharpRefr, blurRefr, blurMix);
        }

        // Physical optical Beer-Lambert glass tint (ultra-clear center, cool sapphire optical thickness at rim)
        float3 glassTint = (lightMode > 0.5)
            ? mix(float3(0.97, 0.99, 1.0), float3(0.84, 0.90, 0.99), pow(1.0 - z, 1.3))
            : mix(float3(0.95, 0.98, 1.04), float3(0.58, 0.74, 1.08), pow(1.0 - z, 1.25));
        float3 col = refracted * glassTint;

        // Subtle iridescent sapphire/amethyst core glow in 2D mode that smoothly clarifies into crystal glass in 3D!
        float3 core2D = (lightMode > 0.5)
            ? mix(float3(0.62, 0.72, 0.98), float3(0.88, 0.76, 0.98), p.x * 0.5 + 0.5)
            : mix(float3(0.24, 0.34, 0.68), float3(0.46, 0.28, 0.64), p.x * 0.5 + 0.5);
        col = mix(col, core2D, (1.0 - morph) * (lightMode > 0.5 ? 0.22 : 0.34));

        // Analytical 3D Studio Lighting & Softbox Reflection (tracks book yaw/pitch orbit live!)
        float3 refl = reflect(-V, N);
        float3 L1 = normalize(float3(-0.44 - yaw * 0.65, 0.60 + pitch * 0.35, 0.66));
        float3 H1 = normalize(L1 + V);
        float3 L2 = normalize(float3(0.56 - yaw * 0.35, -0.50, 0.44));
        float3 H2 = normalize(L2 + V);

        // Schlick Fresnel grazing mirror reflection
        float fresnel = 0.04 + 0.96 * pow(1.0 - ndotv, mix(3.2, 4.0, morph));
        float3 envSky = (lightMode > 0.5) ? float3(1.0, 1.0, 1.0) : float3(0.76, 0.87, 1.0);
        float3 envFloor = (lightMode > 0.5) ? float3(0.84, 0.82, 0.78) : float3(0.08, 0.12, 0.22);
        float3 envCol = mix(envFloor, envSky, smoothstep(-0.22, 0.55, refl.y));

        // Curved studio overhead skylight window reflected across upper-left sphere dome!
        float sbX = abs(refl.x + 0.34 + yaw * 0.52);
        float sbY = abs(refl.y - 0.52 - pitch * 0.28);
        float softbox = (1.0 - smoothstep(0.15, 0.26, sbX)) * (1.0 - smoothstep(0.10, 0.19, sbY));
        // Secondary narrow side-strip reflection on right rim
        float stripX = abs(refl.x - 0.72 + yaw * 0.35);
        float stripY = abs(refl.y - 0.08);
        float sideStrip = (1.0 - smoothstep(0.05, 0.12, stripX)) * (1.0 - smoothstep(0.28, 0.46, stripY));

        // Pinpoint specular + glossy dome sheen + lower-right focused internal caustic bounce
        float specSharp = pow(saturate(dot(N, H1)), mix(52.0, 210.0, morph)) * mix(0.45, 1.35, morph);
        float specBroad = pow(saturate(dot(N, H1)), 18.0) * mix(0.10, 0.22, morph);
        float internalCaustic = pow(saturate(dot(N, H2)), 8.0) * (1.0 - ndotv * 0.45) * mix(0.16, 0.56, morph);
        float3 causticCol = (lightMode > 0.5) ? float3(1.0, 0.95, 0.82) : float3(0.45, 0.74, 1.0);

        // Prismatic optical dispersion rim
        float rimBand = pow(1.0 - ndotv, 5.2);
        float3 prismRim = mix(float3(0.62, 0.84, 1.0), float3(0.88, 0.68, 1.0), saturate(-N.y * 0.5 + 0.5));

        col = mix(col, envCol, fresnel * mix(0.26, 0.58, morph));
        col += float3(1.0, 0.995, 0.985) * (softbox * 0.64 * morph + sideStrip * 0.24 * morph + specSharp + specBroad);
        col += causticCol * internalCaustic;
        col += prismRim * rimBand * (mix(0.32, 0.88, morph) + hovered * 0.18);

        // Physical glass outer-edge total-internal-reflection darkening
        col *= mix(0.82, 1.0, smoothstep(0.0, 0.18, ndotv));
        // Subtle crisp glass hairline border
        float rimLine = smoothstep(1.0 - 2.4 / R, 1.0 - 0.8 / R, r);
        col = mix(col, float3(1.0, 1.0, 1.0), rimLine * (0.28 + 0.18 * morph));

        // 40-Year Apple Wait Cursor ("Beach Ball") Era Morph (1984 -> 1997 -> 2001 -> 2009 -> 2014 -> 2026 Liquid Glass!)
        if (in.params3.y > 0.5 && in.styleAux.x < 4.999) {
            float w84, w97, w01, w07, w12, w14, w26;
            appleEraWeights(in.styleAux.x, in.styleAux.y, w84, w97, w01, w07, w12, w14, w26);
            float eraWeight = saturate(1.0 - w26);
            if (eraWeight > 0.001) {
                float backing = max(in.params1.w, 1.0);
                float spin = in.params3.x;

                // Spherical projection in 3D mode (wraps pinwheel wedges around the rotating 3D sphere + tracks yaw/pitch!)
                float cy = cos(-yaw * 0.48 * morph), sy = sin(-yaw * 0.48 * morph);
                float cp = cos(-pitch * 0.48 * morph), spA = sin(-pitch * 0.48 * morph);
                float3 Nrot = float3(N.x * cy + N.z * sy, N.y, -N.x * sy + N.z * cy);
                Nrot = float3(Nrot.x, Nrot.y * cp - Nrot.z * spA, Nrot.y * spA + Nrot.z * cp);
                float2 flatUV = p;
                float nxyLen = length(Nrot.xy);
                float2 sphUV = (nxyLen > 1e-4) ? (Nrot.xy / nxyLen) * (asin(min(nxyLen, 0.9995)) / 1.5707963) : float2(0.0);
                float2 bp = mix(flatUV, sphUV, morph * 0.86);
                float br = length(bp);
                float ang = atan2(bp.y, bp.x) + spin;

                // Shared analytical 6-wedge rainbow pinwheel evaluator (smooth AA seams even at hub!)
                float wSL = w07 + w12;
                float twist = 1.55 * w01 + 1.88 * wSL + 1.42 * w14;
                float rawSector = fract((ang + br * twist) / 6.2831853 + 1.0) * 6.0;
                int sIdx = int(floor(rawSector)) % 6;
                int sNext = (sIdx + 1) % 6;
                float sFrac = fract(rawSector);
                float seamW = max(0.025, 1.8 / max(R * max(br, 0.08), 4.0));
                float blendNext = smoothstep(1.0 - seamW, 1.0, sFrac);

                // Per-era calibrated Apple Rainbow Pinwheel palettes (2001 candy Aqua, 2009 deep jewel SL, 2014 flat HIG)
                float3 palAqua[6] = {
                    float3(0.98, 0.16, 0.16), float3(1.00, 0.58, 0.04), float3(1.00, 0.90, 0.10),
                    float3(0.16, 0.84, 0.24), float3(0.08, 0.54, 1.00), float3(0.66, 0.24, 0.94)
                };
                float3 palSL[6] = {
                    float3(0.92, 0.12, 0.16), float3(0.98, 0.48, 0.04), float3(0.98, 0.82, 0.06),
                    float3(0.12, 0.76, 0.24), float3(0.06, 0.44, 0.94), float3(0.56, 0.18, 0.88)
                };
                float3 palYos[6] = {
                    float3(1.00, 0.23, 0.19), float3(1.00, 0.58, 0.00), float3(1.00, 0.80, 0.00),
                    float3(0.20, 0.78, 0.35), float3(0.00, 0.48, 1.00), float3(0.69, 0.32, 0.87)
                };
                float3 cAqua = mix(palAqua[sIdx], palAqua[sNext], blendNext);
                float3 cSL   = mix(palSL[sIdx],   palSL[sNext],   blendNext);
                float3 cYos  = mix(palYos[sIdx],  palYos[sNext],  blendNext);
                // Soft anti-aliased hub center blend (prevents pinwheel pixel shimmer at r ~ 0)
                float hubT = 1.0 - smoothstep(0.0, 4.5 / R, br);
                cAqua = mix(cAqua, float3(0.96, 0.98, 1.00), hubT * 0.42);
                cSL   = mix(cSL,   float3(0.92, 0.94, 0.98), hubT * 0.32);
                cYos  = mix(cYos,  float3(0.98, 0.98, 0.99), hubT * 0.22);

                float ndotl = saturate(dot(N, L1));
                float3 eraAccum = float3(0.0);

                // 1) 1984 System 1: Classic 1-bit 4-quadrant B&W Wait Ball (Bayer-dithered 3D sphere shading when morph > 0!)
                if (w84 > 0.001) {
                    float qVal = sin(2.0 * ang);
                    float isWhiteQuad = step(0.0, qVal);
                    float shade3D = mix(1.0, 0.38 + 0.62 * ndotl, morph);
                    float thresh = mac1984Bayer(in.pixelPos, backing);
                    float monoWhite = (morph > 0.05) ? step(thresh, shade3D) : 1.0;
                    float mono = isWhiteQuad * monoWhite;
                    float ring84 = step(1.0 - (2.0 * backing) / R, r);
                    float3 col84 = mix(float3(0.02, 0.02, 0.02), float3(0.99, 0.99, 0.98), mono * (1.0 - ring84));
                    eraAccum += col84 * w84;
                }

                // 2) 1997 Mac OS 8 Platinum: Shaded 4-quadrant Obsidian & Brushed Silver Platinum Beachball!
                if (w97 > 0.001) {
                    float qSin = sin(2.0 * ang);
                    float qFW = max(0.025, 2.2 / max(R * max(br, 0.08), 4.0));
                    float qWhite = smoothstep(-qFW, qFW, qSin);
                    float3 darkQuad = mix(float3(0.08, 0.09, 0.12), float3(0.20, 0.22, 0.27), saturate(0.5 - p.y * 0.5));
                    float3 lightQuad = mix(float3(0.76, 0.78, 0.83), float3(0.95, 0.96, 0.98), saturate(0.5 - p.y * 0.5));
                    float3 col97 = mix(darkQuad, lightQuad, qWhite);
                    float diff97 = mix(0.88 + 0.12 * (0.5 - p.y * 0.5), 0.44 + 0.66 * ndotl, morph);
                    col97 *= diff97;
                    float spec97 = pow(saturate(dot(N, H1)), mix(28.0, 96.0, morph)) * mix(0.28, 0.85, morph);
                    col97 += float3(1.0) * spec97;
                    float bevel97 = smoothstep(1.0 - 3.6 * backing / R, 1.0 - 1.5 * backing / R, r) * (1.0 - smoothstep(1.0 - 1.5 * backing / R, 1.0, r));
                    col97 = mix(col97, float3(0.94, 0.95, 0.98), bevel97 * 0.35 * (0.5 - p.y * 0.5));
                    float border97 = smoothstep(1.0 - 1.8 * backing / R, 1.0 - 0.5 * backing / R, r);
                    col97 = mix(col97, float3(0.12, 0.13, 0.16), border97 * 0.92);
                    eraAccum += saturate(col97) * w97;
                }

                // 3) 2001 OS X Aqua: Iconic Candy-Gel Rainbow Beachball ("SBOD") with clean smooth top white glass dome + bottom inner glow!
                if (w01 > 0.001) {
                    float3 col01 = mix(cAqua, refracted * 0.35 + cAqua * 0.72, 0.12 * morph);
                    // Spherical marble shading + luminous backlit lower crescent (classic Aqua candy-glass!)
                    col01 *= mix(0.76, 1.06, smoothstep(0.0, 0.65, ndotv));
                    float lowerGlow = smoothstep(0.0, 0.78, p.y) * smoothstep(0.96, 0.42, r) * 0.28;
                    col01 = saturate(col01 + mix(cAqua, float3(1.0), 0.45) * lowerGlow);
                    // Signature 2001 Aqua top white oval glass gel reflection (smooth, NO harsh rectangular softbox!)
                    float2 gp = (p - float2(0.0, -0.42)) / float2(0.58, 0.32);
                    float gelDome = (1.0 - smoothstep(0.45, 1.0, dot(gp, gp))) * smoothstep(0.32, 0.62, ndotv);
                    float gelFade = saturate((-p.y - 0.06) * 1.40);
                    col01 = mix(col01, float3(1.0), gelDome * mix(0.64, 0.56, morph) * (0.40 + 0.60 * gelFade));
                    // Silky spherical 3D specular + subtle Fresnel glass rim
                    float spec01 = pow(saturate(dot(N, H1)), 36.0) * 0.28 * morph;
                    col01 += float3(1.0) * spec01;
                    col01 = mix(col01, envCol, fresnel * 0.18 * morph);
                    float border01 = smoothstep(1.0 - 2.0 * backing / R, 1.0 - 0.5 * backing / R, r);
                    col01 = mix(col01, float3(0.08, 0.14, 0.24), border01 * 0.52);
                    eraAccum += saturate(col01) * w01;
                }

                // 4) 2009 Snow Leopard: Glossy High-Contrast Jewel-Tone Rainbow Beachball!
                if (wSL > 0.001) {
                    float3 col07 = mix(cSL, refracted * 0.25 + cSL * 0.80, 0.12 * morph);
                    col07 *= mix(0.68, 1.06, smoothstep(0.0, 0.58, ndotv));
                    // Crisp Snow Leopard curved upper glass dome sheen (smooth, zero blocky softbox!)
                    float2 sp07 = (p - float2(0.0, -0.45)) / float2(0.56, 0.28);
                    float dome07 = (1.0 - smoothstep(0.52, 1.0, dot(sp07, sp07))) * smoothstep(0.28, 0.58, ndotv);
                    col07 = mix(col07, float3(1.0), dome07 * mix(0.42, 0.36, morph));
                    float spec07 = pow(saturate(dot(N, H1)), 48.0) * 0.26 * morph;
                    col07 += float3(1.0) * spec07;
                    col07 = mix(col07, envCol, fresnel * 0.20 * morph);
                    float border07 = smoothstep(1.0 - 1.8 * backing / R, 1.0 - 0.5 * backing / R, r);
                    col07 = mix(col07, float3(0.14, 0.16, 0.20), border07 * 0.56);
                    col07 = mix(col07, float3(1.0), rimLine * 0.22);
                    eraAccum += saturate(col07) * wSL;
                }

                // 5) 2014 Yosemite / El Capitan: Clean Flat Modern Rainbow Pinwheel (clean satin-matte 3D sphere, ZERO glare!)
                if (w14 > 0.001) {
                    float3 col14 = cYos;
                    float diff14 = mix(1.0, 0.74 + 0.30 * ndotl, morph);
                    col14 *= diff14;
                    col14 += float3(1.0) * (pow(saturate(dot(N, H1)), 14.0) * 0.10 * morph);
                    col14 = mix(col14, envCol, fresnel * 0.12 * morph);
                    col14 = mix(col14, float3(1.0), rimLine * (0.12 + 0.10 * morph));
                    eraAccum += saturate(col14) * w14;
                }

                float3 eraCol = eraAccum / max(eraWeight, 1e-4);
                col = mix(col, eraCol, eraWeight);
            }
        }

        float dither = (interleavedGradientNoise(in.position.xy) - 0.5) / 255.0;
        return float4(saturate(col + dither), sphereMask * opacity);
    }

    // Mode 8: Live-Reversed macOS 27.2 Window & Sidebar Materials (empirically calibrated 1:1 against macOS 27.2 WindowServer!)
    //   params2.y == 0: NSGlassEffectView Sidebar (blur=10, innerRefr=-60/20, outerRefr=0, bleed=0, kfh=0,
    //                   Dark: White=0.50, Black=0.10, Sat=0.60 + 10% CAChameleon; Light: White=1.03, Black=0.40, Sat=1.20, Fill=(1,1,1,0.20), MaxLuma=0.85 + 5% CAChameleon)
    //   params2.y == 1: CUIWindowFrameLayer windowBackground (#1E1E1E + 10% CAChameleon dark / #FFFFFF + 2% light)
    //   params2.y == 2: NSVisualEffectView.underWindowBackground / .sidebar (blur=30, sat=2.4, Dark: #282828@0.80 + max(0.140) + 5% Chameleon)
    if (mode > 7.5) {
        float backing = max(in.params1.w, 1.0);
        float2 pPt = in.localPos / backing;
        float2 halfPt = max(halfSize / backing, float2(1.0));
        float rPt = min(radius / backing, min(halfPt.x, halfPt.y));

        float3 sdf = (in.params2.x > 0.5 && rPt > 0.5)
            ? appleSupercircleSDF(pPt, halfPt, rPt)
            : sdRoundedRectWithNormal(pPt, halfPt, rPt);
        float dPt = sdf.x;
        float2 nrm = sdf.yz;
        float aaPt = max(fwidth(dPt), 1e-4);
        float coverage = saturate(0.5 - dPt / aaPt);
        if (coverage <= 0.002) discard_fragment();

        float2 minUV = float2(0.0005);
        float2 maxUV = max(in.uvScale - float2(0.0005), float2(0.002));
        float2 texSize0 = float2(float(max(1u, glassMipTex.get_width(0))), float(max(1u, glassMipTex.get_height(0))));
        float2 quarterTexel = float2(0.25) / texSize0;

        // Smooth ambient desktop color for Apple's CAChameleonLayer wallpaper tinting
        float4 chamRaw = glassMipTex.sample(sMip, clamp(in.sampleUV, minUV, maxUV), level(4.2));
        float3 chamRGB = (chamRaw.a > 1e-4) ? saturate(chamRaw.rgb / chamRaw.a) : float3(0.25);

        float variant = in.params2.y;
        float3 col = float3(0.0);

        if (variant > 2.5) {
            // Variant 3: Authentic macOS 26/27 borderless top menu bar progressive blur scrim (zero hard bottom edge!)
            float yPt = max(0.0, in.localTopLeft.y / backing);
            float hPt = max(24.0, (in.rect.w / backing) - rPt);
            float t = saturate(yPt / hPt);
            float erfcMask = 0.5 * approxErfc((yPt - hPt * 0.48) / (1.41421356 * (hPt * 0.22)));
            float mask = saturate(erfcMask * smoothstep(1.0, 0.80, t));
            if (mask <= 0.002) discard_fragment();
            float lod = mix(0.0, 2.35, mask);
            float4 bRaw = glassMipTex.sample(sMip, clamp(in.sampleUV, minUV, maxUV), level(lod));
            float3 bRGB = (bRaw.a > 1e-4) ? saturate(bRaw.rgb / bRaw.a) : chamRGB;
            float3 scrimRGB = (in.fillColor.a > 0.001) ? mix(bRGB, in.fillColor.rgb, saturate(in.fillColor.a * mask)) : bRGB;
            float dither = (interleavedGradientNoise(in.position.xy) - 0.5) / 255.0;
            return float4(saturate(scrimRGB + dither), coverage * mask * opacity);
        } else if (variant < 0.5) {
            // Variant 0: EXACT macOS 27.2 NSGlassEffectView Sidebar (White=0.50, Black=0.10, Sat=0.60, Blur=10, OuterRefr=0, Bleed=0!)
            float negD = max(-dPt, 0.0);
            float innerDisp = appleRefractionOffset(negD, 1.0 / 20.0, -60.0 * saturate(glassStrength));
            float2 dispDir = nrm * backing * in.invRes;
            float2 refrUV = clamp(in.sampleUV + innerDisp * dispDir, minUV, maxUV);

            float lod10 = appleBlurRadiusToLod(10.0);
            float4 baseRaw = glassMipTex.sample(sMip, refrUV, level(lod10));
            float3 baseRGB = (baseRaw.a > 1e-4) ? saturate(baseRaw.rgb / baseRaw.a) : float3(0.18);

            // BlurFill at r=8.0 (Darken=0.9 / Lighten=0.9, Normal=0.5 — exact live filter dump!)
            float bfLod = appleBlurRadiusToLod(8.0);
            float2 bfOff = float2(bfLod) * quarterTexel;
            float4 bf0 = glassMipTex.sample(sMip, clamp(in.sampleUV + bfOff, minUV, maxUV), level(bfLod));
            float4 bf1 = glassMipTex.sample(sMip, clamp(in.sampleUV - bfOff, minUV, maxUV), level(bfLod));
            float4 bfAvg = (bf0 + bf1) * 0.5;
            float3 bfRGB = (bfAvg.a > 1e-4) ? saturate(bfAvg.rgb / bfAvg.a) : baseRGB;
            float3 bfDark = 0.9 * min(baseRGB, bfRGB) + 0.1 * baseRGB;
            float3 bfLight = 0.9 * max(baseRGB, bfRGB) + 0.1 * baseRGB;
            float3 face = mix(mix(bfDark, bfLight, lightMode), bfRGB, 0.5);

            // Ground slightly against window backing (#1E1E1E dark / #F2F2F4 light) matching live WindowServer sidebar composition
            float3 darkInput = mix(float3(0.1176), face, 0.42);
            float3 darkSb = appleApplyGlassMatrix(darkInput, 0.50, 0.10, 0.60, float4(0.0));
            darkSb = mix(darkSb, saturate(chamRGB * 0.62 + 0.06), 0.10);

            float3 lightInput = mix(float3(0.92), face, 0.45);
            float3 lightPre = appleApplyMaxLuma(lightInput, 1.0 - 0.85);
            float3 lightSb = appleApplyGlassMatrix(lightPre, 1.03, 0.40, 1.20, float4(1.0, 1.0, 1.0, 0.20));
            lightSb = mix(lightSb, saturate(chamRGB * 0.25 + 0.72), 0.05);

            col = mix(darkSb, lightSb, lightMode);
        } else if (variant < 1.5) {
            // Variant 1: EXACT macOS 27.2 CUIWindowFrameLayer windowBackground (#1E1E1E + 10% CAChameleon dark / #FFFFFF light)
            float3 darkWin = mix(float3(0.1176), saturate(chamRGB * 0.90 + 0.08), 0.10);
            float3 lightWin = mix(float3(1.0), saturate(chamRGB * 0.18 + 0.82), 0.02);
            col = mix(darkWin, lightWin, lightMode);
        } else {
            // Variant 2: EXACT macOS 27.2 NSVisualEffectView.underWindowBackground / .sidebar (Blur=30, Sat=2.4, #282828@0.80, max(0.140))
            float lod30 = appleBlurRadiusToLod(30.0);
            float4 b30Raw = glassMipTex.sample(sMip, clamp(in.sampleUV, minUV, maxUV), level(lod30));
            float3 b30 = (b30Raw.a > 1e-4) ? saturate(b30Raw.rgb / b30Raw.a) : float3(0.20);
            float luma30 = dot(b30, float3(0.2126, 0.7152, 0.0722));
            float3 sat30 = saturate(mix(float3(luma30), b30, 2.4));
            float3 darkMat = max(mix(sat30, float3(0.157), 0.80), float3(0.140));
            darkMat = mix(darkMat, saturate(chamRGB * 0.75 + 0.06), 0.05);
            float3 lightMat = mix(sat30, float3(0.955), 0.80);
            col = mix(darkMat, lightMat, lightMode);
        }

        // Optional caller tint override (used e.g. for smooth 2014 Light -> 2026 Dark crossfade at eraProgress=4.5!)
        if (in.fillColor.a > 0.001) {
            col = mix(col, in.fillColor.rgb, saturate(in.fillColor.a));
        }

        // Crisp 1pt macOS 27 outer window rim when borderColor.a > 0
        if (borderW > 0.05 && in.borderColor.a > 0.001) {
            float bwPt = borderW / backing;
            float rimMask = smoothstep(-bwPt - aaPt * 0.5, -bwPt + aaPt * 0.5, dPt);
            col = mix(col, in.borderColor.rgb, rimMask * saturate(in.borderColor.a));
        }

        return float4(saturate(col), coverage * opacity);
    }

    // Mode 7: Clear Refractive Liquid Glass Control Lens (macOS 27 Switch 50x31 & Slider 26x21 LiftLayer on press/drag)
    // Calibrated 1:1 against live macOS 27.2 Dark Aqua & Light Aqua NSSlider/NSSwitch LiftLayer captures:
    // - Inward (-nrm) convex meniscus refraction flares the track outward along the curved left/right glass walls.
    // - Luminous crystal glass face (brightened smoked crystal in Dark Aqua, crisp optical crystal in Light Aqua).
    // - Bright top/bottom inner specular catch-light shelves + crisp dark/silver outer perimeter bevel.
    if (mode > 6.5) {
        float backing = max(in.params1.w, 1.0);
        float gs = saturate(glassStrength);
        float2 pPt = in.localPos / backing;
        float2 halfPt = max(halfSize / backing, float2(1.0));
        float rPt = min(radius / backing, min(halfPt.x, halfPt.y));

        float3 sdf = appleSupercircleSDF(pPt, halfPt, rPt);
        float dPt = sdf.x;
        float2 nrm = sdf.yz;
        float aaPt = max(fwidth(dPt), 1e-4);
        float coverage = saturate(0.5 - dPt / aaPt);
        float highContrast = in.params2.x;
        float outerW = mix(0.92, 1.15, highContrast);
        float outerRing = saturate(dPt / aaPt + 0.5) * saturate((outerW - dPt) / aaPt + 0.5);
        if (coverage <= 0.002 && outerRing <= 0.002) discard_fragment();

        float2 minUV = float2(0.0005);
        float2 maxUV = max(in.uvScale - float2(0.0005), float2(0.002));
        float2 pxToUV = backing * in.invRes;

        float3 col = float3(0.0);
        if (coverage > 0.002) {
            float negD = max(-dPt, 0.0);
            float minHalf = min(halfPt.x, halfPt.y);

            // 1. Inward (-nrm) convex meniscus refraction (Apple CASDFGlassDisplacementEffect):
            // Pulling sample coordinates INWARD along -nrm causes the horizontal slider/switch track
            // to flare dramatically upward & downward along the curved left/right glass walls!
            float innerH = clamp(minHalf * 0.58, 4.5, 9.0);
            float innerAmt = clamp(minHalf * 0.50, 4.4, 7.8) * gs;
            float dispMag = appleRefractionOffset(negD, 1.0 / innerH, innerAmt);
            float rimT = saturate(1.0 - negD / innerH);

            float2 domePull = -(pPt / max(halfPt, float2(1.0))) * (0.42 * gs);
            float2 baseDispPt = domePull - nrm * dispMag;

            // Subtle chromatic dispersion matching Apple's clean neutral Clear Glass optics
            float dispSpread = 0.04 * (rimT * rimT) * gs;
            float2 uvR = clamp(in.sampleUV + baseDispPt * (1.0 + dispSpread) * pxToUV, minUV, maxUV);
            float2 uvG = clamp(in.sampleUV + baseDispPt * pxToUV, minUV, maxUV);
            float2 uvB = clamp(in.sampleUV + baseDispPt * (1.0 - dispSpread) * pxToUV, minUV, maxUV);

            float3 refr;
            refr.r = sceneTex.sample(s, uvR).r;
            refr.g = sceneTex.sample(s, uvG).g;
            refr.b = sceneTex.sample(s, uvB).b;

            // Subtle optical polish along curved meniscus wall
            float3 softWall = glassMipTex.sample(sMip, uvG, level(0.50)).rgb;
            col = mix(refr, softWall, (rimT * rimT) * 0.20);

            // 2. Calibrated macOS 27 Clear LiftLayer glass face grading:
            // Dark Aqua: lifts dark canvas [30] -> luminous smoked crystal [48..60], blue track [76,136,248] -> [71,119,209].
            // Light Aqua: crisp bright optical crystal [236..248] with subtle cool meniscus refraction along sides.
            float wallArc = pow(rimT, 1.55);
            if (lightMode > 0.5) {
                float midDip = (1.0 - wallArc) * 0.042;
                col = col * (1.0 - midDip) + float3(0.012) * wallArc;
                float sideMeniscus = pow(abs(nrm.x), 2.0) * pow(rimT, 2.2) * 0.14;
                col = mix(col, col * 0.84, sideMeniscus);
            } else {
                col = saturate(col * 0.80 + float3(0.088 + 0.042 * wallArc));
                float shelfGlow = pow(abs(nrm.y), 1.6) * pow(rimT, 1.35) * 0.055;
                col = saturate(col + float3(shelfGlow));
            }

            // 3. Crisp macOS 27 CASDFKeyFillHighlightEffect inner top/bottom specular catch-light shelves
            // Measured at negD ≈ 0.5..1.8pt: Dark [82..90], Light [254..255]
            float rimWidth = 1.85;
            float specT = saturate(negD / rimWidth);
            float specFall = (specT < 1.0) ? pow(1.0 - specT, 1.25) : 0.0;
            float specAA = saturate(negD / aaPt + 0.5);
            float topKey = saturate(-nrm.y * 0.92 + 0.22) * specFall * specAA;
            float botFill = saturate( nrm.y * 0.92 + 0.22) * specFall * specAA * 0.92;
            float sideGlint = pow(abs(nrm.x), 2.2) * specFall * specAA * 0.22;
            if (lightMode > 0.5) {
                float rimA = saturate((topKey * 0.82 + botFill * 0.78 + sideGlint * 0.45) * gs);
                col = saturate(mix(col, float3(1.0, 1.0, 1.0), rimA));
            } else {
                float rimA = saturate((topKey * 0.46 + botFill * 0.44 + sideGlint * 0.24) * gs);
                float3 rimTarget = saturate(col + float3(0.32, 0.32, 0.34));
                col = saturate(mix(col, rimTarget, rimA));
            }

            if (in.fillColor.a > 0.001) {
                col = mix(col, in.fillColor.rgb, saturate(in.fillColor.a));
            }
        }

        // 4. Crisp outer perimeter bevel ring framing the floating glass capsule
        float sideWeight = pow(abs(nrm.x), 1.8);
        float3 outerCol = (lightMode > 0.5)
            ? mix(mix(float3(0.74, 0.74, 0.755), float3(0.54, 0.54, 0.555), sideWeight), float3(0.0, 0.0, 0.0), highContrast)
            : mix(float3(0.048, 0.048, 0.052), float3(0.88, 0.88, 0.90), highContrast);
        float outerAlpha = outerRing * mix(lightMode > 0.5 ? 0.86 : 0.88, 0.95, highContrast) * (1.0 - coverage);
        float outA = saturate(coverage + outerAlpha);
        if (outA <= 0.002) discard_fragment();
        float3 outRGB = (col * coverage + outerCol * outerAlpha) / max(outA, 1e-5);
        return float4(saturate(outRGB), outA * opacity);
    }

    // Mode 6: Native macOS 8-spoke NSProgressIndicator indeterminate spinner (crisp Retina SDF capsules)
    if (mode > 5.5) {
        float backing = max(in.params1.w, 1.0);
        float2 p = in.localPos / backing;
        float rOuter = max(4.0, min(halfSize.x, halfSize.y) / backing);
        float rInner = rOuter * 0.44;
        float spokeW = max(0.75, rOuter * 0.13);
        float aa = max(0.6 / backing, 0.25);
        float phase = in.params1.z * 8.0; // 1 full rotation per second (8 discrete macOS steps/sec)
        float stepHead = floor(phase);
        float maxAlpha = 0.0;
        for (int i = 0; i < 8; i++) {
            float ang = float(i) * 0.7853981634; // pi / 4
            float2 dir = float2(cos(ang), sin(ang));
            float2 a = dir * (rInner + spokeW);
            float2 b = dir * (rOuter - spokeW);
            float2 pa = p - a;
            float2 ba = b - a;
            float t = saturate(dot(pa, ba) / max(dot(ba, ba), 1e-5));
            float d = length(pa - ba * t) - spokeW;
            float mask = saturate(0.5 - d / aa);
            if (mask > 0.001) {
                float age = fmod(stepHead - float(i) + 8000.0, 8.0);
                float spokeFade = mix(1.0, 0.16, age / 7.0);
                maxAlpha = max(maxAlpha, mask * spokeFade);
            }
        }
        if (maxAlpha <= 0.002) discard_fragment();
        return float4(in.fillColor.rgb, in.fillColor.a * maxAlpha * opacity);
    }

    // Mode 5: GPU Analytical Cubic Bezier Ribbon (Zipper Living Diff connector — zero CPU tessellation)
    if (mode > 4.5) {
        float2 uv = clamp(in.localTopLeft / max(in.rect.zw, float2(1.0)), float2(0.0), float2(1.0));
        // Smooth S-curve cubic Hermite (exact C1 horizontal tangents at x=0 and x=1)
        float t = uv.x * uv.x * (3.0 - 2.0 * uv.x);
        float yTop = mix(in.params2.x, in.params2.z, t);
        float yBot = mix(in.params2.y, in.params2.w, t);
        float lo = min(yTop, yBot);
        float hi = max(yTop, yBot);
        float pxY = uv.y * in.rect.w;
        float distTop = pxY - lo * in.rect.w;
        float distBot = hi * in.rect.w - pxY;
        float edge = smoothstep(-1.0, 1.0, min(distTop, distBot));
        if (edge <= 0.002) discard_fragment();
        // Luminous top/bottom hairline rim on the ribbon
        float rim = (1.0 - smoothstep(0.0, 2.2 * max(in.params1.w, 1.0), min(abs(distTop), abs(distBot)))) * 0.45;
        float3 col = mix(in.fillColor.rgb, in.borderColor.rgb, rim);
        float alpha = (in.fillColor.a + rim * 0.35) * edge * opacity;
        return float4(col, saturate(alpha));
    }

    // Mode 4: Real-Time SDF Liquid Glass Metaball Fusion (smooth polynomial smin + full 1:1 Apple Liquid Glass pipeline)
    if (mode > 3.5 && mode < 4.5) {
        float backing = max(in.params1.w, 1.0);
        float gs = saturate(glassStrength);
        float2 pPt = (in.rect.xy + in.localTopLeft) / backing;
        float2 cA = in.params2.xy / backing, hA = max(in.params2.zw / backing, float2(1.0));
        float2 cB = in.params3.xy / backing, hB = max(in.params3.zw / backing, float2(1.0));
        float rA = in.params4.x / backing, rB = in.params4.y / backing, k = max(in.params4.z / backing, 1.0);

        float dA = appleSupercircleSDF(pPt - cA, hA, rA).x;
        float dB = appleSupercircleSDF(pPt - cB, hB, rB).x;
        float h = clamp(0.5 + 0.5 * (dB - dA) / k, 0.0, 1.0);
        float dPt = mix(dB, dA, h) - k * h * (1.0 - h);

        float aaPt = max(fwidth(dPt), 1e-4);
        float coverage = saturate(0.5 - dPt / aaPt);

        // Exact `glass_background` outer 0.5pt dark bevel (`stroke_mode = 1`, Schlick p = 0.5)
        float eps = 0.5;
        float dAx = appleSupercircleSDF(pPt + float2(eps, 0) - cA, hA, rA).x;
        float dBx = appleSupercircleSDF(pPt + float2(eps, 0) - cB, hB, rB).x;
        float hx = clamp(0.5 + 0.5 * (dBx - dAx) / k, 0.0, 1.0);
        float dx = (mix(dBx, dAx, hx) - k * hx * (1.0 - hx)) - dPt;
        float dAy = appleSupercircleSDF(pPt + float2(0, eps) - cA, hA, rA).x;
        float dBy = appleSupercircleSDF(pPt + float2(0, eps) - cB, hB, rB).x;
        float hy = clamp(0.5 + 0.5 * (dBy - dAy) / k, 0.0, 1.0);
        float dy = (mix(dBy, dAy, hy) - k * hy * (1.0 - hy)) - dPt;
        float2 nrm = normalize(float2(dx, dy) + float2(1e-5, 0.0));

        float kfhBg = 0.0;
        if (dPt >= -aaPt && dPt < 0.5 + aaPt) {
            float bgEdge = saturate(dPt / aaPt + 0.5) * saturate((0.5 - dPt) / aaPt + 0.5);
            float tB = saturate(dPt / 0.5);
            float fallB = (tB < 1.0) ? (0.25 + 0.75 * (1.0 - tB)) : 0.0;
            float cosSpread = mix(0.25881904, -0.10452846, lightMode);
            float invSpread = 1.0 / max(1.0 - cosSpread, 1e-6);
            float ndotlBg = -nrm.y;
            float lkB = saturate(( ndotlBg - cosSpread) * invSpread) * fallB * bgEdge;
            float lfB = saturate((-ndotlBg - cosSpread) * invSpread) * fallB * bgEdge;
            kfhBg = (lkB / max(1.0 + 0.5 * (1.0 - lkB), 1e-6) + lfB / max(1.0 + 0.5 * (1.0 - lfB), 1e-6)) * gs;
        }
        if (coverage <= 0.002 && kfhBg <= 1e-5) discard_fragment();

        float2 minUV = float2(0.001);
        float2 maxUV = max(in.uvScale - float2(0.001), float2(0.002));
        float2 dispDir = nrm * backing * in.invRes;
        float2 texSize0 = float2(float(max(1u, glassMipTex.get_width(0))), float(max(1u, glassMipTex.get_height(0))));
        float2 quarterTexel = float2(0.25) / texSize0;

        float3 col = float3(0.0);
        float userFrost = saturate(in.fillColor.a);
        if (coverage > 0.002) {
            float negD = -dPt;
            float innerDisp = appleRefractionOffset(negD, 1.0 / 20.0, -60.0 * gs);
            float2 refrUV = clamp(in.sampleUV + innerDisp * dispDir, minUV, maxUV);

            // Step 1: Variable-blur inner refraction (frost=0 crystal lens -> frost=1 Apple Regular Glass)
            float refrD = innerDisp + dPt;
            float bd0 = -min(min(hA.x, hA.y), min(hB.x, hB.y));
            float bd1 = -1.0;
            float s0 = saturate((refrD - bd0) / max(bd1 - bd0, 1e-4));
            float s1 = saturate((refrD - bd1) / 1.0);
            float blurAlpha = 0.8 - s0 * 0.4 - s1 * (-0.1);
            float effBlurR = blurAlpha * 5.0 * userFrost;
            float baseLod = appleBlurRadiusToLod(effBlurR);
            float4 baseRaw = (effBlurR < 0.25)
                ? zkSanitize4(sceneTex.sample(s, refrUV))
                : glassMipTex.sample(sMip, refrUV, level(baseLod));
            float3 baseRGB = baseRaw.rgb / max(baseRaw.a, 1e-6);

            // Step 2: BlurFill (2-tap diagonal mip lookup at r=8, scaled by frost)
            float bfLod = appleBlurRadiusToLod(mix(1.5, 8.0, userFrost));
            float2 bfOff = float2(bfLod) * quarterTexel;
            float4 bf0 = glassMipTex.sample(sMip, clamp(in.sampleUV + bfOff, minUV, maxUV), level(bfLod));
            float4 bf1 = glassMipTex.sample(sMip, clamp(in.sampleUV - bfOff, minUV, maxUV), level(bfLod));
            float4 bfAvg = (bf0 + bf1) * 0.5;
            float3 bfRGB = bfAvg.rgb / max(bfAvg.a, 1e-6);

            float3 blendedDark = 0.9 * min(baseRGB, bfRGB) + 0.1 * baseRGB;
            float3 blendedLight = 0.9 * max(baseRGB, bfRGB) + 0.1 * baseRGB;
            float3 faceRGB = mix(mix(blendedDark, blendedLight, lightMode), bfRGB, 0.5 * userFrost);

            // Step 3: Outer Refraction (+49/39.2, opacity 0.6 on d in [-1, 0])
            float outerDisp = appleRefractionOffset(negD, 1.0 / 39.2, 49.0 * gs);
            float4 outerRaw = glassMipTex.sample(sMip, clamp(in.sampleUV + outerDisp * dispDir, minUV, maxUV), level(max(0.0, baseLod - 0.5)));
            float3 outerRGB = outerRaw.rgb / max(outerRaw.a, 1e-6);
            float rt = saturate(dPt + 1.0) * 0.6;
            faceRGB = mix(faceRGB, outerRGB, rt);

            // Step 4: MaxLuma Soft Compression + Decoupled Luma/Chroma FaceColorMatrix
            float darkMlc = mix(0.25, 0.65, userFrost);
            float3 darkPre = appleApplyMaxLuma(faceRGB, darkMlc);
            float3 darkCol = appleApplyGlassMatrix(darkPre, 1.125, mix(0.04, 0.125, userFrost), 1.3, float4(0.0));
            float3 lightPre = appleApplyMaxLuma(faceRGB, 1.0 - 0.94);
            float3 lightCol = appleApplyGlassMatrix(lightPre, 1.03, mix(0.16, 0.40, userFrost), 1.2, float4(1.0, 1.0, 1.0, mix(0.06, 0.20, userFrost)));
            col = mix(darkCol, lightCol, lightMode);

            // Step 5: Edge Bleed (68.6pt, op=0.8 Dark / 0.5 Light, scaled by frost)
            float bleedOp = mix(0.8, 0.5, lightMode) * userFrost;
            if (bleedOp > 0.001) {
                float bleedDisp = appleRefractionOffset(negD, 1.0 / 68.6, 68.6 * gs);
                float lodBleed = appleBlurRadiusToLod(68.6);
                float4 bRaw = glassMipTex.sample(sMip, clamp(in.sampleUV + bleedDisp * dispDir, minUV, maxUV), level(lodBleed));
                float3 bRGB = bRaw.rgb / max(bRaw.a, 1e-6);
                float3 bCmDark = appleApplyGlassMatrix(bRGB, 0.5, 0.125, 1.0, float4(0.0));
                float3 bCmLight = appleApplyGlassMatrix(bRGB, 1.0, 0.9, 1.2, float4(0.0));
                float3 bCm = mix(bCmDark, bCmLight, lightMode);
                float bDist = saturate(1.0 - dPt);
                float fLuma = saturate(dot(col, float3(0.2125, 0.7154, 0.0721)));
                float dl = mix(1.0 - fLuma, fLuma, lightMode);
                float tm = (dl * dl) * bDist;
                float bw = (tm * tm) * bleedOp;
                col = mix(col, bCm, bw);
            }

            // Step 6: Ring Shadow (offset +8pt down along fused metaball SDF, stroke 4pt, blur 5pt, opacity 0.06)
            float2 rsP = pPt - float2(0.0, 8.0);
            float rsDA = appleSupercircleSDF(rsP - cA, hA, rA).x;
            float rsDB = appleSupercircleSDF(rsP - cB, hB, rB).x;
            float rsH = clamp(0.5 + 0.5 * (rsDB - rsDA) / k, 0.0, 1.0);
            float rsD = mix(rsDB, rsDA, rsH) - k * rsH * (1.0 - rsH);
            float rd0 = rsD / 5.0;
            float rsBand = saturate(appleApproxErfcHalf(rd0 * 0.7071) - appleApproxErfcHalf((rd0 + 0.8) * 0.7071));
            col *= (1.0 - 0.06 * rsBand);

            // Step 7: @2 CASDFKeyFillHighlightEffect + vibrantColorMatrix + meniscus catch-light
            float ndotl = -nrm.y;
            float tS = saturate(negD / 1.0);
            float fS = (tS < 1.0) ? (0.25 + 0.75 * (1.0 - tS)) : 0.0;
            float aaS = saturate(negD / aaPt + 0.5) * saturate((1.0 - negD) / aaPt + 0.5);
            float lkS = saturate(ndotl) * fS * aaS;
            float lfS = saturate(-ndotl) * fS * aaS;
            float sk = lkS;
            float sf = lfS;

            float spDiff = cos(1.5707963 * 0.65);
            float invSpDiff = 1.0 / max(1.0 - spDiff, 1e-6);
            float tD = saturate(negD / 8.0);
            float fD = 1.0 - tD;
            float aaD = saturate(negD / aaPt + 0.5) * saturate((8.0 - negD) / aaPt + 0.5);
            float lkD = saturate(( ndotl - spDiff) * invSpDiff) * fD * aaD;
            float lfD = saturate((-ndotl - spDiff) * invSpDiff) * fD * aaD;
            float dk = lkD / max(1.0 + 11.3333 * (1.0 - lkD), 1e-6);
            float df = lfD / max(1.0 + 11.3333 * (1.0 - lfD), 1e-6);

            float meniscus = 4.0 * h * (1.0 - h) * fS * aaS * 0.35;
            float rimA = (sk + sf + dk + df + meniscus) * gs;
            float3 vDst = appleVibrantRimColor(col);
            col = saturate(col * (1.0 - rimA) + vDst * rimA);
        }

        // Step 8: Composite fused glass face + outer 0.5pt dark bevel (`highlight_extension = 1`)
        if (in.styleAux.x >= 4.999 && kfhBg > 1e-5 && coverage < 0.999) {
            float4 bgM0Raw = glassMipTex.sample(sMip, clamp(in.sampleUV, minUV, maxUV), level(0.0));
            float3 bgM0 = bgM0Raw.rgb / max(bgM0Raw.a, 1e-6);
            float3 bgCmDark = appleApplyGlassMatrix(appleApplyMaxLuma(bgM0, 1.0 - 0.35), 1.125, 0.125, 1.3, float4(0.0));
            float3 bgCmLight = appleApplyGlassMatrix(appleApplyMaxLuma(bgM0, 1.0 - 0.94), 1.03, 0.40, 1.2, float4(1.0, 1.0, 1.0, 0.2));
            float3 bgCm = min(mix(bgCmDark, bgCmLight, lightMode), bgM0);
            float3 ext = mix(bgM0, bgCm, kfhBg);
            float3 darkened = saturate(ext * (1.0 + (-0.25 * kfhBg) * (3.0 - 2.0 * ext)));
            float extA = (1.0 - coverage) * kfhBg;
            float outA = saturate(coverage + extA);
            if (outA <= 0.001) discard_fragment();
            float3 outRGB = (col * coverage + darkened * extA) / outA;
            return float4(saturate(outRGB), outA * opacity);
        }

        if (in.styleAux.x < 4.999) {
            if (coverage <= 0.002) discard_fragment();
            float w84, w97, w01, w07, w12, w14, w26;
            appleEraWeights(in.styleAux.x, in.styleAux.y, w84, w97, w01, w07, w12, w14, w26);
            float2 uvM = clamp(in.localTopLeft / max(in.rect.zw, float2(1.0)), 0.0, 1.0);
            float4 fRaw = glassMipTex.sample(sMip, clamp(in.sampleUV, minUV, maxUV), level(2.8));
            float3 c14 = mix(fRaw.rgb / max(fRaw.a, 1e-6), mix(float3(0.14, 0.15, 0.17), float3(0.96, 0.97, 0.99), lightMode), 0.65);
            float hair14 = saturate((-dPt) / aaPt + 0.5) * (1.0 - smoothstep(0.50, 1.05, -dPt));
            c14 = mix(c14, mix(float3(1.0), float3(0.0), lightMode), hair14 * 0.22);
            float3 c12 = ios6GlossShade(mix(float3(0.11, 0.30, 0.68), float3(0.12, 0.34, 0.74), lightMode), uvM, in.pixelPos, lightMode, 0.85);
            float3 c07 = leopard2007Shade(in.styleAux.y > 0.5 ? float3(0.14, 0.45, 0.90) : float3(0.09, 0.34, 0.76), uvM, in.pixelPos, in.styleAux.y, 1.0);
            float3 c01 = aquaGelShade(in.styleAux.y > 0.5 ? float3(0.10, 0.46, 0.94) : float3(0.06, 0.32, 0.76), uvM, float2(64.0, 64.0), 1.0);
            float3 c97 = platinum1997Shade(float3(0.84, 0.84, 0.86), uvM, in.pixelPos, in.rect.zw, backing, 0.0);
            float rim84 = saturate((-dPt) / aaPt + 0.5) * (1.0 - smoothstep(1.6, 2.2, -dPt));
            float3 c84 = mix(float3(1.0, 1.0, 0.98), float3(0.0), rim84);
            col = saturate(c84 * w84 + c97 * w97 + c01 * w01 + c07 * w07 + c12 * w12 + c14 * w14 + col * w26);
        }

        return float4(saturate(col), coverage * opacity);
    }

    // Mode 3: Exact analytical 2D erf Gaussian drop shadow quad (supports hollow opaque occluder early-discard!)
    if (mode > 2.5) {
        float sigma = max(in.params1.y, 0.5);
        float padPx = in.params2.x > 0.5 ? in.params2.x : max(sigma, 4.0);
        float2 innerHalf = max(halfSize - float2(padPx), float2(0.5));
        if (in.params2.y > 0.5) {
            float offYPx = in.params2.z;
            float2 occPos = float2(in.localPos.x, in.localPos.y + offYPx);
            float2 safeCore = max(innerHalf - float2(radius + 2.0), float2(0.0));
            if (abs(occPos.x) < safeCore.x && abs(occPos.y) < safeCore.y) discard_fragment();
        }
        float alpha = gaussianShadowAlpha(in.localPos, innerHalf, radius, sigma);
        if (alpha <= 0.001) discard_fragment();
        return float4(in.fillColor.rgb, in.fillColor.a * alpha * opacity);
    }

    // Fast-path for unrounded borderless solid/gradient quads (hairlines, cells, backdrop scrims)
    if (mode <= 0.5 && radius < 0.25 && borderW <= 0.05 && in.params2.y < 0.5) {
        float gradMode = in.params1.y;
        float2 uvLocal = clamp(in.localTopLeft / max(in.rect.zw, float2(1.0)), 0.0, 1.0);
        float gradT = uvLocal.y;
        if (gradMode > 2.5) {
            gradT = saturate(length(uvLocal - float2(0.5)) * 1.414);
        } else if (gradMode > 1.5) {
            gradT = (uvLocal.x + uvLocal.y) * 0.5;
        } else if (gradMode > 0.5) {
            gradT = uvLocal.x;
        }
        float4 fill = (in.fillColorBottom.a >= 0.0) ? mix(in.fillColor, in.fillColorBottom, gradT) : in.fillColor;
        return float4(fill.rgb, fill.a * opacity);
    }

    // Mode 1: Calibrated macOS 26/27 Liquid Glass Shader (synced 1:1 with ZeroKitCore QuartzCore AIR calibration
    // + 40-Year Apple UI Era morph when `in.styleAux.x < 4.999 && in.params2.z < 0.5`)
    if (mode > 0.5 && mode < 1.5) {
        float backing = max(in.params1.w, 1.0);
        float2 pPt = in.localPos / backing;
        float2 halfPt = halfSize / backing;
        float radiusPt = radius / backing;

        float3 sdf = appleSupercircleSDF(pPt, halfPt, radiusPt);
        float dPt = sdf.x;
        float2 nrm = sdf.yz;
        float aaPt = max(fwidth(dPt), 1e-4);
        float coverage = saturate(0.5 - dPt / aaPt);

        // Flat frosted-only mode (`glassStrength < -0.5`): blurred backdrop + tint + crisp hairline, zero specular rim
        if (glassStrength < -0.5) {
            if (coverage <= 0.001) discard_fragment();
            float2 minUV = float2(0.0005);
            float2 maxUV = max(in.uvScale - float2(0.0005), float2(0.002));
            float4 rawBg = glassMipTex.sample(sMip, clamp(in.sampleUV, minUV, maxUV), level(2.4));
            float bgA = saturate(rawBg.a);
            float3 fallbackBase = (lightMode > 0.5) ? float3(0.95, 0.95, 0.96) : float3(0.14, 0.14, 0.16);
            float3 bgRGB = (bgA > 0.02) ? (rawBg.rgb / max(bgA, 1e-4)) : fallbackBase;
            float3 col = mix(fallbackBase, bgRGB, bgA);
            if (in.fillColor.a > 0.001) {
                col = mix(col, in.fillColor.rgb, saturate(in.fillColor.a));
            }
            if (borderW > 0.05 && in.borderColor.a > 0.001) {
                float bwPt = borderW / backing;
                float strokeMask = smoothstep(-bwPt - aaPt * 0.5, -bwPt + aaPt * 0.5, dPt);
                col = mix(col, in.borderColor.rgb, strokeMask * saturate(in.borderColor.a));
            }
            float dither = (interleavedGradientNoise(in.pixelPos) - 0.5) / 255.0;
            return float4(saturate(col + dither), coverage * opacity);
        }

        float gs = saturate(glassStrength);
        bool isModernGlass = (in.styleAux.x >= 4.999 || in.params2.z >= 0.5);

        // Smoothly interpolate between Pill (24-38pt), floating Bar/Capsule (54pt), and Card (196pt+)
        float minHalfPt = max(min(halfPt.x, halfPt.y), 1.0);
        float cardT = smoothstep(22.0, 64.0, minHalfPt);
        float barT = smoothstep(20.0, 28.0, minHalfPt);
        float refrT = max(cardT, barT * 0.34);

        // Gradient ovalization (0.50 on cards): smoothly curves corner & side refraction normals
        float2 ovalVec = float2(pPt.x, pPt.y * (halfPt.x / max(halfPt.y, 1.0)));
        float ovalLenSq = dot(ovalVec, ovalVec);
        float2 ovalNrm = (ovalLenSq > 1e-8) ? (ovalVec * rsqrt(ovalLenSq)) : nrm;
        float ovalAmt = mix(0.0, 0.50, max(cardT, barT * 0.25));
        nrm = normalize(mix(nrm, ovalNrm, ovalAmt));

        // Exact macOS 27.2 QuartzCore `CA::OGL::GlassBackgroundFilter::render` + `render_vibrant_color_matrix` calibration
        bool useXDR1 = (in.styleAux.x >= 4.999);
        float xdrT = useXDR1 ? saturate(in.params3.w) : 0.0;
        float faceClamp = mix(1.0, mix(1.1299, 1.0310, lightMode), xdrT);
        float rimMatrixClamp = mix(1.0, 1.0864, xdrT);
        float maxOutClamp = mix(1.0, 1.20, xdrT);
        float lightMaxLuma = 0.94;

        // Outer 0.5pt dark bevel strictly outside d = 0 on d in (0, +0.5pt] (modern 2026 Liquid Glass ONLY).
        // Synced 1:1 with ZeroKitCore (`SpreadSDR = 106° / 1.850049` on Light Mode top-level glass).
        float dOff = dPt - 0.5;
        float negDOff = -dOff;
        float kfhBg = 0.0;
        if (isModernGlass && dOff < aaPt * 0.5 && coverage < 0.999) {
            float bmBg = (1.0 - coverage) * saturate(negDOff / aaPt + 0.5);
            float spBgLightTop = cos(1.850049);
            float spBgLight = mix(spBgLightTop, cos(1.308997), step(0.5, in.params2.x));
            float spBg = mix(cos(1.308997), spBgLight, lightMode);
            float invSpBg = 1.0 / max(1.0 - spBg, 1e-6);
            float l1 = saturate(( nrm.x - spBg) * invSpBg) * bmBg;
            float l2 = saturate((-nrm.x - spBg) * invSpBg) * bmBg;
            kfhBg = (l1 / max(1.0 + 0.5 * (1.0 - l1), 1e-6) + l2 / max(1.0 + 0.5 * (1.0 - l2), 1e-6)) * gs;
        }

        if (coverage <= 0.001 && kfhBg <= 0.001) {
            discard_fragment();
        }

        float2 minUV = float2(0.0005);
        float2 maxUV = max(in.uvScale - float2(0.0005), float2(0.002));
        float2 dispDir = nrm * backing * in.invRes;
        float2 texSize0 = float2(float(max(1u, glassMipTex.get_width(0))), float(max(1u, glassMipTex.get_height(0))));
        float2 quarterTexel = float2(0.25) / texSize0;

        float4 rawCenter = glassMipTex.sample(sMip, clamp(in.sampleUV, minUV, maxUV), level(0.0));
        float dither = (interleavedGradientNoise(in.pixelPos) - 0.5) / 255.0;
        float bgCoverage = smoothstep(0.08, 0.92, rawCenter.a);

        // Behind-window transparent backdrop fallback (when Desktop Glass alpha cutout is active)
        if (bgCoverage < 0.02) {
            if (coverage <= 0.001) discard_fragment();
            float baseA = (lightMode > 0.5) ? 0.44 : 0.28;
            float3 baseRGB = (lightMode > 0.5) ? float3(0.96, 0.96, 0.97) : float3(0.11, 0.11, 0.13);
            if (in.fillColor.a > 0.001) {
                baseRGB = mix(baseRGB, in.fillColor.rgb, saturate(in.fillColor.a));
                baseA = saturate(max(baseA, in.fillColor.a));
            }
            float negD = -dPt;
            float tS = saturate(negD / 1.0);
            float fS = (tS < 1.0) ? (0.25 + 0.75 * (1.0 - tS)) : 0.0;
            float aaS = saturate(negD / aaPt + 0.5) * saturate((1.0 - negD) / aaPt + 0.5);
            float lkS = saturate(-nrm.y) * fS * aaS;
            float lfS = saturate( nrm.y) * fS * aaS;
            float rimA = saturate(lkS / (1.0 + 0.5 * (1.0 - lkS)) + lfS / (1.0 + 0.5 * (1.0 - lfS)));
            baseRGB = mix(baseRGB, appleVibrantRimColor(baseRGB), rimA * gs);
            return float4(saturate(baseRGB + dither), saturate(max(baseA, rimA * 0.7)) * coverage * opacity);
        }

        float3 faceRGB = float3(0.0);
        if (coverage > 0.0) {
            float negD = -dPt;
            float refrScale = mix(0.35, 1.0, gs);

            // Step 1: Inner Refraction + Distance-Varying Blur LOD (synced with ZeroKitCore)
            float innerAmt = mix(-18.0, -60.0, refrT) * refrScale;
            float innerH = mix(9.0, 20.0, refrT);
            float innerDisp = appleRefractionOffset(negD, 1.0 / innerH, innerAmt);
            float refrD = innerDisp + dPt;

            float bd0 = -minHalfPt;
            float bd1 = -1.0;
            float s0 = saturate((refrD - bd0) / max(bd1 - bd0, 1e-4));
            float s1 = saturate((refrD - bd1) / 1.0);
            float ba0 = mix(0.0, 0.8, max(cardT, barT * 0.55));
            float ba1 = mix(0.0, 0.4, max(cardT, barT * 0.55));
            float ba2 = 0.5;
            float blurAlpha = ba0 - s0 * (ba0 - ba1) - s1 * (ba1 - ba2);
            float effBlurR = blurAlpha * 5.0;
            float lodInner = max(0.0, appleBlurRadiusToLod(effBlurR) - (1.0 - max(cardT, barT * 0.85)));
            float2 refrUV = clamp(in.sampleUV + innerDisp * dispDir, minUV, maxUV);

            float4 baseRaw = (cardT < 0.15 && barT < 0.15 && effBlurR < 0.25 && in.params2.x < 0.5)
                ? sceneTex.sample(s, refrUV)
                : glassMipTex.sample(sMip, refrUV, level(in.params2.x > 0.5 ? max(lodInner, 2.0) : lodInner));
            float3 baseRGB = baseRaw.rgb / max(baseRaw.a, 1e-6);

            // Step 2: BlurFill (2-tap diagonal mip lookup at UNREFRACTED sampleUV, r=8)
            float bfLod = max(0.0, appleBlurRadiusToLod(8.0) - (1.0 - max(max(cardT, barT * 0.85), in.params2.x)));
            float2 bfOff = float2(bfLod) * quarterTexel;
            float4 bf0 = glassMipTex.sample(sMip, clamp(in.sampleUV + bfOff, minUV, maxUV), level(bfLod));
            float4 bf1 = glassMipTex.sample(sMip, clamp(in.sampleUV - bfOff, minUV, maxUV), level(bfLod));
            float4 bfAvg = (bf0 + bf1) * 0.5;
            float3 bfRGB = bfAvg.rgb / max(bfAvg.a, 1e-6);

            float glassTintAmt = (in.params3.y > 0.5) ? saturate(in.params3.x) : 0.5;
            float bfEdgeOp = mix(0.675, 0.9, saturate(glassTintAmt * 2.0));
            float3 bfDark = bfEdgeOp * min(baseRGB, bfRGB) + (1.0 - bfEdgeOp) * baseRGB;
            float3 bfLight = bfEdgeOp * max(baseRGB, bfRGB) + (1.0 - bfEdgeOp) * baseRGB;
            faceRGB = mix(mix(bfDark, bfLight, lightMode), bfRGB, glassTintAmt);

            float cardDarkMaxLuma = mix(0.45, 0.35, saturate(glassTintAmt * 2.0));
            float darkFillA = max(0.0, glassTintAmt - 0.5);
            float4 darkGlassFill = float4(float3(0.25 * darkFillA), darkFillA);
            float lightFillA = (glassTintAmt <= 0.5) ? (glassTintAmt * 0.4) : (0.2 + (glassTintAmt - 0.5) * 0.6);
            float4 lightGlassFill = float4(1.0, 1.0, 1.0, lightFillA);

            // Step 3: Outer Refraction (Card: +49/39.2, Bar: +28/24, Pill: +16/16, opacity 0.6 on d in [-1, 0])
            float outerAmt = mix(16.0, 49.0, refrT) * refrScale;
            float outerH = mix(16.0, 39.2, refrT);
            float outerDisp = appleRefractionOffset(negD, 1.0 / outerH, outerAmt);
            float refrDo = outerDisp + dPt;
            float so0 = saturate((refrDo - bd0) / max(bd1 - bd0, 1e-4));
            float so1 = saturate((refrDo - bd1) / 1.0);
            float blurAlphaO = ba0 - so0 * (ba0 - ba1) - so1 * (ba1 - ba2);
            float lodOuter = max(0.0, appleBlurRadiusToLod(blurAlphaO * 5.0) - (1.0 - max(max(cardT, barT * 0.85), in.params2.x)));
            float2 outerUV = clamp(in.sampleUV + outerDisp * dispDir, minUV, maxUV);
            float4 outerRaw = glassMipTex.sample(sMip, outerUV, level(lodOuter));
            float3 outerRGB = outerRaw.rgb / max(outerRaw.a, 1e-6);
            float rt = saturate(dPt + 1.0) * 0.6;
            faceRGB = mix(faceRGB, outerRGB, rt);

            // Nested Liquid Glass pill inside a parent Liquid Glass card/bar
            if (in.params2.x > 0.5) {
                float3 pDark = appleApplyGlassMatrix(appleApplyMaxLuma(faceRGB, 1.0 - cardDarkMaxLuma), 1.125, 0.125, 1.3, darkGlassFill);
                float3 pLight = appleApplyGlassMatrix(appleApplyMaxLuma(faceRGB, 1.0 - lightMaxLuma), 1.03, 0.40, 1.2, lightGlassFill);
                float3 pFace = mix(pDark, pLight, lightMode);
                float lodParentBleed = appleBlurRadiusToLod(68.6);
                float4 pbRaw = glassMipTex.sample(sMip, clamp(in.sampleUV, minUV, maxUV), level(lodParentBleed));
                float3 pbRGB = pbRaw.rgb / max(pbRaw.a, 1e-6);
                float3 pbCmDark = appleApplyGlassMatrix(pbRGB, 0.5, 0.125, 1.0, float4(0.0));
                float3 pbCmLight = appleApplyGlassMatrix(pbRGB, 1.0, 0.9, 1.2, float4(0.0));
                float3 pbCm = mix(pbCmDark, pbCmLight, lightMode);
                float pfLuma = saturate(dot(pFace, float3(0.2125, 0.7154, 0.0721)));
                float pdl = mix(1.0 - pfLuma, pfLuma, lightMode);
                float ptm = pdl * pdl;
                float pbw = (ptm * ptm) * mix(0.8, 0.5, lightMode);
                float3 parentFace = saturate(mix(pFace, pbCm, pbw));
                faceRGB = mix(faceRGB, parentFace, mix(1.0, 0.22, lightMode));
            }

            // Step 4: MaxLuma Soft Compression + Decoupled Luma/Chroma FaceColorMatrix
            float darkMaxLuma = mix(0.60, cardDarkMaxLuma, max(cardT, barT));
            float3 darkPre = appleApplyMaxLuma(faceRGB, 1.0 - darkMaxLuma);
            float3 darkFace = appleApplyGlassMatrix(darkPre, 1.125, 0.125, 1.3, darkGlassFill);

            float3 lightPre = appleApplyMaxLuma(faceRGB, 1.0 - lightMaxLuma);
            float3 lightFace = appleApplyGlassMatrix(lightPre, 1.03, 0.40, 1.2, lightGlassFill);

            faceRGB = mix(darkFace, lightFace, lightMode);

            // Step 5: Edge Bleed (active on Cards & softly on 54pt Bars)
            float bleedOp = mix(0.0, mix(0.8, 0.5, lightMode), max(cardT, barT * 0.42));
            if (bleedOp > 0.001) {
                float bleedDisp = appleRefractionOffset(negD, 1.0 / 68.6, 68.6 * refrScale);
                float lodBleed = appleBlurRadiusToLod(68.6);
                float4 bRaw = glassMipTex.sample(sMip, clamp(in.sampleUV + bleedDisp * dispDir, minUV, maxUV), level(lodBleed));
                float3 bRGB = bRaw.rgb / max(bRaw.a, 1e-6);
                float3 bCmDark = appleApplyGlassMatrix(bRGB, 0.5, 0.125, 1.0, float4(0.0));
                float3 bCmLight = appleApplyGlassMatrix(bRGB, 1.0, 0.9, 1.2, float4(0.0));
                float3 bCm = mix(bCmDark, bCmLight, lightMode);
                float bDist = saturate(1.0 - dPt);
                float fLuma = saturate(dot(faceRGB, float3(0.2125, 0.7154, 0.0721)));
                float dl = mix(1.0 - fLuma, fLuma, lightMode);
                float tm = (dl * dl) * bDist;
                float bw = (tm * tm) * bleedOp;
                faceRGB = mix(faceRGB, bCm, bw);
            }

            // Step 6: Ring Shadow (offset +8pt down, stroke 4pt, blur 5pt, opacity 0.06)
            float rsD = appleSupercircleSDF(pPt - float2(0.0, 8.0), halfPt, radiusPt).x;
            float rd0 = rsD / 5.0;
            float rsBand = saturate(appleApproxErfcHalf(rd0 * 0.7071) - appleApproxErfcHalf((rd0 + 0.8) * 0.7071));
            faceRGB *= (1.0 - 0.06 * rsBand);

            // Calibrated macOS 27.2 luminance-modulated Liquid Glass tint (`NSGlassEffectView.tintColor` / `.glassProminent`)
            if (in.fillColor.a > 0.001) {
                float tintA = saturate(in.fillColor.a);
                float3 T = in.fillColor.rgb;
                float cMax = max(T.r, max(T.g, T.b));
                float cMin = min(T.r, min(T.g, T.b));
                float chroma = smoothstep(0.12, 0.35, cMax - cMin);
                float L = dot(faceRGB, float3(0.2126, 0.7152, 0.0722));
                float3 chromDark = saturate((0.204 - 0.242 * T) * L + (1.037 * T - 0.031));
                float3 chromLight = saturate(T * (0.60 + 0.40 * L));
                float3 chromTint = mix(chromDark, chromLight, lightMode);
                float promW = smoothstep(0.35, 0.75, tintA);
                float isBrightNeutral = step(0.5, dot(T, float3(0.2126, 0.7152, 0.0722)));
                float3 neutralProm = mix(
                    saturate(0.32 * faceRGB + 0.88 * T),
                    saturate(0.28 * faceRGB + 0.84 * T),
                    isBrightNeutral
                );
                float3 targetTint = mix(mix(T, neutralProm, promW), chromTint, chroma);
                faceRGB = mix(faceRGB, targetTint, tintA);
            }

            // Explicit keyboard focus ring (borderW >= 1.75pt) or subtle vertical-gradient rim hairline
            if (borderW > 0.05 && in.borderColor.a > 0.001) {
                float bwPt = borderW / backing;
                float strokeMask = smoothstep(-bwPt - aaPt * 0.5, -bwPt + aaPt * 0.5, dPt);
                if (borderW >= 1.75 * backing) {
                    faceRGB = mix(faceRGB, in.borderColor.rgb, strokeMask * saturate(in.borderColor.a));
                } else {
                    float vertT = saturate((pPt.y + halfPt.y) / max(halfPt.y * 2.0, 1.0));
                    float rimStrokeA = in.borderColor.a * mix(1.0, 0.3636, vertT);
                    faceRGB = mix(faceRGB, in.borderColor.rgb, strokeMask * rimStrokeA);
                }
            }

            faceRGB = clamp(faceRGB, float3(0.0), float3(faceClamp));
        }

        // Step 7: Exact macOS 27.2 `CASDFKeyFillHighlightEffect` (`sdf_diffuse_kf_highlight`)
        float hasFocusRing = step(1.75 * backing, borderW) * step(0.001, in.borderColor.a);
        float negDAll = -dPt;
        float keySpreadRad = mix(1.3962634, 1.5707963, cardT);
        float spSpec = cos(keySpreadRad);
        float spDiff = cos(keySpreadRad * 0.65);
        float invSpSpec = 1.0 / max(1.0 - spSpec, 1e-6);
        float invSpDiff = 1.0 / max(1.0 - spDiff, 1e-6);
        float ndotl = -nrm.y;

        float tS = saturate(negDAll / 1.0);
        float fS = (tS < 1.0) ? (0.25 + 0.75 * (1.0 - tS)) : 0.0;
        float aaS = saturate(negDAll / aaPt + 0.5) * saturate((1.0 - negDAll) / aaPt + 0.5);
        float lkS = saturate(( ndotl - spSpec) * invSpSpec) * fS * aaS;
        float lfS = saturate((-ndotl - spSpec) * invSpSpec) * fS * aaS;
        float sk = lkS;
        float sf = lfS;

        float tD = saturate(negDAll / 8.0);
        float fD = 1.0 - tD;
        float aaD = saturate(negDAll / aaPt + 0.5) * saturate((8.0 - negDAll) / aaPt + 0.5);
        float lkD = saturate(( ndotl - spDiff) * invSpDiff) * fD * aaD;
        float lfD = saturate((-ndotl - spDiff) * invSpDiff) * fD * aaD;
        float dk = lkD / max(1.0 + 11.3333 * (1.0 - lkD), 1e-6);
        float df = lfD / max(1.0 + 11.3333 * (1.0 - lfD), 1e-6);

        float isNestedPill = (1.0 - cardT) * step(0.5, in.params2.x);
        float rimA = (sk + sf + dk + df) * mix(0.65, 1.0, gs) * mix(1.0, 1.42, isNestedPill) * (1.0 - hasFocusRing);

        // Step 8: Composite glass face + outer 0.5pt dark bevel (`inputKeyFillHighlightColorBias = -0.25`),
        // then apply exact QuartzCore `vibrant_color_matrix_sover` with UNCLAMPED `rimA` extrapolation on XDR
        float edrBoost1 = useXDR1 ? min(16.0, max(0.0, in.params3.z)) : 0.0;
        float3 edrGlint1 = (edrBoost1 > 0.001)
            ? float3(saturate((sk + sf) + (dk + df) * 0.15) * gs * (1.0 - hasFocusRing) * edrBoost1)
            : float3(0.0);
        float bevelBias = -0.25;
        if (isModernGlass && kfhBg > 1e-5 && coverage < 0.999) {
            if (in.params2.x > 0.5) {
                float4 bgSRaw = glassMipTex.sample(sMip, clamp(in.sampleUV, minUV, maxUV), level(2.0));
                float3 bgS = bgSRaw.rgb / max(bgSRaw.a, 1e-6);
                float3 parentDark = appleApplyGlassMatrix(appleApplyMaxLuma(bgS, 1.0 - 0.35), 1.125, 0.125, 1.3, float4(0.0));
                float3 parentLight = appleApplyGlassMatrix(appleApplyMaxLuma(bgS, 1.0 - lightMaxLuma), 1.03, 0.40, 1.2, float4(1.0, 1.0, 1.0, 0.2));
                float3 parentEst = clamp(mix(parentDark, parentLight, lightMode), float3(0.0), float3(faceClamp));
                float parentLum = saturate(dot(parentEst, float3(0.2126, 0.7152, 0.0722)));
                float bevelDarkA = saturate((-bevelBias) * kfhBg * (3.0 - 2.0 * parentLum) * mix(0.55, 0.32, lightMode));
                float outA = saturate(coverage + bevelDarkA * (1.0 - coverage));
                if (outA <= 0.001) discard_fragment();
                float3 bevelTint = parentEst * mix(0.55, 0.76, lightMode);
                float3 outRGB = (faceRGB * coverage + bevelTint * bevelDarkA * (1.0 - coverage)) / max(outA, 1e-5);
                float outClamp = faceClamp;
                if (rimA > 1e-4) {
                    float3 vDst = appleVibrantRimColor(outRGB, rimMatrixClamp);
                    outClamp = mix(faceClamp, maxOutClamp, saturate(rimA));
                    outRGB = clamp(outRGB * (1.0 - rimA) + vDst * rimA, float3(0.0), float3(outClamp));
                }
                if (edrBoost1 > 0.001) {
                    return float4(clamp(outRGB + dither + edrGlint1, float3(0.0), float3(32.0)), outA * opacity);
                }
                return float4(clamp(outRGB + dither, float3(0.0), float3(outClamp)), outA * opacity);
            } else {
                float4 bgM0Raw = glassMipTex.sample(sMip, clamp(in.sampleUV, minUV, maxUV), level(0.0));
                float3 bgM0 = bgM0Raw.rgb / max(bgM0Raw.a, 1e-6);
                float3 bgCmDark = appleApplyGlassMatrix(appleApplyMaxLuma(bgM0, 1.0 - 0.35), 1.125, 0.125, 1.3, float4(0.0));
                float3 bgCmLight = appleApplyGlassMatrix(appleApplyMaxLuma(bgM0, 1.0 - lightMaxLuma), 1.03, 0.40, 1.2, float4(1.0, 1.0, 1.0, 0.2));
                float3 bgCm = min(mix(bgCmDark, bgCmLight, lightMode), bgM0);
                float3 ext = mix(bgM0, bgCm, kfhBg);
                float3 combined = faceRGB * coverage + ext * (1.0 - coverage);
                float3 darkened = clamp(combined * (1.0 + (bevelBias * kfhBg) * (3.0 - 2.0 * combined)), float3(0.0), float3(faceClamp));
                float outClamp = faceClamp;
                if (rimA > 1e-4) {
                    float3 vDst = appleVibrantRimColor(darkened, rimMatrixClamp);
                    outClamp = mix(faceClamp, maxOutClamp, saturate(rimA));
                    darkened = clamp(darkened * (1.0 - rimA) + vDst * rimA, float3(0.0), float3(outClamp));
                }
                float outA = saturate(coverage + (1.0 - coverage) * max(kfhBg, saturate(rimA)));
                if (outA <= 0.001) discard_fragment();
                float3 straightRGB = clamp((darkened - bgM0 * (1.0 - outA)) / max(outA, 1e-5), float3(0.0), float3(outClamp));
                if (edrBoost1 > 0.001) {
                    return float4(clamp(straightRGB + dither + edrGlint1, float3(0.0), float3(32.0)), outA * opacity);
                }
                return float4(clamp(straightRGB + dither, float3(0.0), float3(outClamp)), outA * opacity);
            }
        }

        float outClamp = faceClamp;
        if (rimA > 1e-4) {
            float3 vDst = appleVibrantRimColor(faceRGB, rimMatrixClamp);
            outClamp = mix(faceClamp, maxOutClamp, saturate(rimA));
            faceRGB = clamp(faceRGB * (1.0 - rimA) + vDst * rimA, float3(0.0), float3(outClamp));
        }

        // 40-Year Apple UI Era Morph for Liquid Glass chrome (exact identity at eraProgress >= 4.999 or locked modern chrome!)
        if (!isModernGlass) {
            float w84, w97, w01, w07, w12, w14, w26;
            appleEraWeights(in.styleAux.x, in.styleAux.y, w84, w97, w01, w07, w12, w14, w26);
            float2 uvL = clamp(in.localTopLeft / max(in.rect.zw, float2(1.0)), 0.0, 1.0);
            float isAccentTint = smoothstep(0.12, 0.35, max(in.fillColor.r, max(in.fillColor.g, in.fillColor.b)) - min(in.fillColor.r, min(in.fillColor.g, in.fillColor.b))) * step(0.15, in.fillColor.a);
            float fillLuma = dot(in.fillColor.rgb, float3(0.2126, 0.7152, 0.0722));
            // Historical macOS eras (2001/2009/2014) are strictly Light Mode: never let a Dark-Mode neutral veil paint charcoal behind dark historical ink!
            float3 lightSafeTint = (isAccentTint > 0.5 || fillLuma > 0.52) ? in.fillColor.rgb : float3(0.955, 0.960, 0.972);

            // 2014 OS X Yosemite (NSVisualEffectMaterial.light / .dark vibrancy) / iOS 7: Pure flat frosted Gaussian blur + crisp hairline
            float4 flatBlurRaw = glassMipTex.sample(sMip, clamp(in.sampleUV, minUV, maxUV), level(2.8));
            float3 flatBlur = flatBlurRaw.rgb / max(flatBlurRaw.a, 1e-6);
            float yosLight14 = lightMode;
            float isMac14 = step(0.5, in.styleAux.y);
            float3 darkVeil14 = mix(float3(0.13, 0.135, 0.150), float3(0.115, 0.122, 0.140), isMac14);
            float3 ios7Veil = mix(darkVeil14, float3(0.945, 0.950, 0.965), yosLight14);
            float veilMix14 = mix(mix(0.72, 0.56, isMac14), 0.72, yosLight14);
            float3 col14 = mix(flatBlur, ios7Veil, veilMix14);
            if (in.fillColor.a > 0.05) {
                float3 t14 = (in.styleAux.y > 0.5 && yosLight14 > 0.5) ? lightSafeTint : in.fillColor.rgb;
                col14 = mix(col14, t14, saturate(in.fillColor.a * (isMac14 > 0.5 && yosLight14 < 0.5 ? 0.55 : 0.75)));
            }
            float hair14 = saturate((-dPt) / aaPt + 0.5) * (1.0 - smoothstep(0.45, 0.95, -dPt));
            float hair14Strength = (in.styleAux.y < 0.5 && borderW <= 0.05 && in.borderColor.a <= 0.001) ? 0.0 : 0.18;
            col14 = mix(col14, mix(float3(1.0), float3(0.0), yosLight14), hair14 * hair14Strength);

            // 2012 iOS 6: Skeuomorphic curved top-half gloss + steel/silver/accent chrome + 1px bevel
            float3 ios6Base = (in.fillColor.a > 0.25) ? in.fillColor.rgb : mix(float3(0.20, 0.225, 0.270), float3(0.76, 0.81, 0.87), lightMode);
            float3 col12 = ios6GlossShade(ios6Base, uvL, in.pixelPos, lightMode, isAccentTint);
            float rim12 = saturate((-dPt) / aaPt + 0.5) * (1.0 - smoothstep(0.8, 1.4, -dPt));
            float rim12Strength = (in.styleAux.y < 0.5 && borderW <= 0.05 && in.borderColor.a <= 0.001) ? 0.0 : 0.75;
            col12 = mix(col12, mix(float3(0.05, 0.06, 0.08), float3(0.32, 0.37, 0.45), lightMode), rim12 * rim12Strength);

            // 2009 OS X Snow Leopard: Clean Unified Satin-Silver Bar / 2007 iPhone OS 1 Glossy Steel-Blue Bar!
            float3 base07 = (in.fillColor.a > 0.25)
                ? ((in.styleAux.y > 0.5) ? lightSafeTint : in.fillColor.rgb)
                : ((in.styleAux.y > 0.5) ? float3(0.845, 0.848, 0.858) : float3(0.45, 0.54, 0.66));
            float3 col07 = leopard2007Shade(base07, uvL, in.pixelPos, in.styleAux.y, isAccentTint);
            float rim07 = saturate((-dPt) / aaPt + 0.5) * (1.0 - smoothstep(0.8, 1.4, -dPt));
            float3 rimCol07 = (in.styleAux.y > 0.5) ? float3(0.46, 0.47, 0.50) : float3(0.32, 0.32, 0.35);
            col07 = mix(col07, rimCol07, rim07 * ((in.styleAux.y > 0.5) ? 0.72 : 0.82));

            // 2001 Mac OS X Aqua: Classic bright Cheetah pinstripes / lickable glowing Aqua gel pill!
            float3 aquaBase = (in.fillColor.a > 0.25) ? lightSafeTint : float3(0.86, 0.90, 0.96);
            float3 col01 = aquaGelShade(aquaBase, uvL, halfPt, max(isAccentTint, 0.35));
            float stripe01 = step(0.5, fract(in.pixelPos.y / 6.0));
            col01 = mix(col01, col01 * mix(0.95, 1.03, stripe01), (1.0 - isAccentTint) * 0.55);
            float rim01 = saturate((-dPt) / aaPt + 0.5) * (1.0 - smoothstep(0.8, 1.5, -dPt));
            col01 = mix(col01, float3(0.42, 0.54, 0.72), rim01 * 0.65);

            // 1997 Mac OS 8 Platinum: Clean chiseled 3D cool-gray chrome (no pinstripes bleeding through tab labels!)
            float3 col97 = platinum1997Shade(float3(0.865, 0.865, 0.870), uvL, in.pixelPos, in.rect.zw, backing, 0.0);
            float rim97 = saturate((-dPt) / aaPt + 0.5) * (1.0 - smoothstep(0.8, 1.3, -dPt));
            col97 = mix(col97, float3(0.18, 0.18, 0.20), rim97 * 0.90);

            // 1984 System 1: Stark white paper + 1.5pt solid black outline (clean behind all tab labels!)
            float3 col84 = (isAccentTint > 0.5) ? float3(0.0, 0.0, 0.0) : float3(1.0, 1.0, 1.0);
            float rim84 = saturate((-dPt) / aaPt + 0.5) * (1.0 - smoothstep(1.2, 1.8, -dPt));
            col84 = mix(col84, float3(0.0), rim84);

            faceRGB = saturate(col84 * w84 + col97 * w97 + col01 * w01 + col07 * w07 + col12 * w12 + col14 * w14 + faceRGB * w26);
            return float4(faceRGB, coverage * opacity);
        }

        if (edrBoost1 > 0.001) {
            if (bgCoverage < 0.98) {
                float transA = saturate(max(lightMode > 0.5 ? 0.44 : 0.28, in.fillColor.a));
                return float4(clamp(faceRGB + dither + edrGlint1, float3(0.0), float3(32.0)), mix(transA, 1.0, bgCoverage) * coverage * opacity);
            }
            return float4(clamp(faceRGB + dither + edrGlint1, float3(0.0), float3(32.0)), coverage * opacity);
        }
        if (bgCoverage < 0.98) {
            float transA = saturate(max(lightMode > 0.5 ? 0.44 : 0.28, in.fillColor.a));
            return float4(clamp(faceRGB + dither, float3(0.0), float3(outClamp)), mix(transA, 1.0, bgCoverage) * coverage * opacity);
        }
        return float4(clamp(faceRGB + dither, float3(0.0), float3(outClamp)), coverage * opacity);
    }

    float backing0 = max(in.params1.w, 1.0);
    float d;
    if (in.params2.x > 0.5 && radius > 0.5) {
        d = appleSupercircleSDF(in.localPos / backing0, halfSize / backing0, radius / backing0).x * backing0;
    } else {
        d = sdRoundedRect(in.localPos, halfSize, radius);
    }
    float aa = max(fwidth(d), 0.75);
    float shapeMask = 1.0 - smoothstep(-aa * 0.55, aa * 0.55, d);
    if (shapeMask <= 0.001) discard_fragment();

    // Mode 0: Solid / directional gradient SDF primitive + Historical Apple UI Era Special Materials
    float gradMode = in.params1.y;
    float2 uvLocal = clamp(in.localTopLeft / max(in.rect.zw, float2(1.0)), 0.0, 1.0);
    float gradT = uvLocal.y;
    if (gradMode > 2.5) {
        gradT = saturate((uvLocal.y - 0.5) * 2.0);
    } else if (gradMode > 1.5) {
        gradT = saturate((uvLocal.x + uvLocal.y) * 0.5);
    } else if (gradMode > 0.5) {
        gradT = uvLocal.x;
    }
    float4 fill = in.fillColorBottom.a >= 0.0 ? mix(in.fillColor, in.fillColorBottom, gradT) : in.fillColor;
    float3 rgb = fill.rgb;
    float alpha = fill.a;

    float matTag = in.params2.y;
    float bypassAutoEra = in.params2.z;
    float2 halfPt0 = halfSize / backing0;

    if (matTag > 0.5) {
        if (matTag < 1.5) {
            // Special Material 1: 1984 System 1 50% stipple pattern (classic Macintosh slider/scrollbar track)
            int2 cell = int2(floor(in.pixelPos / max(1.0, backing0)));
            float chk = float((cell.x + cell.y) & 1);
            float3 stipple = mix(float3(0.0), float3(1.0), chk);
            rgb = mix(rgb, stipple, saturate(in.params2.w > 0.01 ? in.params2.w : 1.0));
        } else if (matTag < 2.5) {
            // Special Material 2: 2001 Mac OS X Aqua animated water-filled diagonal Barber-Pole progress bar!
            float t = in.params1.z;
            float stripeCoord = (in.pixelPos.x + in.pixelPos.y * 0.75) / backing0 * 0.44 - t * 3.6;
            float wave = 0.5 + 0.5 * sin(stripeCoord);
            float band = smoothstep(0.18, 0.82, wave);
            float3 deepAqua = float3(0.11, 0.46, 0.94);
            float3 paleAqua = float3(0.64, 0.87, 1.00);
            float3 barCol = mix(deepAqua, paleAqua, band);
            // Convex glass water tube top specular reflection + bright lower caustic
            float y = saturate(uvLocal.y);
            float topSpec = smoothstep(0.05, 0.18, y) * (1.0 - smoothstep(0.32, 0.48, y)) * 0.68;
            float botGlow = smoothstep(0.58, 0.92, y) * 0.28;
            barCol = saturate(mix(barCol, float3(1.0), topSpec) + float3(0.14, 0.26, 0.34) * botGlow);
            rgb = mix(rgb, barCol, saturate(in.params2.w > 0.01 ? in.params2.w : 1.0));
        } else if (matTag < 3.5) {
            // Special Material 3: 2012 iOS 6 conical brushed-steel metallic dome knob (UISwitch & UISlider!)
            float2 pn = in.localPos / max(halfSize, float2(1.0));
            float ang = atan2(pn.y, pn.x);
            float rNorm = length(pn);
            float sheen = 0.5 + 0.5 * cos(2.0 * ang + 0.72);
            float lathe = 0.5 + 0.5 * sin(rNorm * 22.0);
            float3 metal = mix(float3(0.73, 0.75, 0.78), float3(0.97, 0.98, 0.995), sheen * 0.78 + lathe * 0.10);
            // Soft vertical dome shading + crisp bright top inner rim + dark lower edge
            metal *= mix(1.04, 0.88, saturate(uvLocal.y));
            float rimIn = smoothstep(0.74, 0.96, rNorm);
            metal = mix(metal, mix(float3(1.0), float3(0.54, 0.56, 0.60), saturate(uvLocal.y)), rimIn * 0.55);
            rgb = mix(rgb, saturate(metal), saturate(in.params2.w > 0.01 ? in.params2.w : 1.0));
        } else if (matTag < 4.5) {
            // Special Material 4: 2001 Mac OS X Aqua pulsing Cobalt Blue default button!
            float pulse = 0.5 + 0.5 * sin(in.params1.z * 3.0);
            float3 baseA = mix(rgb, float3(0.12, 0.52, 0.98), pulse * 0.24);
            float3 gel = aquaGelShade(baseA, uvLocal, halfPt0, 1.0);
            gel = saturate(gel + float3(0.03, 0.06, 0.10) * pulse);
            rgb = mix(rgb, gel, saturate(in.params2.w > 0.01 ? in.params2.w : 1.0));
        } else if (matTag < 5.5) {
            // Special Material 5: Recessed physical inset groove/trough (2001 Aqua, 2007 Leopard & 2012 iOS 6 tracks/fields)
            float y = saturate(uvLocal.y);
            float topShad = (1.0 - smoothstep(0.0, 0.38, y)) * 0.24;
            float botHi = smoothstep(0.76, 1.0, y) * 0.20;
            float3 recessed = saturate(rgb * (1.0 - topShad) + float3(botHi));
            rgb = mix(rgb, recessed, saturate(in.params2.w > 0.01 ? in.params2.w : 1.0));
        } else if (matTag < 6.5) {
            // Special Material 6: 1997 Mac OS 8 Platinum 3D chiseled bevel (params2.w > 1.5 adds 3 vertical grip ridges!)
            float isRidge = step(1.5, in.params2.w);
            float strength = isRidge > 0.5 ? saturate(in.params2.w - 1.5) : saturate(in.params2.w > 0.01 ? in.params2.w : 1.0);
            float3 plat = platinum1997Shade(rgb, uvLocal, in.pixelPos, in.rect.zw, backing0, isRidge);
            rgb = mix(rgb, plat, strength);
        } else if (matTag < 7.5) {
            // Special Material 7: 2007 OS X Leopard sculpted metallic/sapphire surface
            float chroma07 = max(rgb.r, max(rgb.g, rgb.b)) - min(rgb.r, min(rgb.g, rgb.b));
            float isAcc07 = smoothstep(0.14, 0.36, chroma07);
            float3 leo = leopard2007Shade(rgb, uvLocal, in.pixelPos, in.styleAux.y, isAcc07);
            rgb = mix(rgb, leo, saturate(in.params2.w > 0.01 ? in.params2.w : 1.0));
        } else if (matTag < 8.5) {
            // Special Material 8: Interactive Time Machine 6-Era macOS Desktop Wallpaper Shader!
            float w84, w97, w01, w07, w12, w14, w26;
            appleEraWeights(in.styleAux.x, in.styleAux.y, w84, w97, w01, w07, w12, w14, w26);
            float2 uvW = uvLocal;
            float t = in.params1.z;

            // 1984 System 1: Classic Macintosh 128K 50% checkerboard desktop stipple
            int2 c84 = int2(floor(in.pixelPos / max(backing0, 1.0)));
            float chk84 = float((c84.x + c84.y) & 1);
            float3 wp84 = mix(float3(0.54, 0.54, 0.52), float3(0.84, 0.84, 0.82), chk84);

            // 1997 Mac OS 8 Platinum: Iconic lavender-blue patterned desktop (#707CB4 with subtle architectural weave)
            float2 g97 = floor(in.pixelPos / max(backing0 * 2.0, 1.0));
            float pat97 = float((int(g97.x) + int(g97.y) * 3) & 3) * 0.012;
            float3 wp97 = mix(float3(0.41, 0.46, 0.70), float3(0.49, 0.53, 0.75), 1.0 - uvW.y * 0.35) + float3(pat97 - 0.016);

            // 2001 OS X Aqua: Iconic flowing Aqua Blue Swirl luminous sapphire & cyan silk waves!
            float2 p01 = (uvW - 0.5) * float2(1.7, 1.0);
            float waveA = sin(p01.x * 3.8 + p01.y * 2.6 + sin(p01.y * 4.2 - p01.x * 2.1 + t * 0.12) * 1.15);
            float waveB = cos(p01.x * 5.2 - p01.y * 3.4 + waveA * 0.9);
            float ribbon = smoothstep(-0.3, 0.9, waveA * 0.55 + waveB * 0.45);
            float silk = pow(saturate(0.5 + 0.5 * sin(p01.x * 6.5 + p01.y * 4.5 + waveA * 1.8)), 3.0);
            float3 wp01 = mix(float3(0.05, 0.24, 0.62), float3(0.14, 0.52, 0.92), ribbon);
            wp01 = mix(wp01, float3(0.56, 0.84, 1.0), silk * 0.55);

            // 2007 OS X Leopard: Iconic Aurora Deep Space Nebula + sweeping magenta/cyan curtain + twinkling stars!
            float2 p07 = uvW;
            float3 wp07 = mix(float3(0.03, 0.02, 0.10), float3(0.12, 0.05, 0.24), smoothstep(0.0, 1.0, p07.y));
            float diag07 = p07.y - (0.72 - p07.x * 0.55 + sin(p07.x * 5.0 + t * 0.15) * 0.07);
            float bandMag = exp(-diag07 * diag07 * 26.0);
            float bandCya = exp(-(diag07 - 0.10) * (diag07 - 0.10) * 42.0);
            float nebula = 0.5 + 0.5 * sin(p07.x * 9.0 + p07.y * 6.0) * cos(p07.x * 5.0 - p07.y * 8.0);
            wp07 += float3(0.76, 0.20, 0.72) * bandMag * (0.65 + 0.35 * nebula);
            wp07 += float3(0.18, 0.54, 0.96) * bandCya * 0.62;
            // Crisp starfield
            float2 starCell = floor(in.pixelPos / (backing0 * 14.0));
            float2 starUV = fract(in.pixelPos / (backing0 * 14.0)) - 0.5;
            float hStar = fract(sin(dot(starCell, float2(127.1, 311.7))) * 43758.5453);
            if (hStar > 0.92) {
                float distS = length(starUV);
                float tw = 0.7 + 0.3 * sin(t * 2.4 + hStar * 50.0);
                wp07 += float3(0.95, 0.97, 1.0) * smoothstep(0.16, 0.02, distS) * tw;
            }

            // 2014 OS X Yosemite: Iconic Half Dome sunset golden-amber sky + layered granite peaks & pine ridge!
            float3 sky14 = mix(float3(0.16, 0.24, 0.44), float3(0.92, 0.52, 0.36), smoothstep(0.05, 0.58, uvW.y));
            sky14 = mix(sky14, float3(0.98, 0.76, 0.46), smoothstep(0.38, 0.62, uvW.y) * (1.0 - smoothstep(0.62, 0.85, uvW.y)));
            // Half Dome silhouette peaking right-of-center
            float x14 = uvW.x;
            float peakFar = 0.58 - 0.14 * exp(-pow((x14 - 0.32) * 4.5, 2.0)) - 0.22 * exp(-pow((x14 - 0.64) * 5.2, 2.0)) * (x14 < 0.66 ? 1.0 : exp(-(x14 - 0.66) * 28.0));
            float peakMid = 0.70 - 0.11 * sin(x14 * 7.5 + 0.5) * 0.5 - 0.08 * exp(-pow((x14 - 0.20) * 5.0, 2.0));
            float peakNear = 0.83 - 0.05 * sin(x14 * 11.0) * 0.5 - 0.06 * exp(-pow((x14 - 0.82) * 4.0, 2.0));
            float3 wp14 = sky14;
            float mFar = smoothstep(peakFar - 0.004, peakFar + 0.004, uvW.y);
            float3 granite = mix(float3(0.46, 0.34, 0.36), float3(0.86, 0.54, 0.40), smoothstep(0.52, 0.72, x14) * 0.65);
            wp14 = mix(wp14, granite, mFar);
            float mMid = smoothstep(peakMid - 0.004, peakMid + 0.004, uvW.y);
            wp14 = mix(wp14, float3(0.22, 0.21, 0.27), mMid);
            float mNear = smoothstep(peakNear - 0.004, peakNear + 0.004, uvW.y);
            wp14 = mix(wp14, float3(0.09, 0.11, 0.15), mNear);

            float wProc = max(0.0001, w84 + w97 + w01 + w07 + w12 + w14);
            float3 procCol = (wp84 * w84 + wp97 * w97 + wp01 * w01 + wp07 * w07 + wp07 * w12 + wp14 * w14) / wProc;
            rgb = saturate(procCol);
            alpha = saturate(1.0 - w26);
        } else {
            // Special Material 9: Unified Single-Shape GPU Morphing macOS Dock Silhouette!
            // Smoothly morphs ONE continuous physical shape across:
            //   2001 OS X Aqua (flush white pinstripe slab, 0pt radius, vertical sides)
            //   <-> 2007 OS X Leopard (wide 3D perspective trapezoid mirror table + smoked front glass bevel)
            //   <-> 2014 OS X Yosemite (flush live-blurred frosted light vibrancy slab, 5.5pt rounded top corners)
            // Weights arrive in `in.fillColor.xyz = (d01, d07, d14)` and `in.params2.w = topRadiusPt`.
            float d01 = saturate(in.fillColor.x);
            float d07 = saturate(in.fillColor.y);
            float d14 = saturate(in.fillColor.z);
            float wSum = max(0.0001, d01 + d07 + d14);
            d01 /= wSum; d07 /= wSum; d14 /= wSum;

            float2 pPt = in.localPos / backing0;
            float2 halfPt = max(halfSize / backing0, float2(1.0));
            float y = saturate(uvLocal.y);
            float topRPt = clamp(in.params2.w, 0.0, min(halfPt.x * 0.45, halfPt.y * 0.90));

            // Continuous perspective trapezoid slant (0.0 in 2001/2014 <-> 0.058 in 2007 Leopard!)
            float slant = 0.058 * d07;
            float hwY = max(2.0, halfPt.x * (1.0 - 2.0 * slant * (1.0 - y)));

            // Exact continuous SDF: rounded top corners (`topRPt`), crisp flush square bottom edge!
            float rC = (pPt.y < 0.0) ? topRPt : 0.0;
            float2 qD = abs(float2(pPt.x, pPt.y)) - float2(max(1.0, hwY - rC), max(1.0, halfPt.y - rC));
            float dDock = length(max(qD, 0.0)) + min(max(qD.x, qD.y), 0.0) - rC;
            float aaPt = max(fwidth(dDock), 0.5 / backing0);
            float dockMask = 1.0 - smoothstep(-aaPt * 0.65, aaPt * 0.65, dDock);
            if (dockMask <= 0.001) discard_fragment();

            // Sample live blurred desktop wallpaper for 2014 Yosemite frosted vibrancy (and subtle 2001/2007 translucency)
            float2 minUV = float2(0.0005);
            float2 maxUV = max(in.uvScale - float2(0.0005), float2(0.002));
            float lod14 = appleBlurRadiusToLod(18.0);
            float4 bg14Raw = glassMipTex.sample(sMip, clamp(in.sampleUV, minUV, maxUV), level(lod14));
            float3 bg14 = (bg14Raw.a > 1e-4) ? saturate(bg14Raw.rgb / bg14Raw.a) : float3(0.45);

            // 1) 2001 OS X Aqua: translucent white-blue horizontal pinstripe slab + crisp 1pt bright white top/side rim
            float3 aquaGrad = mix(float3(0.95, 0.97, 1.0), float3(0.86, 0.90, 0.96), y);
            float stripe01 = step(0.66, fract((in.pixelPos.y / backing0) / 3.0));
            float3 col01 = mix(aquaGrad, float3(1.0), stripe01 * 0.24);
            float a01 = mix(0.56, 0.68, y);

            // 2) 2009 OS X Snow Leopard: refractive 3D mirror glass shelf blending live aurora wallpaper + bright white bevel lip!
            float3 glassTop = mix(
                bg14 * 0.75 + float3(0.28, 0.31, 0.38),
                mix(float3(0.72, 0.77, 0.86), float3(0.90, 0.93, 0.98), y),
                0.72
            );
            float streak = exp(-pow((uvLocal.x - 0.5) * 2.5, 2.0)) * 0.16;
            float3 col07 = saturate(glassTop + float3(streak));
            float lip = smoothstep(0.84, 0.87, y);
            float3 frontFace = mix(float3(0.46, 0.50, 0.58), float3(0.24, 0.27, 0.34), saturate((y - 0.86) / 0.14));
            col07 = mix(col07, frontFace, lip);
            float edgeLine = smoothstep(0.825, 0.85, y) * (1.0 - smoothstep(0.86, 0.89, y));
            col07 = mix(col07, float3(1.0), edgeLine * 0.96);
            float a07 = mix(0.64, 0.88, lip);

            // 3) 2014 OS X Yosemite: live blurred frosted glass vibrancy matching addLiquidGlass at eraProgress == 4.0 (Light & Dark Mode!)
            float3 yosDockVeil = mix(float3(0.118, 0.125, 0.145), float3(0.94, 0.95, 0.97), lightMode);
            float yosDockMix = mix(0.56, 0.68, lightMode);
            float3 col14 = mix(bg14, yosDockVeil, yosDockMix);
            float a14 = 0.98;

            // Continuous material blend on ONE single unified silhouette!
            rgb = col01 * d01 + col07 * d07 + col14 * d14;
            float baseA = a01 * d01 + a07 * d07 + a14 * d14;

            // Crisp continuous SDF rim along top + left/right edges (omitting flush bottom edge!)
            float notBottom = 1.0 - smoothstep(halfPt.y - 1.6, halfPt.y - 0.4, pPt.y);
            float rimW = 1.0 * d01 + 1.0 * d07 + 0.75 * d14;
            float rimMask = (1.0 - smoothstep(rimW - aaPt, rimW + aaPt, -dDock)) * notBottom;
            float rimA14 = mix(0.22, 0.65, lightMode);
            float rimA = 0.80 * d01 + 0.62 * d07 + rimA14 * d14;
            rgb = mix(rgb, float3(0.98, 0.99, 1.0), rimMask * rimA);
            baseA = max(baseA, rimMask * rimA * 0.92);

            alpha = dockMask * baseA;
        }
    } else if (bypassAutoEra < 0.5 && in.styleAux.x < 4.999 && alpha > 0.35 && in.rect.z >= 14.0 * backing0 && in.rect.w >= 12.0 * backing0) {
        // 40-Year Apple UI Era Morph on Solid Buttons, Pills, Switches, and Cards (exact identity at eraProgress >= 4.999)
        float w84, w97, w01, w07, w12, w14, w26;
        appleEraWeights(in.styleAux.x, in.styleAux.y, w84, w97, w01, w07, w12, w14, w26);
        float chroma = max(rgb.r, max(rgb.g, rgb.b)) - min(rgb.r, min(rgb.g, rgb.b));
        float isAccent = smoothstep(0.14, 0.36, chroma);
        if (w97 > 0.001) {
            float3 platC = platinum1997Shade(rgb, uvLocal, in.pixelPos, in.rect.zw, backing0, 0.0);
            rgb = mix(rgb, platC, w97 * 0.85);
        }
        if (w01 > 0.001) {
            float3 aquaC = aquaGelShade(rgb, uvLocal, halfPt0, isAccent);
            rgb = mix(rgb, aquaC, w01 * mix(0.45, 0.92, isAccent));
        }
        if (w07 > 0.001) {
            float lum07 = dot(rgb, float3(0.2126, 0.7152, 0.0722));
            if (isAccent < 0.25 && lum07 > 0.88) {
                // Keep bright white cards & grouped cells crisp paper-white in Snow Leopard & iPhone OS 1 (never muddy metal!)
                float3 crisp07 = (in.styleAux.y > 0.5) ? mix(float3(1.0), rgb * 0.96, uvLocal.y) : float3(1.0, 1.0, 1.0);
                rgb = mix(rgb, crisp07, w07 * ((in.styleAux.y > 0.5) ? 0.42 : 0.75));
            } else {
                float3 leoC = leopard2007Shade(rgb, uvLocal, in.pixelPos, in.styleAux.y, isAccent);
                rgb = mix(rgb, leoC, w07 * mix(0.75, 0.95, isAccent));
            }
        }
        if (w12 > 0.001) {
            float lum12 = dot(rgb, float3(0.2126, 0.7152, 0.0722));
            if (in.styleAux.y < 0.5 && isAccent < 0.25 && lum12 > 0.88) {
                rgb = mix(rgb, float3(1.0, 1.0, 1.0), w12 * 0.70);
            } else {
                float3 ios6C = ios6GlossShade(rgb, uvLocal, in.pixelPos, lightMode, isAccent);
                rgb = mix(rgb, ios6C, w12 * mix(0.55, 0.95, isAccent));
            }
        }
    }

    if (borderW > 0.05 && in.borderColor.a > 0.001) {
        float borderMask = 1.0 - smoothstep(0.0, aa, abs(d + borderW * 0.5) - borderW * 0.5);
        float bA = borderMask * in.borderColor.a;
        float outA = bA + alpha * (1.0 - bA);
        rgb = (outA > 1e-5) ? (in.borderColor.rgb * bA + rgb * alpha * (1.0 - bA)) / outA : float3(0.0);
        alpha = outA;
    }

    return float4(rgb, alpha * shapeMask * opacity);
}

// ============================================================================
// Pass 3C: Retina CoreText, SF Symbols & Full-Color Emoji Atlas Renderer
// ============================================================================

vertex GlyphVertexOut glyphQuadVertex(
    uint vid [[vertex_id]],
    uint iid [[instance_id]],
    const device GlyphInstance* instances [[buffer(0)]],
    constant UIFrameUniforms& frame [[buffer(1)]]
) {
    constexpr float2 kCorners[6] = {
        float2(0.0, 0.0), float2(1.0, 0.0), float2(0.0, 1.0),
        float2(1.0, 0.0), float2(1.0, 1.0), float2(0.0, 1.0)
    };
    GlyphInstance g = instances[iid];
    float2 c = kCorners[vid];
    float2 localPos = g.rect.xy + c * g.rect.zw;
    float2 pos = localPos;
    if (abs(g.xform.z) > 1e-5 || abs(g.xform.w - 1.0) > 1e-5) {
        float2 rd = pos - g.xform.xy;
        pos = g.xform.xy + float2(rd.x * g.xform.w - rd.y * g.xform.z,
                                  rd.x * g.xform.z + rd.y * g.xform.w);
    }
    float2 uv = mix(g.uvRect.xy, g.uvRect.zw, c);
    float2 resolution = max(frame.resolution, float2(1.0));
    float backing = max(frame.aux.z, 1.0);
    float liftZPx = frame.stage3D2.x;
    float sliceMode = frame.stage3D2.y;
    float4 outColor = g.color;
    // Scale 3D crystal extrusion uniformly by RUN font size (NOT per-glyph bbox height!), so every letter in a word
    // ("L", "i", "v", "i", "n", "g", "T", "y", "p", "o"...) shares an exact razor-flat front & back 3D plane!
    float runFontPt = (g.flags.w < -0.5) ? (-g.flags.w) : 16.0;
    float depthScale = clamp(runFontPt / 24.0, 0.42, 1.55);
    float roomX = clamp(pos.x / resolution.x, 0.0, 1.0);
    float3 coolWin = float3(0.56, 0.76, 1.00);
    float3 midQuartz = float3(0.80, 0.86, 0.94);
    float3 warmLamp = float3(1.00, 0.82, 0.58);
    float3 roomTint = (roomX < 0.5) ? mix(coolWin, midQuartz, roomX * 2.0) : mix(midQuartz, warmLamp, (roomX - 0.5) * 2.0);
    float outSliceH = -1.0;

    if (sliceMode < -2.5) {
        // 3D AR Spatial Ambient Bloom Halo behind floating crystal glyphs
        float bloomOff = frame.stage3D2.z;
        float arStr = frame.stage3D2.w;
        pos += float2(bloomOff, bloomOff * 0.55);
        liftZPx *= depthScale;
        outColor = float4(roomTint, g.color.a * 0.075 * arStr);
    } else if (sliceMode < -1.5) {
        // 3D AR Live Mirrored Wooden Desk Reflection (foreshortened onto horizontal tabletop with silky wood-grain blur!)
        float deskYPx = frame.stage3D2.x;
        float shimmerX = frame.stage3D2.z;
        float arStr = frame.stage3D2.w;
        float distAbove = max(0.0, deskYPx - pos.y);
        float aboveMask = smoothstep(0.0, 12.0 * backing, distAbove);
        pos.x += shimmerX;
        pos.y = deskYPx + distAbove * 0.30;
        liftZPx = 0.0;
        float distFade = exp(-distAbove / (145.0 * backing)) * aboveMask;
        float3 deskTint = mix(coolWin * 0.94, warmLamp * 1.08, smoothstep(0.18, 0.82, roomX));
        outColor = float4(deskTint, g.color.a * 0.044 * distFade * arStr);
    } else if (sliceMode < -0.5) {
        // Standard 3D Paper Cast Shadow pass on z = 0 shifted tightly by studio light direction
        pos += frame.stage3D2.zw;
        liftZPx = 0.0;
        float isLight = frame.aux.y;
        float t3D = frame.stage3D1.w;
        outColor = float4(0.0, 0.0, 0.0, g.color.a * mix(0.40, 0.15, isLight) * t3D);
    } else if (sliceMode > 0.001 && sliceMode < 0.999) {
        float h = sliceMode;
        float arStr = frame.stage3D2.z;
        if (arStr > 0.01) {
            // 3D AR Continuous Solid/Crystal Extrusion Slice (smooth dissolve to 0 before arStr=0.01 -> zero exit flash!)
            liftZPx *= depthScale;
            outSliceH = h;
            float wallFade = smoothstep(0.04, 0.28, arStr);
            outColor = float4(roomTint, g.color.a * mix(0.92, 0.98, smoothstep(0.0, 0.25, h)) * wallFade);
        } else {
            // Solid 3D Extruded Letterpress Side-Wall slice (non-AR fallback)
            float isLight = frame.aux.y;
            float side = (pos.x >= frame.stage3D0.x) ? 1.0 : -1.0;
            float yaw = frame.stage3D1.y;
            float pageLight = clamp(1.0 + (-side) * 0.11 + sin(yaw) * 0.10, 0.84, 1.16);
            float chroma = max(max(g.color.r, g.color.g), g.color.b) - min(min(g.color.r, g.color.g), g.color.b);
            float3 wallRGB;
            if (chroma > 0.18) {
                wallRGB = g.color.rgb * (0.30 + 0.52 * h) * pageLight;
            } else if (isLight > 0.5) {
                wallRGB = mix(float3(0.44, 0.46, 0.52), float3(0.24, 0.26, 0.33), h) * pageLight;
            } else {
                float3 baseWall = mix(g.color.rgb * 0.18, float3(0.18, 0.22, 0.34), 0.62);
                float3 topWall = mix(g.color.rgb * 0.60, float3(0.56, 0.66, 0.86), 0.42);
                wallRGB = mix(baseWall, topWall, pow(h, 0.85)) * pageLight;
            }
            outColor = float4(saturate(wallRGB), g.color.a);
        }
    } else if (sliceMode >= 0.999) {
        // 3D AR Luminous Frosted Pearlescent Crystal Front Face (capped identically at extrudePx * depthScale!)
        float arStr = frame.stage3D2.z;
        liftZPx *= depthScale;
        outSliceH = 1.0;
        float3 pearlFace = mix(float3(0.94, 0.975, 1.00), float3(1.00, 0.965, 0.91), smoothstep(0.22, 0.82, roomX));
        outColor = float4(saturate(mix(g.color.rgb, pearlFace, arStr * 0.94)), g.color.a);
    } else if (liftZPx > 0.5) {
        // Illuminated top front face of standard extruded 3D letter
        float isLight = frame.aux.y;
        float t3D = frame.stage3D1.w;
        if (isLight < 0.5) {
            outColor.rgb = saturate(outColor.rgb + float3(0.04, 0.045, 0.055) * t3D);
        }
    }
    float2 screenPx;
    float4 clipPos = projectStage3DClip(pos, liftZPx, resolution, frame, screenPx);
    GlyphVertexOut out;
    out.position = clipPos;
    out.uv = uv;
    out.color = outColor;
    out.pixelPos = screenPx;
    out.localPixelPos = localPos;
    out.clipRect = g.clipRect;
    out.isColorGlyph = g.flags.x;
    out.isR8Mono = g.flags.y;
    out.vibrancyMode = g.flags.z;
    out.styleAux = float4(g.flags.w, outSliceH, roomX, 0.0);
    return out;
}

fragment float4 glyphQuadFragment(
    GlyphVertexOut in [[stage_in]],
    texture2d<float> atlasTex [[texture(0)]]
) {
    if (isClippedDual(in.position.xy, in.localPixelPos, in.clipRect)) {
        discard_fragment();
    }
    constexpr sampler s(address::clamp_to_edge, filter::linear);
    float2 atlasSz = float2(float(max(1u, atlasTex.get_width())), float(max(1u, atlasTex.get_height())));
    float2 uvDeriv = fwidth(in.uv) * atlasSz;
    float4 texel;
    // Engage 4-tap supersampling only when glyph is minified (zoomed-out miniature text)
    if (max(uvDeriv.x, uvDeriv.y) > 1.25) {
        float2 d = fwidth(in.uv) * 0.25;
        texel = 0.25 * (
            atlasTex.sample(s, in.uv + float2(-d.x, -d.y)) +
            atlasTex.sample(s, in.uv + float2( d.x, -d.y)) +
            atlasTex.sample(s, in.uv + float2(-d.x,  d.y)) +
            atlasTex.sample(s, in.uv + float2( d.x,  d.y))
        );
    } else {
        texel = atlasTex.sample(s, in.uv);
    }
    if (in.isColorGlyph > 0.5) {
        float a = texel.a * in.color.a;
        if (a <= 0.002) discard_fragment();
        return float4(texel.rgb / max(texel.a, 1e-4), a);
    } else {
        float rawAlpha = (in.isR8Mono > 0.5) ? texel.r : texel.a;
        // Real Per-Pixel 3D Surface-Normal Lighting for Continuous 3D AR Extruded Side Walls!
        // Uses smooth 4-tap bilinear atlas texel gradients (ZERO 2x2 dfdx/dfdy pixel-quad Moiré!).
        if (in.styleAux.y > 0.001 && in.styleAux.y < 0.999) {
            float covWall = smoothstep(0.32, 0.64, rawAlpha);
            if (covWall <= 0.12) discard_fragment();
            float2 texelStep = 1.25 / atlasSz;
            float4 sL = atlasTex.sample(s, in.uv - float2(texelStep.x, 0.0));
            float4 sR = atlasTex.sample(s, in.uv + float2(texelStep.x, 0.0));
            float4 sU = atlasTex.sample(s, in.uv - float2(0.0, texelStep.y));
            float4 sD = atlasTex.sample(s, in.uv + float2(0.0, texelStep.y));
            float aL = (in.isR8Mono > 0.5) ? sL.r : sL.a;
            float aR = (in.isR8Mono > 0.5) ? sR.r : sR.a;
            float aU = (in.isR8Mono > 0.5) ? sU.r : sU.a;
            float aD = (in.isR8Mono > 0.5) ? sD.r : sD.a;
            float2 gGrad = float2(aR - aL, aD - aU);
            float gLen = length(gGrad);
            float2 edgeN = (gLen > 1e-4) ? (-gGrad / gLen) : float2(-0.35, -0.92);
            float3 wallN = normalize(float3(edgeN.x, edgeN.y, 0.30));
            float3 Lwin = normalize(float3(-0.74, -0.58, 0.34));
            float3 Llamp = normalize(float3(0.84, -0.18, 0.50));
            float3 V = float3(0.0, 0.0, 1.0);
            float dWin = saturate(dot(wallN, Lwin));
            float dLamp = saturate(dot(wallN, Llamp));
            float sWin = pow(saturate(dot(wallN, normalize(Lwin + V))), 18.0);
            float sLamp = pow(saturate(dot(wallN, normalize(Llamp + V))), 14.0);
            float h = in.styleAux.y;
            // Smooth monotonic Z-depth shading (deeper smoked quartz in rear -> luminous crystal bevel at front!)
            float depthRamp = mix(0.42, 0.90, pow(h, 0.72));
            float frontChamfer = smoothstep(0.90, 0.99, h) * 0.22;
            float backEdge = (1.0 - smoothstep(0.0, 0.06, h)) * 0.14;
            float3 ambient = in.color.rgb * 0.28;
            float3 coolLit = float3(0.62, 0.82, 1.00) * (dWin * 0.62 + sWin * 0.40);
            float3 warmLit = float3(1.00, 0.80, 0.54) * (dLamp * (0.28 + 0.36 * in.styleAux.z) + sLamp * 0.28);
            float3 litRGB = (ambient + coolLit + warmLit) * depthRamp + in.color.rgb * (frontChamfer + backEdge);
            return float4(saturate(litRGB), covWall * in.color.a);
        }
        // Adaptive dark-mode optical gamma: restores CoreGraphics stem weight for light-on-dark text
        // without bloating dark-on-light ink (including Light Mode vibrant plusDarker ink!).
        float lum = dot(in.color.rgb, float3(0.2126, 0.7152, 0.0722));
        float isDarkerVibrant = step(1.5, in.vibrancyMode);
        float gamma = mix(mix(1.0, 0.80, smoothstep(0.20, 0.82, lum)), 1.0, isDarkerVibrant);
        float cov = pow(saturate(rawAlpha), gamma);
        if (in.styleAux.x > 0.001) {
            // Crisp 1984 Macintosh 128K 1-bit bitmap glyph stem edge sharpening
            cov = mix(cov, smoothstep(0.28, 0.56, cov), saturate(in.styleAux.x));
        }
        float a = cov * in.color.a;
        if (a <= 0.002) discard_fragment();
        return float4(in.color.rgb, a);
    }
}
"""#

    /// Composed Showcase MSL library inheriting canonical `ZeroKitCore` structs, SDF math,
    /// blur pyramid, scroll-edge pocket, aurora, cutout, and lean `uiSolidFragment` shaders.
    public static let source: String =
        ZeroKitShaderSource.sharedHeaderAndMath + "\n"
        + ZeroKitShaderSource.sharedCorePasses + "\n"
        + ZeroKitShaderSource.uiSolidFragmentSource + "\n"
        + extensionSource

}

/// Showcase-owned `CompositorRenderHooks` driving the 3D AR Crystal Typography pass
/// (mirrored wooden-desk reflection + ambient bloom + hardware Z-buffered extruded crystal slices)
/// completely outside `ZeroKitCore`.
public enum ShowcaseRenderHooks {
    public static func makeARExtrusionHooks() -> CompositorRenderHooks {
        CompositorRenderHooks(preGlass: { ctx in
            let s3d = ctx.scene.stage3D
            let arStr = s3d.effectStrength
            let extrudePx = (s3d.isActive(forLayer: RenderLayer.cardOverlays.rawValue) && arStr > 0.01 && s3d.glyphExtrudeDepthPt > 0.05)
                ? (s3d.glyphExtrudeDepthPt * ctx.scale)
                : 0.0
            guard extrudePx > 0.1 else { return 0 }
            let target = ctx.sceneTexture ?? ctx.targetTexture
            var draws = 0

            // 1. Live mirrored wooden-desk reflection (5 blurred wood-grain shimmer taps) + 2 ambient bloom taps
            var glowSlices: [(stage3D2: SIMD4<Float>, vibrancy: GlyphVibrancy?)] = []
            if s3d.reflectionPlaneYPt > 1.0 {
                let deskYPx = s3d.reflectionPlaneYPt * ctx.scale
                for shimmer in [-12.0, -6.0, 0.0, 6.0, 12.0] as [Float] {
                    glowSlices.append((SIMD4<Float>(deskYPx, -2.0, shimmer * ctx.scale, arStr), .plusLighter))
                }
            }
            for bloomOff in [-1.8, 1.8] as [Float] {
                glowSlices.append((SIMD4<Float>(extrudePx * 0.55, -3.0, bloomOff * ctx.scale, arStr), .plusLighter))
            }
            if !glowSlices.isEmpty {
                draws += ctx.compositor.encodeGlyphSlicePasses(
                    commandBuffer: ctx.commandBuffer,
                    targetTexture: target,
                    layer: .cardOverlays,
                    viewportPx: ctx.viewportPx,
                    uvScale: ctx.uvScale,
                    scene: ctx.scene,
                    slices: glowSlices,
                    useDepthBuffer: false
                )
            }

            // 2. Hardware Z-buffered 3D extruded crystal walls + pearlescent front face
            let sliceCount = min(140, max(0, Int(ceilf(extrudePx * 3.5))))
            var depthSlices: [(stage3D2: SIMD4<Float>, vibrancy: GlyphVibrancy?)] = []
            depthSlices.reserveCapacity(sliceCount + 1)
            for sIdx in 0..<sliceCount {
                let h = Float(sIdx) / Float(max(1, sliceCount))
                depthSlices.append((SIMD4<Float>(h * extrudePx, max(0.002, min(0.996, h)), arStr, extrudePx), nil))
            }
            depthSlices.append((SIMD4<Float>(extrudePx, 1.0, arStr, extrudePx), nil))
            draws += ctx.compositor.encodeGlyphSlicePasses(
                commandBuffer: ctx.commandBuffer,
                targetTexture: target,
                layer: .cardOverlays,
                viewportPx: ctx.viewportPx,
                uvScale: ctx.uvScale,
                scene: ctx.scene,
                slices: depthSlices,
                useDepthBuffer: true
            )
            return draws
        })
    }
}
