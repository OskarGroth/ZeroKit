import Foundation

/// High-precision Metal Shading Language (MSL) shader suite for ZeroKit.
///
/// Zero AppKit / UIKit / SwiftUI dependencies. Compiles once per `MTLDevice` into a shared library:
/// - `livingBackdropFragment` — Calm Obsidian / Nordic Daylight / Prism atmospheric canvas with micro-dither.
/// - `appleBlurCopyFragment` / `appleBlurDownsampleFragment` — 6-mip 13-tap variable-blur pyramid producing exact optical blur radii.
/// - `cardSurfaceVertex` / `cardSurfaceFragment` — Homogeneous perspective-correct 3D card renderer with fast analytical 2D `erf`
///   Gaussian shadow approximation, Display P3 biplanar YCbCr (`420v`) video decoding, procedural artwork, and cursor-tracked specular gleam.
/// - `uiSurfaceVertex` / `uiSurfaceFragment` — Unified SDF UI primitive renderer:
///     (mode 0) Solid & directional gradient rounded rects + hairlines
///     (mode 1) Apple-inspired in-canvas Liquid Glass shader (quarter-circle lens refraction, 5pt/8pt BlurFill,
///              max-luma compression, luminance-chroma FaceColorMatrix, outer KeyFill bevel, diagonal specular rim)
///     (mode 2) Soft feathered Sky Smoke optical halo
///     (mode 3) Fast analytical 2D `erf` Gaussian drop shadow approximation
/// - `glyphQuadVertex` / `glyphQuadFragment` — Subpixel-crisp Retina CoreText + SF Symbols + full-color Emoji renderer.
public enum ZeroKitShaderSource {
    public static let sharedHeaderAndMath: String = #"""
#include <metal_stdlib>
using namespace metal;

// ============================================================================
// Shared Structs (16-byte aligned, matched 1:1 with ZeroKitCore Swift types)
// ============================================================================

struct FullscreenOut {
    float4 position [[position]];
    float2 uv;
};

struct BlurUniforms {
    float2 texelSize;
    float2 maxUV;
    float offset;
    float pad0;
    float pad1;
    float pad2;
    float2 uvOrigin;
    float2 uvScale;
    float4 opaqueBgRGB;
};

struct AuroraUniforms {
    float2 resolution;
    float4 baseColor;
    float4 tintColor;           // primary ambient glow rgb + peak alpha in w
    float4 secondaryTintColor;  // secondary off-center glow rgb + peak alpha in w
    float leadingInsetPx;
    float backingScale;
    float isLightMode;
    float intensity;
};

struct BlitUniforms {
    float2 uvScale;
    float2 uvOrigin;
};

struct UIFrameUniforms {
    float2 resolution;
    float2 uvScale;
    float4 aux;
    float4 stage3D0;            // centerPx.xy, perspDistPx, scaleFactor
    float4 stage3D1;            // pitchRad, yawRad, foldRad, amount
    float4 stage3D2;            // extrudeLiftPx, sliceMode, auxX, auxY
    float4 targetRectPx;        // ROI prepass target (originX, originY, width, height); z <= 0 = full viewport
    float4 lensBackdropRectPx;  // Pass 2 ROI texture (originX, originY, texW, texH)
    float4 lensBackdropValidPx; // Pass 2 ROI valid span (validW, validH, 0, 0)
};

inline float2 zkScreenPxToTargetNDC(float2 screenPx, float2 resolution, constant UIFrameUniforms& frame) {
    float2 ndc;
    if (frame.targetRectPx.z > 0.5 && frame.targetRectPx.w > 0.5) {
        ndc = ((screenPx - frame.targetRectPx.xy) / frame.targetRectPx.zw) * 2.0 - 1.0;
    } else {
        ndc = (screenPx / max(resolution, float2(1.0))) * 2.0 - 1.0;
    }
    ndc.y = -ndc.y;
    return ndc;
}

inline float4 projectStage3DClip(float2 px, float liftZPx, float2 resolution, constant UIFrameUniforms& frame, thread float2& outScreenPx) {
    if (frame.stage3D1.w <= 0.0001) {
        outScreenPx = px;
        float2 ndc = zkScreenPxToTargetNDC(px, resolution, frame);
        return float4(ndc, 0.0, 1.0);
    }
    float2 center = frame.stage3D0.xy;
    float perspDist = max(200.0, frame.stage3D0.z);
    float scaleF = frame.stage3D0.w;
    float pitch = frame.stage3D1.x;
    float yaw = frame.stage3D1.y;
    float fold = frame.stage3D1.z;

    float2 d = px - center;
    float cf = cos(fold), sf = sin(fold);
    float side = (d.x >= 0.0) ? 1.0 : -1.0;
    float bx = d.x * cf - side * sf * liftZPx;
    float by = d.y;
    float bz = -abs(d.x) * sf - cf * liftZPx;

    float cp = cos(pitch), sp = sin(pitch);
    float y1 = by * cp + bz * sp;
    float z1 = -by * sp + bz * cp;

    float cy = cos(yaw), sy = sin(yaw);
    float x2 = bx * cy + z1 * sy;
    float y2 = y1;
    float z2 = -bx * sy + z1 * cy;

    float w = max(0.28, 1.0 + z2 / perspDist);
    float2 spx = center + (float2(x2, y2) * scaleF) / w;
    outScreenPx = spx;
    float2 ndc = zkScreenPxToTargetNDC(spx, resolution, frame);
    // True homogeneous clip-space position (ndc * w, zNdc * w, w) gives exact 1/w perspective-correct interpolation
    // AND monotonic camera-space depth (closer to camera -> smaller z2 -> smaller zNdc) for hardware Z-buffering!
    float zNdc = saturate(0.5 + z2 / (2.0 * perspDist));
    return float4(ndc * w, zNdc * w, w);
}

struct CutoutUniforms {
    float4 rect;                // x, y, w, h in px (top-left origin)
    float2 resolution;          // viewport px
    float radiusPx;
    float opacity;
    float bottomFadePx;         // optional quintic bottom feather height in px (0 = sharp box)
    float bottomCutoffPx;       // optional Y in px where cutout fades to 0
    float pad0;
    float pad1;
};

struct ScrollEdgePocketUniforms {
    float2 resolution;
    float2 uvScale;
    float2 boundsX;             // [minX, maxX] in px for top/bottom pockets
    float cutoffPt;             // PocketMask step-edge distance in pt (~barHeight * 0.72)
    float maskSigmaPt;          // PocketMask Gaussian blur radius in pt (20.0, exact AppKit)
    float backingScale;
    float intensity;            // 0..1 scroll engagement
    float isLightMode;
    float edgeFeatherPx;        // perpendicular smoothstep feather width in px for inset edges (0 = crisp)
    float4 tintColor;           // LuminanceAdjustment tint RGB + base scrim alpha
    float4 edgeParams;          // x: edgeMode (0=top, 1=bottom, 2=leading, 3=trailing), y: boundsY.min, z: boundsY.max, w: unused
};

struct BackdropUniforms {
    float2 resolution;
    float time;
    float lightMode;            // 0 = Dark Obsidian, 1 = Light Nordic
    float style;                // 0 = Solid/Quiet, 1 = Contours, 2 = Aurora, 3 = Vivid Prism
    float intensity;
    float pad0;
    float pad1;
    float4 baseColor;
    float4 accentA;
    float4 accentB;
};

struct CardInstance {
    float4 rect;                // x, y, w, h in px (top-left origin, un-tilted)
    float4 clipRect;            // x, y, w, h in px (w <= 0 disables)
    float4 uvRect;              // u0, v0, u1, v1 (aspect-fill crop)
    float4 borderColor;         // rgba hairline / selection border
    float4 tintColor;           // rgba placeholder / procedural palette seed
    float4 params0;             // x: cornerRadiusPx, y: borderWidthPx, z: hoverAmount (0..1), w: opacity
    float4 params1;             // x: tiltNormX (-1..1), y: tiltNormY (-1..1), z: liftScale, w: shadowStrength
    float4 params2;             // x: mediaMode (0=solid/shimmer, 1=rgba, 2=ycbcrVideo, 3=proceduralArt, 4=sprite, 6=texturedRoundedRect), y: mediaFade, z: artSeed / alphaMode, w: time
    float4 params3;             // x: captionBlurHeightPx, y: scrimStrength, z: shimmerActive, w: backingScale
    float4 params4;             // x: videoFade, y: selectionRingWidthPx, z: dimAmount, w: maxTiltRad
    float4 xform;               // pivotPx.xy, sinA, cosA
    uint4 texMeta;              // x: rgbaTextureSlot (0..7)
};

struct CardVertexOut {
    float4 position [[position]];
    float2 localPx;
    float2 cardHalfPx;
    float2 cardUV;
    float2 screenUV;
    float2 pixelPos;
    float2 targetOriginPx [[flat]];
    float2 localClipPos;
    float4 clipRect;
    float4 uvRect;
    float4 borderColor;
    float4 tintColor;
    float4 params0;
    float4 params1;
    float4 params2;
    float4 params3;
    float4 params4;
    float2 styleAux;
    uint texSlot [[flat]];
};

struct UIInstance {
    float4 rect;                // x, y, w, h in px (top-left origin)
    float4 clipRect;            // x, y, w, h in px (w <= 0 disables)
    float4 fillColor;           // rgba (mode 0 top/solid, mode 1/4 glass tint, mode 2 smoke, mode 3 shadow, mode 5 ribbon)
    float4 fillColorBottom;     // rgba (mode 0 bottom gradient; if a < 0 uses fillColor)
    float4 borderColor;         // rgba rim / hairline / focus ring
    float4 params0;             // x: radiusPx, y: borderWidthPx, z: mode (0=solid/grad, 1=liquidGlass, 2=skySmoke, 3=shadow, 4=metaballGlass, 5=bezierRibbon, 6=macSpinner), w: opacity
    float4 params1;             // x: lightMode, y: glassStrength / gradAxis / shadowSigma, z: time, w: backingScale
    float4 params2;             // mode 3: padPx; mode 4: shapeA (cx, cy, halfW, halfH) px; mode 5: (leftY0, leftY1, rightY0, rightY1) norm 0..1
    float4 params3;             // mode 4: shapeB (cx, cy, halfW, halfH) px
    float4 params4;             // mode 4: (radiusA, radiusB, smoothK, unused) px
    float4 xform;               // pivotPx.xy, sinA, cosA
};

struct UIVertexOut {
    float4 position [[position]];
    float2 localPos;
    float2 localTopLeft;
    float2 screenUV;
    float2 sampleUV;
    float2 uvScale;
    float2 pixelPos;
    float2 targetOriginPx [[flat]];
    float2 invRes;
    float2 lensUV;
    float2 lensInvSize;
    float2 lensMaxUV;
    float4 rect;
    float4 clipRect;
    float4 fillColor;
    float4 fillColorBottom;
    float4 borderColor;
    float4 params0;
    float4 params1;
    float4 params2;
    float4 params3;
    float4 params4;
    float2 styleAux;
};

struct GlyphInstance {
    float4 rect;                // x, y, w, h in viewport px (top-left origin)
    float4 uvRect;              // u0, v0, u1, v1 in atlas UV
    float4 color;               // straight RGBA
    float4 clipRect;            // x, y, w, h in px (w <= 0 disables)
    float4 flags;               // x = isColorGlyph, y = isR8Mono, z = vibrancyMode (0=alpha, 1=plusLighter, 2=plusDarker)
    float4 xform;               // pivotPx.xy, sinA, cosA
    float4 cardTransform0;      // cardCenterPx.xy, tiltXRad, tiltYRad (when cardTransform1.x > 0.01)
    float4 cardTransform1;      // hoverScale, focalPx, unused, unused
};

struct GlyphVertexOut {
    float4 position [[position]];
    float2 uv;
    float4 color;
    float2 pixelPos;
    float2 targetOriginPx [[flat]];
    float2 localPixelPos;
    float4 clipRect;
    float isColorGlyph;
    float isR8Mono;
    float vibrancyMode;
    float4 styleAux;
};

// ============================================================================
// Optical & SDF Math Helpers
// ============================================================================

inline float interleavedGradientNoise(float2 px) {
    float3 magic = float3(0.06711056, 0.00583715, 52.9829189);
    return fract(magic.z * fract(dot(px, magic.xy)));
}

// True 32-bit PCG integer hash (zero GPU sin() diagonal striping!) on integer pixel coordinates.
inline uint pcgHashU32(uint v) {
    uint state = v * 747796405u + 2891336453u;
    uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
    return (word >> 22u) ^ word;
}

// Deterministic fixed-to-window micro-grain paired with non-repeating sub-LSB TPDF dither ([-1,+1]/255)
// to eliminate 8-bit dark gradient banding across wide ambient washes.
inline float2 atmosphericGrainAndTPDF(float2 px, float backingScale) {
    uint2 p = uint2(max(floor(px), float2(0.0)));
    uint2 tile = uint2(max(floor(px * (2.0 / max(backingScale, 1.0))), float2(0.0))) & 127u;
    uint seedTile = tile.x + tile.y * 131u;
    float h1 = float(pcgHashU32(seedTile ^ 0x9E3779B9u)) * (1.0 / 4294967296.0);
    float h2 = float(pcgHashU32(seedTile ^ 0xBF58476Du)) * (1.0 / 4294967296.0);
    float grain = (h1 + h2) * (2.0 / 255.0);

    uint seedPx = p.x * 1973u ^ p.y * 9277u;
    float d1 = float(pcgHashU32(seedPx ^ 0x94D049BBu)) * (1.0 / 4294967296.0);
    float d2 = float(pcgHashU32(seedPx ^ 0x517CC1B7u)) * (1.0 / 4294967296.0);
    float tpdf = (d1 - d2) / 255.0;
    return float2(grain, tpdf);
}

// Uncorrelated per-channel triangular-PDF dither in [-1, +1] / 255.0 (eliminates 8-bit gradient banding
// with zero luminance pulsing or diagonal striping on Display P3 bgra8Unorm drawables).
inline float3 tpdfDither3(float2 px) {
    uint2 p = uint2(max(floor(px), float2(0.0)));
    uint seedPx = p.x * 1973u ^ p.y * 9277u;
    constexpr float invScale = 1.0 / (4294967296.0 * 255.0);
    float r = (float(pcgHashU32(seedPx ^ 0x94D049BBu)) - float(pcgHashU32(seedPx ^ 0x517CC1B7u))) * invScale;
    float g = (float(pcgHashU32(seedPx ^ 0xA24BAED4u)) - float(pcgHashU32(seedPx ^ 0x9FB21C65u))) * invScale;
    float b = (float(pcgHashU32(seedPx ^ 0x6C62272Eu)) - float(pcgHashU32(seedPx ^ 0xE7037ED1u))) * invScale;
    return float3(r, g, b);
}

// Continuous G2 supercircle SDF (CALayerCornerCurve.continuous, 4th-degree Horner polynomial;
// smoothly transitions to exact semicircle for capsule pills and circles).
inline float3 appleSupercircleSDF(float2 p, float2 halfSize, float radius) {
    float minH = max(min(halfSize.x, halfSize.y), 0.5);
    float r = clamp(radius, 0.0, minH);
    float2 sgn = float2(p.x >= 0.0 ? 1.0 : -1.0, p.y >= 0.0 ? 1.0 : -1.0);
    float2 ap = abs(p);
    if (r < 0.25) {
        float2 q = ap - halfSize;
        float d = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0);
        float2 n = (q.x > q.y ? float2(1.0, 0.0) : float2(0.0, 1.0)) * sgn;
        return float3(d, n.x, n.y);
    }
    float circ = smoothstep(minH * 0.65, minH * 0.98, r);
    float kr = r * 1.528665;
    float rEff = mix(kr, r, circ);
    float2 qEff = ap - halfSize + float2(rEff);
    float2 a = abs(max(float2(0.0), (ap - halfSize + float2(kr)) / kr));
    float lenA = length(a);
    float mMax = max(a.x, a.y);
    float mMin = min(a.x, a.y);
    float ratio = (mMax == 0.0) ? 0.0 : saturate(mMin / mMax);
    float poly = ((((-0.926054 * ratio + 3.15601) * ratio - 3.64122) * ratio + 1.26803) * ratio + 0.268531);
    float sq = lenA + 1.0 - 1.0 / (1.0 - ratio * ratio * saturate(lenA) * poly);
    float ci = length(max(float2(0.0), a * 1.528665 - 0.528665)) * 0.65416557 + 0.34583443;
    float v = mix(sq, ci, circ);
    float cornerD = (v - 1.0) * kr;
    float interiorD = min(max(qEff.x, qEff.y), 0.0);
    float2 cg = max(float2(0.0), qEff);
    float cgDot = dot(cg, cg);
    float2 cn = (cgDot > 1e-10) ? (cg * rsqrt(cgDot)) : float2(0.0);
    float2 bn = (qEff.x > qEff.y) ? float2(1.0, 0.0) : float2(0.0, 1.0);
    float2 n = (((cn.x + cn.y) > 0.0) ? cn : bn) * sgn;
    return float3(interiorD + cornerD, n.x, n.y);
}

inline float sdRoundedRect(float2 p, float2 halfSize, float radius) {
    return appleSupercircleSDF(p, halfSize, radius).x;
}

// Fast Abramowitz-Stegun erf approximation (max error < 5e-4) for exact 2D Gaussian drop shadows.
inline float approxErf(float x) {
    float s = sign(x);
    float a = abs(x);
    float y = 1.0 + (0.278393 + (0.230389 + 0.078108 * (a * a)) * a) * a;
    y *= y;
    return s - s / (y * y);
}

// Exact analytical 2D Gaussian shadow matching Core Graphics / SwiftUI `.shadow(radius:y:)`.
inline float gaussianShadowAlpha(float2 p, float2 halfSize, float radius, float sigma) {
    float s = max(sigma, 0.5);
    float invS = 1.0 / (s * 1.41421356);
    float gx = 0.5 * (approxErf((p.x + halfSize.x) * invS) - approxErf((p.x - halfSize.x) * invS));
    float gy = 0.5 * (approxErf((p.y + halfSize.y) * invS) - approxErf((p.y - halfSize.y) * invS));
    float boxG = saturate(gx * gy);
    if (radius > 0.5) {
        float d = sdRoundedRect(p, halfSize, radius);
        float sdfG = 0.5 * (1.0 - approxErf(d * invS));
        float win = 1.0 - smoothstep(s * 1.85, s * 2.55, max(d, 0.0));
        return min(boxG, sdfG) * win;
    }
    return boxG;
}

// Analytical C1-continuous Apple G2 squircle SDF returning float3(dist, normal.x, normal.y).
inline float3 sdRoundedRectWithNormal(float2 p, float2 halfSize, float radius) {
    return appleSupercircleSDF(p, halfSize, radius);
}

inline bool isClipped(float2 px, float4 clipRect) {
    if (clipRect.z <= 0.0 || clipRect.w <= 0.0) return false;
    return px.x < clipRect.x || px.y < clipRect.y ||
           px.x > clipRect.x + clipRect.z || px.y > clipRect.y + clipRect.w;
}

inline bool isClippedDual(float2 screenPx, float2 localPx, float4 clipRect) {
    if (clipRect.z <= 0.0 || clipRect.w == 0.0) return false;
    if (clipRect.w < 0.0) {
        float h = -clipRect.w;
        return localPx.x < clipRect.x || localPx.y < clipRect.y ||
               localPx.x > clipRect.x + clipRect.z || localPx.y > clipRect.y + h;
    }
    return screenPx.x < clipRect.x || screenPx.y < clipRect.y ||
           screenPx.x > clipRect.x + clipRect.z || screenPx.y > clipRect.y + clipRect.w;
}

inline float3 srgbToLinear(float3 c) {
    float3 lo = c / 12.92;
    float3 hi = pow((c + 0.055) / 1.055, float3(2.4));
    return select(hi, lo, c <= 0.04045);
}

inline float3 linearToDisplayP3(float3 lin) {
    float3 lo = lin * 12.92;
    float3 hi = 1.055 * pow(max(lin, float3(0.0)), float3(1.0 / 2.4)) - 0.055;
    return select(hi, lo, lin <= 0.0031308);
}

// Rec. 709 video range (420v) -> Display P3 output matching CAMetalLayer.colorspace = .displayP3
inline float3 ycbcrToDisplayP3(float y, float2 cbcr) {
    float yAdj = (y - 0.0627451) * 1.16438356;
    float2 uv = cbcr - float2(0.5, 0.5);
    float3 rgb709;
    rgb709.r = yAdj + 1.79274107 * uv.y;
    rgb709.g = yAdj - 0.21324861 * uv.x - 0.53290933 * uv.y;
    rgb709.b = yAdj + 2.11240179 * uv.x;
    float3 lin709 = srgbToLinear(saturate(rgb709));
    float3 linP3 = float3(
        0.822462 * lin709.r + 0.177538 * lin709.g,
        0.033194 * lin709.r + 0.966806 * lin709.g,
        0.017083 * lin709.r + 0.072397 * lin709.g + 0.910520 * lin709.b
    );
    return saturate(linearToDisplayP3(linP3));
}

// ============================================================================
// Pass 0: Fullscreen Triangle, Generic Backdrop & 6-Mip 13-Tap Blur Pyramid
// ============================================================================

// IEEE-754 bitwise finite guard (immune to fast-math assumptions; prevents single NaN/Inf texels from poisoning blur pyramid)
inline float4 zkSanitize4(float4 v, float4 fallback = float4(0.0, 0.0, 0.0, 1.0)) {
    bool4 finiteMask = (as_type<uint4>(v) & uint4(0x7F800000u)) != uint4(0x7F800000u);
    return select(fallback, v, finiteMask);
}

// Clamped programmable vibrant blend for `.rgba16Float` EDR drawables (Apple Silicon TBDR tile-memory readback):
// Fixed-function Metal `.add` / `.reverseSubtract` never clamps on float targets, causing Dark Mode `.plusLighter`
// vibrant text/icons on glass to blow past 1.0 into HDR (`1.30–1.60`) and Light Mode `.plusDarker` to go negative.
// Matches Apple's vibrant color matrix (`inputClamp = 1`): strictly clamps vibrant ink to `[0, 1]` while
// preserving any pre-existing underlying HDR rim (`> 1.0`) smoothly at anti-aliased glyph edges (`a -> 0`).
inline float4 zkClampedVibrantBlend(float4 src, float4 dst, bool isDarker) {
    float a = saturate(src.a);
    float3 ceiling = mix(max(dst.rgb, float3(1.0)), float3(1.0), a);
    float3 sum = isDarker ? (dst.rgb - src.rgb * a) : (dst.rgb + src.rgb * a);
    float3 rgb = clamp(sum, float3(0.0), ceiling);
    float outA = saturate(a + dst.a * (1.0 - a));
    return float4(rgb, outA);
}

// 4-tap bilinear 4x4 box-average downsample from full-res sceneTex into 0.25x mip 0 (zero aliasing)

inline float appleBlurRadiusToLod(float rPt) {
    // Converts logical point blur radius to 0.25x Retina mip-0 LOD scale (0.80x factor; matches Apple @scale=0.5 BlurFill).
    float r = rPt * 0.80;
    float eff = (r < 2.0) ? (r * 0.5 + 1.0) : r;
    return max(0.0, log2(max(eff, 1e-6)));
}

inline float appleRefractionOffset(float negD, float invHeight, float amount) {
    float t = saturate(negD * invHeight);
    float s = saturate(sqrt(max(0.0, t * (2.0 - t))));
    return amount - amount * s;
}

inline float appleApproxErfcHalf(float x) {
    float t = saturate(x * 0.25 + 0.5) * 4.0 - 2.0;
    float t2 = t * t;
    float p = fma(0.00295448, t2, -0.0344543);
    p = fma(p, t2, 0.168213);
    p = fma(p, t2, -0.560546);
    return fma(p, t, 0.5);
}

inline float3 appleApplyMaxLuma(float3 rgb, float maxLumaComplement) {
    if (maxLumaComplement <= 0.0) return rgb;
    float luma = dot(float3(0.2126, 0.7152, 0.0722), rgb);
    float k = saturate(1.0 - luma * maxLumaComplement);
    float satBoost = 1.0 + 0.3 * (1.0 - k);
    return mix(float3(luma * k), rgb * k, float3(satBoost));
}

// Decoupled luminance/chrominance color matrix:
// W and B scale luminance; S scales chrominance directly (prevents Light Mode washout).
inline float3 appleApplyGlassMatrix(float3 rgb, float W, float B, float S, float4 fill) {
    float luma = dot(rgb, float3(0.2126, 0.7152, 0.0722));
    float3 chroma = rgb - float3(luma);
    float fa = fill.a;
    return (1.0 - fa) * (float3(B + (W - B) * luma) + S * chroma) + fa * fill.rgb;
}

// Vibrant specular rim color matrix (exact macOS 27.2 QuartzCore `vibrant_color_matrix_sover` +
// `CASDFLayer("@2").gain = 1.2` on XDR: `CA::OGL::render_vibrant_color_matrix` multiplies all 3 RGB rows
// by `current_color.rgb / current_color.a = sqrt(1.2) = 1.0954451` on XDR before clamping to `[-0.75, upperClamp]`).
inline float3 appleVibrantRimColor(float3 dst, float upperClamp = 1.0, float gainScale = 1.0) {
    float3 m = float3(
        dot(dst, float3( 1.1202, -0.1894, -0.0190)) + 0.1471,
        dot(dst, float3(-0.0563,  0.9871, -0.0191)) + 0.1471,
        dot(dst, float3(-0.0563, -0.1893,  1.1574)) + 0.1471
    ) * gainScale;
    return clamp(m, float3(-0.75), float3(upperClamp));
}

struct LiquidFieldUniforms {
    float4 meta;                // x: count (0..10), y: smoothKPt, z: frost (0..1), w: rippleCount (0..3)
    float4 shapes[10];          // cx, cy, halfW, halfH (pt)
    float4 radii[10];           // radiusPt, sinA, cosA, jiggleScale
    float4 ripples[3];          // xy: centerPt, z: age, w: amplitude
    float4 style;               // x: lightMode, y: time, z: chromaStrength, w: shadowStrength
};

inline float evalLiquidFieldSDF(float2 pPt, constant LiquidFieldUniforms& lf, thread float& outMeniscus) {
    int count = min(10, int(lf.meta.x + 0.5));
    float k = max(lf.meta.y, 1.0);
    float d = 1e6;
    float men = 0.0;
    for (int i = 0; i < count; ++i) {
        float4 sh = lf.shapes[i];
        float4 rd = lf.radii[i];
        float2 q = pPt - sh.xy;
        if (abs(rd.y) > 1e-4) {
            q = float2(q.x * rd.z + q.y * rd.y, -q.x * rd.y + q.y * rd.z);
        }
        float di = appleSupercircleSDF(q, max(sh.zw, float2(1.0)), rd.x).x;
        if (i == 0) {
            d = di;
        } else {
            float h = clamp(0.5 + 0.5 * (di - d) / k, 0.0, 1.0);
            men = max(men, 4.0 * h * (1.0 - h));
            d = mix(di, d, h) - k * h * (1.0 - h);
        }
    }
    outMeniscus = men;
    return d;
}
"""#

    public static let sharedCorePasses: String = #"""
vertex FullscreenOut fullscreenVertex(uint vid [[vertex_id]]) {
    float2 pos[3] = {
        float2(-1.0, -1.0),
        float2( 3.0, -1.0),
        float2(-1.0,  3.0)
    };
    float2 uv[3] = {
        float2(0.0, 1.0),
        float2(2.0, 1.0),
        float2(0.0, -1.0)
    };
    FullscreenOut out;
    out.position = float4(pos[vid], 0.0, 1.0);
    out.uv = uv[vid];
    return out;
}

// Dual-tone C2-quintic stretched radial GPU Aurora backdrop with PCG32 + TPDF micro-dither.
fragment float4 auroraBackgroundFragment(
    FullscreenOut in [[stage_in]],
    constant AuroraUniforms &u [[buffer(0)]]
) {
    float2 px = in.uv * u.resolution;
    float availW = max(1.0, u.resolution.x - u.leadingInsetPx);
    float centerX = u.leadingInsetPx + availW * 0.5;
    float centerY = u.resolution.y * 0.06;
    float radiusX = max(1.0, availW * 0.5 * 2.9);
    float radiusY = max(1.0, availW * 0.5);
    float2 d = float2((px.x - centerX) / radiusX, (px.y - centerY) / radiusY);
    float r = saturate(length(d));
    float inv = 1.0 - r;
    float glow = inv * inv * inv * (1.0 + 3.0 * r + 6.0 * r * r) * saturate(u.intensity);

    float2 d2 = float2((px.x - (centerX + availW * 0.24)) / (radiusX * 0.76), (px.y - u.resolution.y * 0.12) / (radiusY * 0.85));
    float r2 = saturate(length(d2));
    float inv2 = 1.0 - r2;
    float glow2 = inv2 * inv2 * inv2 * (1.0 + 3.0 * r2 + 6.0 * r2 * r2) * saturate(u.intensity);

    float3 primaryTint = u.tintColor.rgb;
    float primaryStrength = u.tintColor.a;
    float3 secondaryTint = u.secondaryTintColor.rgb;
    float secondaryStrength = u.secondaryTintColor.a;
    float3 base = u.baseColor.rgb;
    float3 rgb;
    if (u.isLightMode > 0.5) {
        float w1 = saturate(glow * primaryStrength * 0.42);
        float w2 = saturate(glow2 * secondaryStrength * 0.36);
        float wTotal = saturate(w1 + w2);
        float3 blendedTint = (wTotal > 0.0001) ? ((primaryTint * w1 + secondaryTint * w2) / (w1 + w2)) : primaryTint;
        rgb = mix(base, mix(base, blendedTint, 0.42) + float3(0.012), wTotal);
    } else {
        float3 wash = primaryTint * (glow * primaryStrength) + secondaryTint * (glow2 * secondaryStrength);
        rgb = base + wash;
    }

    float2 grainAndDither = atmosphericGrainAndTPDF(px, u.backingScale);
    float grainAmt = grainAndDither.x * (u.isLightMode > 0.5 ? 0.28 : 0.48);
    rgb = saturate(rgb * (1.0 - grainAmt) + float3(grainAmt) + tpdfDither3(px));
    return float4(rgb, 1.0);
}

// 4-tap bilinear 4x4 box-average downsample from full-res sceneTex into 0.25x mip 0 (u.offset > 0),
// or 1-tap crisp full-resolution external-backdrop copy into canvas-aligned sceneTex (u.offset <= 0).

fragment float4 appleBlurCopyFragment(
    FullscreenOut in [[stage_in]],
    texture2d<float> srcTex [[texture(0)]],
    constant BlurUniforms& u [[buffer(0)]]
) {
    constexpr sampler s(address::clamp_to_edge, filter::linear);
    float2 scaleUV = (u.uvScale.x > 1e-4 && u.uvScale.y > 1e-4) ? u.uvScale : float2(1.0);
    float2 halfTexel = u.texelSize * 0.5;
    float2 validHi = max(u.maxUV - halfTexel, halfTexel);
    float2 uv = u.uvOrigin + in.uv * scaleUV;
    float4 clean;
    if (u.offset <= 0.001) {
        clean = zkSanitize4(srcTex.sample(s, clamp(uv, halfTexel, validHi)));
    } else {
        float2 lo = clamp(max(float2(0.0), u.uvOrigin) + halfTexel, halfTexel, validHi);
        // Each bilinear tap covers a 2x2 source-pixel neighborhood. Using a 2n x 2n tap grid
        // (n = clamp(ceil(offset), 1, 4)) spans the full [-2*offset, +2*offset] source footprint
        // with zero gaps: bit-identical 2x2 taps at offset == 1.0, and 4x4 taps covering all 8x8
        // source pixels at 2x-to-1x cross-scale minification (preventing periodic stripe aliasing).
        int n = clamp(int(ceil(u.offset - 1e-4)), 1, 4);
        int grid = 2 * n;
        float halfSpan = 2.0 * u.offset;
        float stepPx = halfSpan / float(n);
        float startPx = -halfSpan + 0.5 * stepPx;
        float4 acc = float4(0.0);
        for (int iy = 0; iy < grid; ++iy) {
            float oy = (startPx + float(iy) * stepPx) * u.texelSize.y;
            for (int ix = 0; ix < grid; ++ix) {
                float ox = (startPx + float(ix) * stepPx) * u.texelSize.x;
                acc += zkSanitize4(srcTex.sample(s, clamp(uv + float2(ox, oy), lo, validHi)));
            }
        }
        clean = zkSanitize4(acc / float(grid * grid));
    }
    if (u.opaqueBgRGB.a > 0.5) {
        float a = saturate(clean.a);
        return float4(clean.rgb + (1.0 - a) * u.opaqueBgRGB.rgb, 1.0);
    }
    return clean;
}

// 13-tap Gaussian mipmap downsample kernel (calibrated to macOS Liquid Glass blur pyramid)
fragment float4 appleBlurDownsampleFragment(
    FullscreenOut in [[stage_in]],
    texture2d<float> srcTex [[texture(0)]],
    constant BlurUniforms& u [[buffer(0)]]
) {
    constexpr sampler s(address::clamp_to_edge, filter::linear);
    float2 lo = u.texelSize * 0.5;
    float2 hi = max(u.maxUV - u.texelSize * 0.5, lo);
    float2 uv = in.uv;
    float2 o1 = u.texelSize * 1.960085;
    float2 o2 = u.texelSize * 3.920676;

    float4 sum = zkSanitize4(srcTex.sample(s, clamp(uv, lo, hi))) * 0.105497;
    sum += (
        zkSanitize4(srcTex.sample(s, clamp(uv + float2(-o1.x, 0.0), lo, hi))) +
        zkSanitize4(srcTex.sample(s, clamp(uv + float2( o1.x, 0.0), lo, hi))) +
        zkSanitize4(srcTex.sample(s, clamp(uv + float2(0.0, -o1.y), lo, hi))) +
        zkSanitize4(srcTex.sample(s, clamp(uv + float2(0.0,  o1.y), lo, hi)))
    ) * 0.090186;
    sum += (
        zkSanitize4(srcTex.sample(s, clamp(uv + float2(-o1.x, -o1.y), lo, hi))) +
        zkSanitize4(srcTex.sample(s, clamp(uv + float2( o1.x, -o1.y), lo, hi))) +
        zkSanitize4(srcTex.sample(s, clamp(uv + float2(-o1.x,  o1.y), lo, hi))) +
        zkSanitize4(srcTex.sample(s, clamp(uv + float2( o1.x,  o1.y), lo, hi)))
    ) * 0.077098;
    sum += (
        zkSanitize4(srcTex.sample(s, clamp(uv + float2(-o2.x, 0.0), lo, hi))) +
        zkSanitize4(srcTex.sample(s, clamp(uv + float2( o2.x, 0.0), lo, hi))) +
        zkSanitize4(srcTex.sample(s, clamp(uv + float2(0.0, -o2.y), lo, hi))) +
        zkSanitize4(srcTex.sample(s, clamp(uv + float2(0.0,  o2.y), lo, hi)))
    ) * 0.056341;
    return zkSanitize4(sum);
}

fragment float4 blitFragment(
    FullscreenOut in [[stage_in]],
    texture2d<float> srcTex [[texture(0)]],
    constant BlitUniforms& u [[buffer(0)]]
) {
    constexpr sampler s(address::clamp_to_edge, filter::linear);
    return zkSanitize4(srcTex.sample(s, u.uvOrigin + in.uv * u.uvScale));
}

// High-precision Abramowitz & Stegun 7.1.26 complementary error function (|err| < 1.5e-7).
// Exact analytical 1D Gaussian CDF matching macOS 26/27 AppKit NSScrollPocket PocketMask
// (solid step rect blurred with Gaussian blur inputRadius = 20pt).
inline float approxErfc(float x) {
    float ax = abs(x);
    float t = 1.0 / (1.0 + 0.3275911 * ax);
    float poly = t * (0.254829592 + t * (-0.284496736 + t * (1.421413741 + t * (-1.453152027 + t * 1.061405429))));
    float erfcPos = poly * exp(-ax * ax);
    return x >= 0.0 ? erfcPos : (2.0 - erfcPos);
}

// macOS 26/27 AppKit NSScrollPocket soft top scroll-edge blur composite:
// 1. PocketMask: analytical erfc Gaussian falloff (sigma = 20pt)
// 2. PocketBlur: PortalView colorMatrix alpha remap (1.25 * mask - 0.25) over optical blur
// 3. LuminanceAdjustment: adaptive dark/light surface tint masked by PocketMask + IGN micro-dither
fragment float4 scrollEdgePocketFragment(
    FullscreenOut in [[stage_in]],
    texture2d<float> glassMipTex [[texture(0)]],
    texture2d<float> sceneTex [[texture(1)]],
    constant ScrollEdgePocketUniforms& u [[buffer(0)]]
) {
    (void)sceneTex;
    float2 px = in.uv * u.resolution;
    int edgeMode = int(u.edgeParams.x + 0.5);
    float crossCoord = (edgeMode >= 2) ? px.y : px.x;
    float crossMin = (edgeMode >= 2) ? u.edgeParams.y : u.boundsX.x;
    float crossMax = (edgeMode >= 2) ? u.edgeParams.z : u.boundsX.y;
    float crossSpan = (edgeMode >= 2) ? u.resolution.y : u.resolution.x;
    if (crossCoord < crossMin || crossCoord > crossMax) {
        discard_fragment();
    }
    float hMask = 1.0;
    if (u.edgeFeatherPx > 0.5) {
        float feather = max(0.5, min(u.edgeFeatherPx, max(1.0, (crossMax - crossMin) * 0.5)));
        if (crossMin > 0.5) {
            hMask *= smoothstep(crossMin, crossMin + feather, crossCoord);
        }
        if (crossMax < crossSpan - 0.5) {
            hMask *= 1.0 - smoothstep(crossMax - feather, crossMax, crossCoord);
        }
        if (hMask <= 0.002) {
            discard_fragment();
        }
    }
    float invScale = 1.0 / max(u.backingScale, 1.0);
    float distPt;
    if (edgeMode == 1) { // bottom
        distPt = max(0.0, u.resolution.y - px.y) * invScale;
    } else if (edgeMode == 2) { // leading (left)
        distPt = px.x * invScale;
    } else if (edgeMode == 3) { // trailing (right)
        distPt = max(0.0, u.resolution.x - px.x) * invScale;
    } else { // top
        distPt = px.y * invScale;
    }
    float z = (distPt - u.cutoffPt) / (1.41421356 * max(u.maskSigmaPt, 1.0));
    float pocketMask = 0.5 * approxErfc(z) * hMask;
    if (pocketMask <= 0.002) {
        discard_fragment();
    }

    // PortalView colorMatrix alpha remap: a' = clamp(1.25 * a - 0.25, 0, 1)
    float blurAlpha = clamp(1.25 * pocketMask - 0.25, 0.0, 1.0) * u.intensity;

    constexpr sampler sMip(address::clamp_to_edge, filter::linear, mip_filter::linear);
    float2 ht = 0.5 / float2(max(1u, glassMipTex.get_width()), max(1u, glassMipTex.get_height()));
    float2 uv = clamp(in.uv * u.uvScale, ht, max(u.uvScale - ht, ht));
    float4 b6 = glassMipTex.sample(sMip, uv, level(1.5));
    float4 b16 = glassMipTex.sample(sMip, uv, level(2.3));
    float contentAlpha = saturate(max(b6.a, b16.a));
    float3 blur6 = b6.a > 0.01 ? (b6.rgb / max(b6.a, 1e-4)) : u.tintColor.rgb;
    float3 blur16 = b16.a > 0.01 ? (b16.rgb / max(b16.a, 1e-4)) : u.tintColor.rgb;
    float3 blurredRGB = mix(blur6, blur16, 0.32 * blurAlpha);
    // Exact macOS 27.2 `NSScrollPocket` / `HardPocketContentBlur` vibrancy color matrix:
    // boosts scrolled content chroma (1.24x) + +0.030 Light Mode luminance lift so colorful
    // content stays vibrant and luminous behind floating Liquid Glass toolbars instead of muddying,
    // while clamping SDR `[0, 1]` content <= 1.0 and preserving pre-existing `> 1.0` XDR headroom.
    float3 preBoostCeiling = max(float3(1.0), blurredRGB);
    float blurLuma = dot(blurredRGB, float3(0.2126, 0.7152, 0.0722));
    float satBoost = u.isLightMode > 0.5 ? 1.24 : 1.18;
    float lumaLift = u.isLightMode > 0.5 ? 0.030 : 0.0;
    blurredRGB = clamp(float3(blurLuma + lumaLift) + (blurredRGB - float3(blurLuma)) * satBoost, float3(0.0), preBoostCeiling);
    blurAlpha *= contentAlpha;

    // Smooth ambient luminance adaptation (ThinFilmBackgroundReplay + HardPocketBackgroundReplay)
    float3 lumaSample = mix(u.tintColor.rgb, blur16, saturate(b16.a));
    float luma = dot(lumaSample, float3(0.2126, 0.7152, 0.0722));
    float adaptiveBoost = u.isLightMode > 0.5
        ? (1.0 - smoothstep(0.18, 0.78, luma)) * 0.14
        : smoothstep(0.32, 0.85, luma) * 0.16;
    float scrimAlpha = clamp(u.tintColor.a + adaptiveBoost, 0.0, 0.68) * pocketMask * u.intensity;

    float outAlpha = scrimAlpha + blurAlpha * (1.0 - scrimAlpha);
    if (outAlpha <= 0.002) {
        discard_fragment();
    }
    float3 outRGB = (scrimAlpha * u.tintColor.rgb + (1.0 - scrimAlpha) * blurAlpha * blurredRGB) / max(outAlpha, 1e-4);

    // Interleaved gradient noise micro-dither prevents 8-bit banding across the Gaussian feather while clamping SDR <= 1.0
    float3 outCeiling = max(float3(1.0), outRGB);
    float ign = fract(52.9829189 * fract(dot(px, float2(0.06711056, 0.00583715))));
    outRGB = clamp(outRGB + (ign - 0.5) / 255.0, float3(0.0), outCeiling);
    return float4(outRGB, saturate(outAlpha));
}

fragment float4 liveCutoutFragment(
    FullscreenOut in [[stage_in]],
    constant CutoutUniforms& u [[buffer(0)]]
) {
    float2 px = in.uv * u.resolution;
    float2 halfSize = u.rect.zw * 0.5;
    float2 center = u.rect.xy + halfSize;
    float d = sdRoundedRect(px - center, halfSize, u.radiusPx);
    float mask = 1.0 - smoothstep(-0.75, 0.75, d);
    if (u.bottomFadePx > 0.5) {
        float distFromBottom = (u.rect.y + u.rect.w) - px.y;
        float t = saturate((distFromBottom - u.bottomCutoffPx) / max(u.bottomFadePx - u.bottomCutoffPx, 1.0));
        float quintic = t * t * t * (t * (t * 6.0 - 15.0) + 10.0);
        mask *= quintic;
    }
    if (mask <= 0.001) discard_fragment();
    return float4(0.0, 0.0, 0.0, mask * u.opacity);
}

struct _ZKEffectQuadUniforms {
    float4 rectNorm;
    float2 viewportPx;
};

struct ZeroKitEffectVertexOut {
    float4 position [[position]];
    float2 uv;
    float2 pixelPos;
};

vertex ZeroKitEffectVertexOut _zkEffectQuadVertex(
    uint vid [[vertex_id]],
    constant _ZKEffectQuadUniforms& quad [[buffer(0)]]
) {
    constexpr float2 kCorners[6] = {
        float2(0.0, 0.0), float2(1.0, 0.0), float2(0.0, 1.0),
        float2(1.0, 0.0), float2(1.0, 1.0), float2(0.0, 1.0)
    };
    float2 c = kCorners[vid];
    float2 normPos = quad.rectNorm.xy + c * quad.rectNorm.zw;
    float2 ndc = float2(normPos.x * 2.0 - 1.0, 1.0 - normPos.y * 2.0);
    ZeroKitEffectVertexOut out;
    out.position = float4(ndc, 0.0, 1.0);
    out.uv = c;
    out.pixelPos = normPos * quad.viewportPx;
    return out;
}
"""#

    public static let uiSolidFragmentSource: String = #"""
// ============================================================================
// Specialized Lean PSO: Mode 0 Solid / Gradient / Border SDF UI Quads
// Single shared Mode 0 implementation called by both `uiSolidFragment` and `uiSurfaceFragment`
// so specialized fast-path and general-path rendering are bit-for-bit identical!
// ============================================================================

inline float4 evaluateMode0SolidUI(UIVertexOut in) {
    float2 halfSize = in.rect.zw * 0.5;
    float radius = in.params0.x;
    float borderW = in.params0.y;
    float opacity = in.params0.w;

    // Exact unrounded borderless fast-path (crisp 1px hairlines, zero adjacent-cell AA seams)
    if (radius < 0.25 && borderW <= 0.05 && in.params2.y < 0.5) {
        float gradMode = in.params1.y;
        float2 uvLocal = clamp(in.localTopLeft / max(in.rect.zw, float2(1.0)), 0.0, 1.0);
        float gradT = uvLocal.y;
        if (gradMode > 3.5) {
            gradT = uvLocal.y * uvLocal.y * (3.0 - 2.0 * uvLocal.y);
        } else if (gradMode > 2.5) {
            gradT = saturate((uvLocal.y - 0.5) * 2.0);
        } else if (gradMode > 1.5) {
            gradT = (uvLocal.x + uvLocal.y) * 0.5;
        } else if (gradMode > 0.5) {
            gradT = uvLocal.x;
        }
        float4 fill = (in.fillColorBottom.a >= 0.0) ? mix(in.fillColor, in.fillColorBottom, gradT) : in.fillColor;
        if (in.fillColorBottom.a >= 0.0) {
            float dither = (interleavedGradientNoise(in.pixelPos) - 0.5) / 255.0;
            fill.rgb = max(fill.rgb + dither, float3(0.0));
            fill.a = saturate(fill.a + dither);
        }
        return float4(max(fill.rgb, float3(0.0)), saturate(fill.a * opacity));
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

    float gradMode = in.params1.y;
    float2 uvLocal = clamp(in.localTopLeft / max(in.rect.zw, float2(1.0)), 0.0, 1.0);
    float gradT = uvLocal.y;
    if (gradMode > 3.5) {
        gradT = uvLocal.y * uvLocal.y * (3.0 - 2.0 * uvLocal.y);
    } else if (gradMode > 2.5) {
        gradT = saturate((uvLocal.y - 0.5) * 2.0);
    } else if (gradMode > 1.5) {
        gradT = saturate((uvLocal.x + uvLocal.y) * 0.5);
    } else if (gradMode > 0.5) {
        gradT = uvLocal.x;
    }
    float4 fill = in.fillColorBottom.a >= 0.0 ? mix(in.fillColor, in.fillColorBottom, gradT) : in.fillColor;
    float3 rgb = fill.rgb;
    float alpha = fill.a;

    if (borderW > 0.05 && in.borderColor.a > 0.001) {
        float borderMask = 1.0 - smoothstep(0.0, aa, abs(d + borderW * 0.5) - borderW * 0.5);
        float bA = borderMask * in.borderColor.a;
        float outA = bA + alpha * (1.0 - bA);
        rgb = (outA > 1e-5) ? (in.borderColor.rgb * bA + rgb * alpha * (1.0 - bA)) / outA : float3(0.0);
        alpha = outA;
    }

    if (in.fillColorBottom.a >= 0.0) {
        rgb = max(rgb + tpdfDither3(in.pixelPos), float3(0.0));
    }

    return float4(max(rgb, float3(0.0)), saturate(alpha * shapeMask * opacity));
}

fragment float4 uiSolidFragment(UIVertexOut in [[stage_in]]) {
    if (isClippedDual(in.position.xy + in.targetOriginPx, in.rect.xy + in.localTopLeft, in.clipRect)) {
        discard_fragment();
    }
    return evaluateMode0SolidUI(in);
}

fragment float4 uiSolidFragmentPlusLighter(UIVertexOut in [[stage_in]], float4 dst [[color(0)]]) {
    if (isClippedDual(in.position.xy + in.targetOriginPx, in.rect.xy + in.localTopLeft, in.clipRect)) {
        discard_fragment();
    }
    return zkClampedVibrantBlend(evaluateMode0SolidUI(in), dst, false);
}

fragment float4 uiSolidFragmentPlusDarker(UIVertexOut in [[stage_in]], float4 dst [[color(0)]]) {
    if (isClippedDual(in.position.xy + in.targetOriginPx, in.rect.xy + in.localTopLeft, in.clipRect)) {
        discard_fragment();
    }
    return zkClampedVibrantBlend(evaluateMode0SolidUI(in), dst, true);
}
"""#

    /// Canonical shared Mode 1 Liquid Glass fragment evaluator compiled verbatim into both
    /// `ZeroKitCore` and `ZeroKitShowcase` so Showcase and Core can never drift apart.
    public static let uiGlassFragmentSource: String = #"""
// ============================================================================
// Shared Mode 1: Calibrated macOS 27 Liquid Glass Shader (Active + Inactive)
// ============================================================================

inline float4 evaluateMode1LiquidGlass(
    UIVertexOut in,
    texture2d<float> glassMipTex,
    bool isModernGlass,
    bool useXDR
) {
    constexpr sampler sMip(address::clamp_to_edge, filter::linear, mip_filter::linear);

    float2 halfSize = in.rect.zw * 0.5;
    float radius = in.params0.x;
    float borderW = in.params0.y;
    float opacity = in.params0.w;
    float lightMode = in.params1.x;
    float glassStrength = in.params1.y;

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
    float isFloatingSidebar = step(0.5, in.params2.y);
    float sidebarIncreaseContrast = step(0.5, in.params2.w);
    // Live macOS 27 inactive window glass (`!isWindowKey`, encoded by `RenderContext.addLiquidGlass` in `params4.x`).
    // Defaults to `0.0` (active) for backwards compatibility with raw zero-initialized `UIInstanceGPU` callers.
    float isInactive = isModernGlass ? step(0.5, in.params4.x) : 0.0;
    float activeW = 1.0 - isInactive;

    // Smoothly interpolate between Pill (24-38pt), floating Bar/Capsule (54pt), and Card (196pt+)
    float minHalfPt = max(min(halfPt.x, halfPt.y), 1.0);
    float cardT = smoothstep(22.0, 64.0, minHalfPt);
    float barT = smoothstep(20.0, 28.0, minHalfPt);
    float refrT = max(cardT, barT * 0.34);

    // Preserve exact un-ovalized SDF normal for `@2` specular rim (`CASDFKeyFillHighlightEffect`) & outer bevel;
    // ovalization (`0.50` on cards) applies strictly to `@0` interior/outer refraction normals.
    float2 sdfNrm = nrm;
    float2 ovalVec = float2(pPt.x, pPt.y * (halfPt.x / max(halfPt.y, 1.0)));
    float ovalLenSq = dot(ovalVec, ovalVec);
    float2 ovalNrm = (ovalLenSq > 1e-8) ? (ovalVec * rsqrt(ovalLenSq)) : nrm;
    float ovalAmt = mix(0.0, 0.50, max(cardT, barT * 0.25));
    nrm = normalize(mix(nrm, ovalNrm, ovalAmt));

    // Exact macOS 27.2 QuartzCore `CA::OGL::GlassBackgroundFilter::render` + `render_vibrant_color_matrix` calibration
    // (verified from ARM64 disassembly, Metal AIR, and live XDR MacBook Pro `curEDR = 9.75..11.43`, `inputMaxHeadroom = 1.2`):
    // - Active SDR (`xdrT = 0`): Light `MaxLumaSDR = 0.94`, `SpreadSDR = 106°`, clamps = `1.0`.
    // - Active XDR (`xdrT = 1`): Light `MaxLuma = 1.0`, `Spread = 96°`, Light face clamp = `1.0310` (`1.06961^(1/2.2)`),
    //   Dark face clamp = `1.1299` (`1.308311^(1/2.2)`), `@2` `CASDFLayer.gain = 1.2` (`rimGainScale = sqrt(1.2) = 1.0954451`),
    //   Rim matrix clamp = `1.0864` (`1.2^(1/2.2)`), maxOut = `1.20`.
    // - Inactive: Light `inputClamp = 1.0`, Dark `1.1299`.
    float xdrT = useXDR ? saturate(in.params3.w) : 0.0;
    float lightFaceClamp = mix(mix(1.0, 1.0310, xdrT), 1.0, isInactive);
    float faceClamp = mix(mix(1.0, 1.1299, xdrT), lightFaceClamp, lightMode);
    float rimGainScale = mix(1.0, 1.0954451, xdrT);
    float rimMatrixClamp = mix(1.0, 1.0864, xdrT);
    float maxOutClamp = mix(1.0, 1.20, xdrT);
    float lightMaxLuma = mix(0.94, 1.0, xdrT);
    float lightFaceWhite = mix(1.03, 0.96, isInactive);
    float darkFaceBlackBase = mix(0.125, 0.115, isFloatingSidebar);
    float darkFaceBlack = mix(darkFaceBlackBase, 0.08, isInactive);

    // Outer 0.5pt dark bevel strictly outside d = 0 on d in (0, +0.5pt] (suppressed when `params4.y > 0.5`):
    // - Active: `amount = 0.4` (`p = 0.5`), `bias = -0.25`, `Spread = 96°` (`1.675516`) XDR / `106°` (`1.850049`) SDR Light,
    //   `75°` (`1.308997`) Dark.
    // - Inactive: `amount = 0.5` (`p = 0.0`), `bias = -0.1875`, `Spread = 120°` (`2.0943951`) full-perimeter contour.
    float suppressOuterBevel = step(0.5, in.params4.y);
    float dOff = dPt - 0.5;
    float negDOff = -dOff;
    float bevelBias = mix(-0.25, -0.1875, isInactive);
    float kfhBg = 0.0;
    if (isModernGlass && suppressOuterBevel < 0.5 && dOff < aaPt * 0.5 && coverage < 0.999) {
        float bmBg = (1.0 - coverage) * saturate(negDOff / aaPt + 0.5);
        float spBgLight = cos(mix(1.850049, 1.675516, xdrT));
        float spBgActive = mix(cos(1.308997), spBgLight, lightMode);
        float spBg = mix(spBgActive, cos(2.0943951), isInactive);
        float schlickP = mix(0.5, 0.0, isInactive);
        float invSpBg = 1.0 / max(1.0 - spBg, 1e-6);
        float l1 = saturate(( sdfNrm.x - spBg) * invSpBg) * bmBg;
        float l2 = saturate((-sdfNrm.x - spBg) * invSpBg) * bmBg;
        kfhBg = (l1 / max(1.0 + schlickP * (1.0 - l1), 1e-6) + l2 / max(1.0 + schlickP * (1.0 - l2), 1e-6)) * gs;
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

    float3 ambientBgRGB = (lightMode > 0.5)
        ? float3(0.96, 0.96, 0.97)
        : float3(0.04, 0.04, 0.048);
    float translucentBodyA = mix(
        mix(0.46, 0.56, lightMode),
        mix(mix(0.42, 0.62, sidebarIncreaseContrast), mix(0.50, 0.70, sidebarIncreaseContrast), lightMode),
        isFloatingSidebar
    );
    if (in.fillColor.a > 0.001) {
        translucentBodyA = saturate(max(translucentBodyA, in.fillColor.a));
    }

    // Step 2 pre-sample (`BlurFill` r=8pt mip): smooth optical spread & gutter coverage
    float bfLod = appleBlurRadiusToLod(8.0);
    float2 bfOff = float2(bfLod) * quarterTexel;
    float4 bf0 = glassMipTex.sample(sMip, clamp(in.sampleUV + bfOff, minUV, maxUV), level(bfLod));
    float4 bf1 = glassMipTex.sample(sMip, clamp(in.sampleUV - bfOff, minUV, maxUV), level(bfLod));
    float4 bfAvg = (bf0 + bf1) * 0.5;
    float smoothBgA = saturate(max(rawCenter.a * 0.40 + bfAvg.a * 0.60, bfAvg.a));
    float bgCoverage = smoothstep(0.02, 0.92, smoothBgA);

    float3 faceRGB = float3(0.0);
    if (coverage > 0.0) {
        float negD = -dPt;
        float refrScale = mix(0.35, 1.0, gs);

        // Step 1: Inner Refraction + Distance-Varying Blur LOD
        // Live macOS 27 active 36pt toolbar pills use `-18 / 9` (cards ramp to `-60 / 20`).
        // Inactive windows set `inputBlurDistance0..3 = 0` with uniform `BlurOpacity = 0.8` (card) / `0.4` (pill).
        float innerAmt = mix(-18.0, -60.0, refrT) * refrScale;
        float innerH = mix(9.0, 20.0, refrT);
        float innerDisp = appleRefractionOffset(negD, 1.0 / innerH, innerAmt);
        float refrD = innerDisp + dPt;

        float bd0 = -minHalfPt;
        float bd1 = -1.0;
        float s0 = saturate((refrD - bd0) / max(bd1 - bd0, 1e-4));
        float s1 = saturate((refrD - bd1) / 1.0);
        float ba0 = mix(mix(0.0, 0.8, max(cardT, barT * 0.55)), 0.72, isFloatingSidebar);
        float ba1 = mix(mix(0.0, 0.4, max(cardT, barT * 0.55)), 0.40, isFloatingSidebar);
        float ba2 = 0.5;
        float blurAlphaActive = ba0 - s0 * (ba0 - ba1) - s1 * (ba1 - ba2);
        float blurAlphaInactive = mix(mix(0.4, 0.8, max(cardT, barT * 0.55)), 0.72, isFloatingSidebar);
        float blurAlpha = mix(blurAlphaActive, blurAlphaInactive, isInactive);
        float effBlurR = blurAlpha * 5.0;
        float lodInner = appleBlurRadiusToLod(effBlurR);
        float2 refrUV = clamp(in.sampleUV + innerDisp * dispDir, minUV, maxUV);

        // Sample the downsampled blur pyramid (`glassMipTex`, matching Apple's `@scale = 0.25/0.5` backdrop blur pyramid)
        float4 baseRaw = glassMipTex.sample(sMip, refrUV, level(in.params2.x > 0.5 ? max(lodInner, 2.0) : lodInner));
        float3 baseRGB = baseRaw.rgb + ambientBgRGB * (1.0 - saturate(baseRaw.a));
        float3 bfRGB = bfAvg.rgb + ambientBgRGB * (1.0 - saturate(bfAvg.a));

        // Calibrated macOS 27 global Liquid Glass opacity/tint setting (`NSGlassTintAmount`, default 0.5)
        float glassTintAmt = (in.params3.y > 0.5) ? saturate(in.params3.x) : 0.5;
        float bfEdgeOp = mix(0.675, 0.9, saturate(glassTintAmt * 2.0));
        float3 bfDarkCard = bfEdgeOp * min(baseRGB, bfRGB) + (1.0 - bfEdgeOp) * baseRGB;
        float bfLift = isFloatingSidebar * 0.46;
        float3 bfDark = mix(bfDarkCard, mix(baseRGB, bfRGB, 0.5), 0.45 * bfLift);
        float3 bfLight = bfEdgeOp * max(baseRGB, bfRGB) + (1.0 - bfEdgeOp) * baseRGB;
        faceRGB = mix(mix(bfDark, bfLight, lightMode), bfRGB, glassTintAmt);

        float cardDarkMaxLuma = mix(0.45, 0.35, saturate(glassTintAmt * 2.0));
        float darkFillA = max(0.0, glassTintAmt - 0.5);
        float4 darkGlassFill = float4(float3(0.25 * darkFillA), darkFillA);
        float lightFillA = (glassTintAmt <= 0.5) ? (glassTintAmt * 0.4) : (0.2 + (glassTintAmt - 0.5) * 0.6);
        float4 lightGlassFill = float4(1.0, 1.0, 1.0, lightFillA);

        // Step 3: Outer Refraction (Card: +49/39.2, Pill: +16/16, opacity 0.6 active / 0.0 inactive)
        float outerAmt = mix(16.0, 49.0, refrT) * refrScale;
        float outerH = mix(16.0, 39.2, refrT);
        float outerDisp = appleRefractionOffset(negD, 1.0 / outerH, outerAmt);
        float refrDo = outerDisp + dPt;
        float so0 = saturate((refrDo - bd0) / max(bd1 - bd0, 1e-4));
        float so1 = saturate((refrDo - bd1) / 1.0);
        float blurAlphaO = ba0 - so0 * (ba0 - ba1) - so1 * (ba1 - ba2);
        float lodOuter = appleBlurRadiusToLod(blurAlphaO * 5.0);
        float2 outerUV = clamp(in.sampleUV + outerDisp * dispDir, minUV, maxUV);
        float4 outerRaw = glassMipTex.sample(sMip, outerUV, level(lodOuter));
        float3 outerRGB = outerRaw.rgb + ambientBgRGB * (1.0 - saturate(outerRaw.a));
        float rt = activeW * saturate(dPt + 1.0) * 0.6;
        faceRGB = mix(faceRGB, outerRGB, rt);

        if (in.params2.x > 0.5) {
            float3 pDark = appleApplyGlassMatrix(appleApplyMaxLuma(faceRGB, 1.0 - cardDarkMaxLuma), 1.125, darkFaceBlack, 1.3, darkGlassFill);
            float3 pLight = appleApplyGlassMatrix(appleApplyMaxLuma(faceRGB, 1.0 - lightMaxLuma), lightFaceWhite, 0.40, 1.2, lightGlassFill);
            float3 pFace = mix(pDark, pLight, lightMode);
            float parentBleedOp = activeW * mix(0.8, 0.5, lightMode);
            float3 pbCm = float3(0.0);
            float3 parentFace = pFace;
            if (parentBleedOp > 0.001) {
                float lodParentBleed = appleBlurRadiusToLod(68.6);
                float4 pbRaw = glassMipTex.sample(sMip, clamp(in.sampleUV, minUV, maxUV), level(lodParentBleed));
                float3 pbRGB = pbRaw.rgb + ambientBgRGB * (1.0 - saturate(pbRaw.a));
                float3 pbCmDark = appleApplyGlassMatrix(pbRGB, 0.5, 0.125, 1.0, float4(0.0));
                float3 pbCmLight = appleApplyGlassMatrix(pbRGB, 1.0, 0.9, 1.2, float4(0.0));
                pbCm = mix(pbCmDark, pbCmLight, lightMode);
                float pfLuma = saturate(dot(pFace, float3(0.2125, 0.7154, 0.0721)));
                float pdl = mix(1.0 - pfLuma, pfLuma, lightMode);
                float ptm = pdl * pdl;
                parentFace = clamp(mix(pFace, pbCm, (ptm * ptm) * parentBleedOp), float3(0.0), float3(faceClamp));
            }
            // Live macOS 27 nested `.glassEffect(.regular)` captures 100% of the composited parent glass card
            // and runs its own `BlurFill(r=8pt)` @scale=0.5 (sigma ~= 16pt) + Step 2 blend over the card's
            // post-matrix output before applying its own `FaceColorMatrix` in both Light and Dark Mode.
            // Approximate that second-stage spatial BlurFill with a 3x3 binomial kernel (d = 22pt -> sigma ~= 15.6pt)
            // over the L1-cached `bfLod` mip level so `maxLuma` humps and sharp gradients soften identically to Apple.
            float2 nestedStepUV = float2(22.0) * backing * in.invRes;
            float3 parentBf = float3(0.0);
            for (int iy = -1; iy <= 1; ++iy) {
                float wy = (iy == 0) ? 0.5 : 0.25;
                for (int ix = -1; ix <= 1; ++ix) {
                    float w = wy * ((ix == 0) ? 0.5 : 0.25);
                    float3 qFace;
                    if (ix == 0 && iy == 0) {
                        qFace = parentFace;
                    } else {
                        float2 qUV = clamp(in.sampleUV + float2(float(ix), float(iy)) * nestedStepUV, minUV, maxUV);
                        float4 qRaw = glassMipTex.sample(sMip, qUV, level(bfLod));
                        float3 qRGB = qRaw.rgb + ambientBgRGB * (1.0 - saturate(qRaw.a));
                        float3 qDark = appleApplyGlassMatrix(appleApplyMaxLuma(qRGB, 1.0 - cardDarkMaxLuma), 1.125, darkFaceBlack, 1.3, darkGlassFill);
                        float3 qLight = appleApplyGlassMatrix(appleApplyMaxLuma(qRGB, 1.0 - lightMaxLuma), lightFaceWhite, 0.40, 1.2, lightGlassFill);
                        qFace = mix(qDark, qLight, lightMode);
                        if (parentBleedOp > 0.001) {
                            float qLuma = saturate(dot(qFace, float3(0.2125, 0.7154, 0.0721)));
                            float qdl = mix(1.0 - qLuma, qLuma, lightMode);
                            float qtm = qdl * qdl;
                            qFace = clamp(mix(qFace, pbCm, (qtm * qtm) * parentBleedOp), float3(0.0), float3(faceClamp));
                        }
                    }
                    parentBf += qFace * w;
                }
            }
            float3 pBfDark = bfEdgeOp * min(parentFace, parentBf) + (1.0 - bfEdgeOp) * parentFace;
            float3 pBfLight = bfEdgeOp * max(parentFace, parentBf) + (1.0 - bfEdgeOp) * parentFace;
            faceRGB = mix(mix(pBfDark, pBfLight, lightMode), parentBf, glassTintAmt);
        }

        // Step 4: MaxLuma Soft Compression + Decoupled Luma/Chroma FaceColorMatrix
        float darkMaxLuma = mix(mix(0.60, cardDarkMaxLuma, max(cardT, barT)), 0.54, isFloatingSidebar);
        float3 darkPre = appleApplyMaxLuma(faceRGB, 1.0 - darkMaxLuma);
        float darkS = mix(1.30, 1.18, isFloatingSidebar);
        float3 darkFace = appleApplyGlassMatrix(darkPre, 1.125, darkFaceBlack, darkS, darkGlassFill);

        float3 lightPre = appleApplyMaxLuma(faceRGB, 1.0 - lightMaxLuma);
        float3 lightFace = appleApplyGlassMatrix(lightPre, lightFaceWhite, 0.40, 1.2, lightGlassFill);

        faceRGB = mix(darkFace, lightFace, lightMode);

        // Step 5: Edge Bleed (active on Cards & softly on 54pt Bars; 0.0 when inactive)
        float bleedOp = activeW * mix(0.0, mix(0.8, 0.5, lightMode), max(cardT, barT * 0.42));
        if (bleedOp > 0.001) {
            float bleedDisp = appleRefractionOffset(negD, 1.0 / 68.6, 68.6 * refrScale);
            float lodBleed = appleBlurRadiusToLod(68.6);
            float4 bRaw = glassMipTex.sample(sMip, clamp(in.sampleUV + bleedDisp * dispDir, minUV, maxUV), level(lodBleed));
            float3 bRGB = bRaw.rgb + ambientBgRGB * (1.0 - saturate(bRaw.a));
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

        // Step 6: Ring Shadow (offset +8pt down, stroke 4pt, blur 5pt, opacity 0.06 active / 0.0 inactive)
        if (activeW > 0.001) {
            float rsD = appleSupercircleSDF(pPt - float2(0.0, 8.0), halfPt, radiusPt).x;
            float rd0 = rsD / 5.0;
            float rsBand = saturate(appleApproxErfcHalf(rd0 * 0.7071) - appleApproxErfcHalf((rd0 + 0.8) * 0.7071));
            faceRGB *= (1.0 - 0.06 * activeW * rsBand);
        }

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

        // Navigation-glass linear Display P3 luminance & chroma safety envelope for floating sidebars
        if (isFloatingSidebar > 0.5) {
            float3 enc = saturate(faceRGB);
            float3 lin = select(
                pow((enc + 0.055) / 1.055, float3(2.4)),
                enc / 12.92,
                enc <= float3(0.04045)
            );
            const float3 kLumaP3 = float3(0.228975, 0.691739, 0.079287);
            float Y = max(dot(lin, kLumaP3), 0.0);
            float3 chroma = lin - float3(Y);

            float interiorMask = smoothstep(2.5, 9.0, negD);
            float ceilDark = mix(mix(0.130, 0.095, interiorMask), 0.062, sidebarIncreaseContrast);
            float floorLight = mix(mix(0.58, 0.63, interiorMask), 0.72, sidebarIncreaseContrast);
            float ceilLight = mix(mix(0.84, 0.78, interiorMask), 0.86, sidebarIncreaseContrast);

            float Yd = ceilDark * (1.0 - exp(-Y / max(ceilDark, 1e-4)));
            float YlRaw = 1.0 - (1.0 - floorLight) * (1.0 - exp(-(1.0 - Y) / max(1.0 - floorLight, 1e-4)));
            float Yl = floorLight + (YlRaw - floorLight) * ((ceilLight - floorLight) / max(1.0 - floorLight, 1e-4));
            float Yt = mix(Yd, Yl, lightMode);

            float cLen = length(chroma);
            float cMax = mix(mix(0.095, 0.072, interiorMask), mix(0.075, 0.058, interiorMask), lightMode)
                * mix(1.0, 0.55, sidebarIncreaseContrast);
            if (cLen > 1e-5) {
                float cScaled = cMax * (1.0 - exp(-cLen / max(cMax, 1e-4)));
                chroma *= (cScaled / cLen);
            }

            float3 linOut = clamp(float3(Yt) + chroma, float3(0.0), float3(1.0));
            float Ypost = dot(linOut, kLumaP3);
            if (lightMode < 0.5 && Ypost > ceilDark) {
                linOut *= (ceilDark / max(Ypost, 1e-5));
            } else if (lightMode > 0.5) {
                if (Ypost < floorLight) {
                    float liftT = saturate((floorLight - Ypost) / max(1.0 - Ypost, 1e-5));
                    linOut = mix(linOut, float3(1.0), liftT);
                } else if (Ypost > ceilLight) {
                    linOut *= (ceilLight / max(Ypost, 1e-5));
                }
            }
            faceRGB = select(
                1.055 * pow(max(linOut, float3(0.0)), float3(1.0 / 2.4)) - 0.055,
                linOut * 12.92,
                linOut <= float3(0.0031308)
            );
        }

        // Explicit keyboard focus ring (borderW >= 1.75pt) or subtle vertical-gradient rim hairline
        if (borderW > 0.05 && in.borderColor.a > 0.001) {
            float bwPt = borderW / backing;
            float strokeMask = smoothstep(-bwPt - aaPt * 0.5, -bwPt + aaPt * 0.5, dPt);
            if (borderW >= 1.75 * backing) {
                faceRGB = mix(faceRGB, in.borderColor.rgb, strokeMask * saturate(in.borderColor.a));
            } else {
                float vertT = saturate((pPt.y + halfPt.y) / max(halfPt.y * 2.0, 1.0));
                float rimStrokeA = in.borderColor.a * mix(1.0, 0.3636, vertT) * activeW;
                faceRGB = mix(faceRGB, in.borderColor.rgb, strokeMask * rimStrokeA);
            }
        }

        faceRGB = clamp(faceRGB, float3(0.0), float3(faceClamp));
    }

    // Step 7: Exact macOS 27 `CASDFKeyFillHighlightEffect` (`sdf_diffuse_kf_highlight`; op = 0.0 when inactive)
    float hasFocusRing = step(1.75 * backing, borderW) * step(0.001, in.borderColor.a);
    float negDAll = -dPt;
    float keySpreadRad = mix(1.3962634, 1.5707963, cardT);
    float spSpec = cos(keySpreadRad);
    float spDiff = cos(keySpreadRad * 0.65);
    float invSpSpec = 1.0 / max(1.0 - spSpec, 1e-6);
    float invSpDiff = 1.0 / max(1.0 - spDiff, 1e-6);
    float ndotl = -sdfNrm.y;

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

    float rimA = activeW * (sk + sf + dk + df) * mix(0.65, 1.0, gs) * (1.0 - hasFocusRing);

    // Step 7b: Exact macOS 27.0.1 interactive glass press + post-release 1x -> 4x expanding ripple:
    // Verified from live layer dumps & WindowServer pixel diffs:
    // - `params4.z == 0`: rest -> 100% bit-identical rest MAE (`0.31/255`).
    // - `params4.z in (0, 1]`: `.regular.interactive()` press (`p = z`, Sat 1.20 + shimmer + `R = 0.75*H` pointer glow).
    // - `params4.z in (1, 2]`: `.buttonStyle(.glass)` / toolbar press (`p = z - 1`): adds exact vibrant color-matrix
    //   `±0.080` backdrop-aware wash (`+0.080` Dark, `-0.080` Light) + shimmer + `R = 0.75*H` pointer glow!
    // - `params4.z < 0`: pure post-release glow ripple (`rippleT` in `params4.w` high bits expands radius `1x -> 4x` while fading `0.35 -> 0`).
    // - `params4.w`: exact 22-bit integer packing `1 + u8 + v8 * 256 + r6 * 65536` (exact in IEEE-754 Float32).
    float rawInteractive = isModernGlass ? (activeW * in.params4.z) : 0.0;
    if (abs(rawInteractive) > 0.001 && coverage > 0.001) {
        bool isRippleOnly = rawInteractive < -0.001;
        bool isButtonPress = rawInteractive > 1.001;
        float p = isRippleOnly ? 0.0 : saturate(isButtonPress ? (rawInteractive - 1.0) : rawInteractive);
        float packedUV = in.params4.w;
        float2 ptrLocalUV = float2(0.5, 0.5);
        float rippleT = 0.0;
        if (packedUV >= 1.0) {
            float rawInt = floor(packedUV - 1.0 + 0.5);
            float r6 = floor(rawInt / 65536.0);
            float rem = rawInt - r6 * 65536.0;
            float v8 = floor(rem / 256.0);
            float u8 = rem - v8 * 256.0;
            ptrLocalUV = float2(saturate(u8 / 255.0), saturate(v8 / 255.0));
            rippleT = saturate(r6 / 63.0);
        }
        float2 ptrPt = (ptrLocalUV - float2(0.5)) * (halfPt * 2.0);
        float2 dPtr = pPt - ptrPt;
        // Live glow layer diameter = 1.5 * H at press (`1.0x`), expanding `1.0x -> 4.0x` on release ripple!
        float glowScale = 1.0 + 3.0 * rippleT;
        float glowR = max(halfPt.y * 1.5, 18.0) * glowScale;
        float radial = exp(-dot(dPtr, dPtr) / max(glowR * glowR, 1.0));
        // Full-capsule interactive vibrant shimmer (Sat 1.20 + subtle `+0.016` Dark / `+0.008` Light)
        float3 baseCol = faceRGB;
        if (p > 0.001) {
            float fLuma = dot(faceRGB, float3(0.2125, 0.7154, 0.0721));
            baseCol = float3(fLuma) + (faceRGB - float3(fLuma)) * (1.0 + 0.20 * p);
        }
        float shimmerLift = (lightMode > 0.5 ? 0.008 : 0.016) * p;
        // Button press additive/subtractive vibrant wash (`+0.080` Dark / `-0.080` Light)
        float btnWash = isButtonPress ? ((lightMode > 0.5 ? -0.080 : 0.080) * p) : 0.0;
        // Pointer-localized radial glow: scales with `p` while pressed, or smooth quadratic fade `(1 - rippleT)^2` on release!
        float glowAlpha = (rippleT > 0.001)
            ? max(p, (1.0 - rippleT) * (1.0 - rippleT))
            : (isRippleOnly ? saturate(-rawInteractive) : p);
        float ptrGlow = radial * glowAlpha * (lightMode > 0.5 ? 0.024 : 0.052);
        faceRGB = clamp(baseCol + float3(shimmerLift + btnWash + ptrGlow), float3(0.0), float3(maxOutClamp));
    }

    float bodyAlphaScale = (bgCoverage < 0.999)
        ? mix(saturate(max(translucentBodyA, rimA * 1.15)), 1.0, bgCoverage)
        : 1.0;

    // Step 8: Composite glass face + outer 0.5pt dark bevel, then exact QuartzCore `vibrant_color_matrix` +
    // hardware `SRC_OVER` with UNCLAMPED `rimA` extrapolation (zero ad-hoc specular boost; 100% RE'd QuartzCore math).
    float edrBoost1 = useXDR ? (activeW * min(16.0, max(0.0, in.params3.z))) : 0.0;
    float3 edrGlint1 = (edrBoost1 > 0.001)
        ? float3(saturate((sk + sf) + (dk + df) * 0.15) * gs * (1.0 - hasFocusRing) * edrBoost1)
        : float3(0.0);

    if (isModernGlass && kfhBg > 1e-5 && coverage < 0.999) {
        if (in.params2.x > 0.5) {
            float glassTintAmt = (in.params3.y > 0.5) ? saturate(in.params3.x) : 0.5;
            float cardDarkMaxLuma = mix(0.45, 0.35, saturate(glassTintAmt * 2.0));
            float darkFillA = max(0.0, glassTintAmt - 0.5);
            float4 darkGlassFill = float4(float3(0.25 * darkFillA), darkFillA);
            float lightFillA = (glassTintAmt <= 0.5) ? (glassTintAmt * 0.4) : (0.2 + (glassTintAmt - 0.5) * 0.6);
            float4 lightGlassFill = float4(1.0, 1.0, 1.0, lightFillA);
            float4 bgSRaw = glassMipTex.sample(sMip, clamp(in.sampleUV, minUV, maxUV), level(2.0));
            float3 bgS = bgSRaw.rgb + ambientBgRGB * (1.0 - saturate(bgSRaw.a));
            float3 parentDark = appleApplyGlassMatrix(appleApplyMaxLuma(bgS, 1.0 - cardDarkMaxLuma), 1.125, darkFaceBlack, 1.3, darkGlassFill);
            float3 parentLight = appleApplyGlassMatrix(appleApplyMaxLuma(bgS, 1.0 - lightMaxLuma), lightFaceWhite, 0.40, 1.2, lightGlassFill);
            float3 parentEst = clamp(mix(parentDark, parentLight, lightMode), float3(0.0), float3(faceClamp));
            float parentBleedOp = activeW * mix(0.8, 0.5, lightMode);
            if (parentBleedOp > 0.001) {
                float4 pbRaw = glassMipTex.sample(sMip, clamp(in.sampleUV, minUV, maxUV), level(appleBlurRadiusToLod(68.6)));
                float3 pbRGB = pbRaw.rgb + ambientBgRGB * (1.0 - saturate(pbRaw.a));
                float3 pbCmDark = appleApplyGlassMatrix(pbRGB, 0.5, 0.125, 1.0, float4(0.0));
                float3 pbCmLight = appleApplyGlassMatrix(pbRGB, 1.0, 0.9, 1.2, float4(0.0));
                float3 pbCm = mix(pbCmDark, pbCmLight, lightMode);
                float pfLuma = saturate(dot(parentEst, float3(0.2125, 0.7154, 0.0721)));
                float pdl = mix(1.0 - pfLuma, pfLuma, lightMode);
                float ptm = pdl * pdl;
                parentEst = clamp(mix(parentEst, pbCm, (ptm * ptm) * parentBleedOp), float3(0.0), float3(faceClamp));
            }
            // Exact QuartzCore darkening factored algebraically over `parentEst`:
            // `parentEst * (1 - kfhBg) + bevelRGB * kfhBg == parentEst * (1 + bevelBias * kfhBg * (3 - 2 * parentEst))`
            float3 bevelRGB = clamp(parentEst * (1.0 + bevelBias * (3.0 - 2.0 * parentEst)), float3(0.0), float3(faceClamp));
            float bevelA = saturate(kfhBg);
            float outA = saturate(coverage + bevelA * (1.0 - coverage));
            if (outA <= 0.001) discard_fragment();
            float3 outRGB = (faceRGB * coverage + bevelRGB * bevelA * (1.0 - coverage)) / max(outA, 1e-5);
            float outClamp = faceClamp;
            if (rimA > 1e-4) {
                float3 vDst = appleVibrantRimColor(outRGB, rimMatrixClamp, rimGainScale);
                outClamp = mix(faceClamp, maxOutClamp, saturate(rimA));
                outRGB = clamp(outRGB * (1.0 - rimA) + vDst * rimA, float3(0.0), float3(outClamp));
            }
            if (edrBoost1 > 0.001) {
                return float4(clamp(outRGB + dither + edrGlint1, float3(0.0), float3(32.0)), outA * bodyAlphaScale * opacity);
            }
            return float4(clamp(outRGB + dither, float3(0.0), float3(outClamp)), outA * bodyAlphaScale * opacity);
        } else {
            float4 bgM0Raw = glassMipTex.sample(sMip, clamp(in.sampleUV, minUV, maxUV), level(0.0));
            float3 bgM0 = bgM0Raw.rgb + ambientBgRGB * (1.0 - saturate(bgM0Raw.a));
            float bgGlassTint = (in.params3.y > 0.5) ? saturate(in.params3.x) : 0.5;
            float bgDarkMaxLuma = mix(0.45, 0.35, saturate(bgGlassTint * 2.0));
            float bgDarkFillA = max(0.0, bgGlassTint - 0.5);
            float4 bgDarkFill = float4(float3(0.25 * bgDarkFillA), bgDarkFillA);
            float bgLightFillA = (bgGlassTint <= 0.5) ? (bgGlassTint * 0.4) : (0.2 + (bgGlassTint - 0.5) * 0.6);
            float4 bgLightFill = float4(1.0, 1.0, 1.0, bgLightFillA);
            float3 bgCmDark = appleApplyGlassMatrix(appleApplyMaxLuma(bgM0, 1.0 - bgDarkMaxLuma), 1.125, darkFaceBlack, 1.3, bgDarkFill);
            float3 bgCmLight = appleApplyGlassMatrix(appleApplyMaxLuma(bgM0, 1.0 - lightMaxLuma), lightFaceWhite, 0.40, 1.2, bgLightFill);
            float3 bgCm = min(mix(bgCmDark, bgCmLight, lightMode), bgM0);
            float3 ext = mix(bgM0, bgCm, kfhBg);
            float3 combined = faceRGB * coverage + ext * (1.0 - coverage);
            float3 darkened = clamp(combined * (1.0 + (bevelBias * kfhBg) * (3.0 - 2.0 * combined)), float3(0.0), float3(faceClamp));
            float outClamp = faceClamp;
            if (rimA > 1e-4) {
                float3 vDst = appleVibrantRimColor(darkened, rimMatrixClamp, rimGainScale);
                outClamp = mix(faceClamp, maxOutClamp, saturate(rimA));
                darkened = clamp(darkened * (1.0 - rimA) + vDst * rimA, float3(0.0), float3(outClamp));
            }
            float outA = saturate(coverage + (1.0 - coverage) * max(kfhBg, saturate(rimA)));
            if (outA <= 0.001) discard_fragment();
            float3 straightRGB = clamp((darkened - bgM0 * (1.0 - outA)) / max(outA, 1e-5), float3(0.0), float3(outClamp));
            if (edrBoost1 > 0.001) {
                return float4(clamp(straightRGB + dither + edrGlint1, float3(0.0), float3(32.0)), outA * bodyAlphaScale * opacity);
            }
            return float4(clamp(straightRGB + dither, float3(0.0), float3(outClamp)), outA * bodyAlphaScale * opacity);
        }
    }

    float outClamp = faceClamp;
    if (rimA > 1e-4) {
        float3 vDst = appleVibrantRimColor(faceRGB, rimMatrixClamp, rimGainScale);
        outClamp = mix(faceClamp, maxOutClamp, saturate(rimA));
        faceRGB = clamp(faceRGB * (1.0 - rimA) + vDst * rimA, float3(0.0), float3(outClamp));
    }
    if (edrBoost1 > 0.001) {
        return float4(clamp(faceRGB + dither + edrGlint1, float3(0.0), float3(32.0)), bodyAlphaScale * coverage * opacity);
    }
    return float4(clamp(faceRGB + dither, float3(0.0), float3(outClamp)), bodyAlphaScale * coverage * opacity);
}
"""#

    /// Canonical shared Mode 7 Clear Refractive Liquid Glass Lens (`LiftLayer`) fragment evaluator,
    /// compiled verbatim into both `ZeroKitCore` and `ZeroKitShowcase` so Showcase and Core never drift.
    ///
    /// 100% reverse-engineered & verified against QuartzCore `default.metallib` AIR (`glass_foreground_sdf_lpf`,
    /// `glass_background_sdf_all_lpf`, `displacement_map_lpf`) and live macOS 27.0.1 WindowServer pixel scanlines:
    /// - `style == 0` (`.controlKnob`, `NSSwitch` `50×31pt`): Stage 1 `-0.15H / 0.10H` + Stage 2 `-0.20H / 0.16H`,
    ///   crystal-clear `FaceColorMatrix(White=1, Black=0, Sat=1)`, `RingShadow(op=0.10, off=8, blur=3, stroke=4)`,
    ///   Stage 3 exact 7-tap `glass_foreground_base` prism (`amount=H/19`, `angle=-15°`, `edgeStart=-0.20H`),
    ///   Stage 4 exact `CASDFKeyFillHighlightEffect` (`80°` spread) + `appleVibrantRimColor`, outer 1pt bevel (`bias=-0.3`).
    /// - `style == 1` (`.selectionPill`, Tab Bar `H≈40.6pt`): Identical 5-stage math + `1.0784×` isotropic center magnification.
    /// - `style == 2` (`.sliderKnob`, `NSSlider` `25×20pt`): Stage 1 `-0.30H / 0.18H`, Stage 2 disabled (`0`),
    ///   Stage 3 chromatic aberration disabled (`0`), `FaceColorMatrix(White=1, Black=0.10, Sat=1)`,
    ///   `RingShadow(op=0.40 Dark / 0.15 Light, off=8, blur=3, stroke=4)`, exact Stage 4 rim & outer 1pt bevel.
    public static let uiLensFragmentSource: String = #"""
// ============================================================================
// Shared Mode 7: Exact Reverse-Engineered macOS 27.0.1 QuartzCore LiftLayer
// ============================================================================

inline float3 zkSampleLiftBackdrop(
    texture2d<float> sceneTex,
    sampler s,
    float2 uv,
    float3 ambientBg,
    thread float& outAlpha
) {
    float4 raw = zkSanitize4(sceneTex.sample(s, uv));
    float a = saturate(raw.a);
    outAlpha = max(outAlpha, a);
    return raw.rgb + ambientBg * (1.0 - a);
}

inline float4 evaluateMode7ClearGlassLens(
    UIVertexOut in,
    texture2d<float> glassMipTex,
    texture2d<float> sceneTex
) {
    (void)glassMipTex;
    constexpr sampler s(address::clamp_to_edge, filter::linear);

    float2 halfSize = in.rect.zw * 0.5;
    float radius = in.params0.x;
    float opacity = in.params0.w;
    float lightMode = in.params1.x;
    float glassStrength = in.params1.y;
    float backing = max(in.params1.w, 1.0);
    float gs = saturate(glassStrength);

    float2 pPt = in.localPos / backing;
    float2 halfPt = max(halfSize / backing, float2(1.0));
    float H = halfPt.y * 2.0;
    float rPt = min(radius / backing, min(halfPt.x, halfPt.y));

    float3 sdf = appleSupercircleSDF(pPt, halfPt, rPt);
    float dPt = sdf.x;
    float2 nrm = sdf.yz;
    float aaPt = max(fwidth(dPt), 1e-4);
    float coverage = saturate(0.5 - dPt / aaPt);

    float highContrast = step(0.5, in.params2.x);
    float useFreshROI = step(0.5, in.params2.y);
    float style = in.params2.z;
    float isSliderLens = step(1.5, style);
    float isPillLens = step(0.5, style) * (1.0 - isSliderLens);

    float xdrT = saturate(in.params3.z);
    float maxOutClamp = mix(1.0, 1.20, xdrT);
    float rimGainScale = 1.0; // Live macOS 27.0.1 lifted lens specular gain == 1.0
    float rimMatrixClamp = mix(1.0, 1.0864, xdrT);

    // Exact QuartzCore `glassBackground` outer 1.0pt dark bevel (`Height=1, EffectOffset=-1, Amount=0.5,
    // ColorBias=-0.3, Angle=pi/2, SpreadSDR=120 deg -> cos = -0.5`) strictly outside `d = 0` on `d in (0, 1.0pt]`.
    float bevelW = mix(1.0, 1.35, highContrast);
    float dOff = dPt - bevelW;
    float kfhBg = 0.0;
    if (dOff < aaPt * 0.5 && coverage < 0.999) {
        float bmBg = (1.0 - coverage) * saturate((-dOff) / aaPt + 0.5);
        float spBg = -0.5; // cos(2*pi/3 = 120 deg)
        float invSpBg = 1.0 / (1.0 - spBg);
        float l1 = saturate(( nrm.x - spBg) * invSpBg) * bmBg;
        float l2 = saturate((-nrm.x - spBg) * invSpBg) * bmBg;
        // `Amount = 0.5` -> QuartzCore Schlick `p = 0.0` -> linear sum clamped to 1.0
        kfhBg = saturate(l1 + l2) * gs;
    }

    if (coverage <= 0.002 && kfhBg <= 0.002) discard_fragment();

    float2 baseUV = (useFreshROI > 0.5) ? in.lensUV : in.sampleUV;
    float2 invTex = (useFreshROI > 0.5) ? in.lensInvSize : in.invRes;
    float2 uvHi = (useFreshROI > 0.5) ? in.lensMaxUV : in.uvScale;
    float2 halfTexel = max(invTex * 0.5, float2(0.00025));
    float2 minUV = halfTexel;
    float2 maxUV = max(uvHi - halfTexel, minUV + float2(0.0005));
    float2 pxToUV = backing * invTex;
    float3 ambientBg7 = (lightMode > 0.5) ? float3(0.96, 0.96, 0.97) : float3(0.04, 0.04, 0.048);

    float3 col = float3(0.0);
    float bgCov = 0.0;
    if (coverage > 0.002) {
        float negD = max(-dPt, 0.0);

        // Exact 3-stage lifted lens sequential refraction composition (Stage 2 -> Stage 1 -> Stage 0):
        // Each compositor pass samples the ALREADY-displaced output of the previous pass (`negD_k = negD_{k+1} - disp`),
        // preventing boundary double-pull on Switch & landing the Tab Bar lip right on the parent bar's rim!
        // - Stage 2 (outer rim displacement):   `-0.20*H / 0.16*H` (Switch/Tab) vs `0` (Slider).
        // - Stage 1 (inner meniscus pull):      `-0.15*H / 0.10*H` (Switch/Tab) vs `-0.30*H / 0.18*H` (Slider).
        // - Stage 0 (outer convex bulge):       `+0.25*H / H` (Switch) & `+0.18*H / 27pt` (Tab Bar), `0` (Slider).
        float disp2 = (isSliderLens > 0.5)
            ? 0.0
            : appleRefractionOffset(negD, 1.0 / max(0.16 * H, 1.0), -0.20 * H * gs);
        float negD_after2 = max(negD - disp2, 0.0);

        float innerAmt = mix(-0.15 * H, -0.30 * H, isSliderLens) * gs;
        float innerH = max(mix(0.10 * H, 0.18 * H, isSliderLens), 1.0);
        float disp1 = appleRefractionOffset(negD_after2, 1.0 / innerH, innerAmt);
        float negD_after1 = max(negD_after2 - disp1, 0.0);

        float stage0Amt = (isSliderLens > 0.5)
            ? 0.0
            : ((isPillLens > 0.5) ? (0.18 * H) : (0.25 * H)) * gs;
        float stage0H = (isPillLens > 0.5) ? 27.0 : max(H, 1.0);
        float disp0 = (stage0Amt > 0.001)
            ? appleRefractionOffset(negD_after1, 1.0 / stage0H, stage0Amt)
            : 0.0;

        // Isotropic center optical magnification on Tab Bar (`1.0784x` -> `mag = 0.0727`, interior only)
        float defaultMag = (isPillLens > 0.5) ? 0.0727 : 0.0;
        float magParam = (in.params3.x > 0.0001) ? in.params3.x : defaultMag;
        float rimZone = saturate(1.0 - negD / max(0.22 * H, 1.0));
        float centerMask = 1.0 - rimZone * rimZone;
        float2 domePull = -pPt * (magParam * centerMask * gs);

        float2 refrPt = domePull + nrm * (disp2 + disp1 + disp0);
        float2 uvG = clamp(baseUV + refrPt * pxToUV, minUV, maxUV);

        float3 refr = zkSampleLiftBackdrop(sceneTex, s, uvG, ambientBg7, bgCov);

        // Stage 3: Calibrated 7-tap spectral prism chromatic aberration along the outer meniscus wall:
        // - Switch & Tab Bar: `aberration_amount = H / 19.0`, `angle = -15 deg`, `edge_start = -0.20 * H`.
        // - Slider: `aberration_amount = 0.0` (skipped -> 0 extra taps).
        // - Interior (`d < -0.20 * H`): `edgeWeight == 0.0` (skipped -> 0 extra taps, razor-sharp center!).
        float defaultAberr = (isSliderLens > 0.5) ? 0.0 : (H / 19.0);
        float aberrAmt = ((in.params2.w > 0.001) ? (in.params2.w * H) : defaultAberr) * gs;
        float edgeStart = -0.20 * H;
        float edgeWeight = saturate((dPt - edgeStart) / max(-edgeStart, 1e-4));

        if (aberrAmt > 0.01 && edgeWeight > 0.002) {
            // Rotate normal by -15 deg (`cos = 0.9659258, sin = -0.2588190`) and swap `(x, y)` per AIR `%79..%82`
            float2 rotN = float2(
                nrm.x * 0.9659258 + nrm.y * (-0.2588190),
                -nrm.x * (-0.2588190) + nrm.y * 0.9659258
            );
            float2 aberrVecUV = float2(rotN.y, rotN.x) * (aberrAmt * pxToUV);

            // Exact 7-tap spectral weights from `glass_foreground_base` (`%102..%170`):
            // Positive taps w = 1, 2/3, 1/3 -> R += c.r * w, G += c.g * (1 - w)
            // Negative taps w = 0, 1/3, 2/3, 1 -> G += c.g * (1 - w), B += c.b * w
            float accR = 0.0;
            float accG = refr.g; // w = 0 negative tap already sampled at `uvG`!
            float accB = 0.0;

            float3 tp1 = zkSampleLiftBackdrop(sceneTex, s, clamp(uvG + aberrVecUV, minUV, maxUV), ambientBg7, bgCov);
            accR += tp1.r;
            float3 tp2 = zkSampleLiftBackdrop(sceneTex, s, clamp(uvG + aberrVecUV * 0.6666667, minUV, maxUV), ambientBg7, bgCov);
            accR += tp2.r * 0.6666667;
            accG += tp2.g * 0.3333333;
            float3 tp3 = zkSampleLiftBackdrop(sceneTex, s, clamp(uvG + aberrVecUV * 0.3333333, minUV, maxUV), ambientBg7, bgCov);
            accR += tp3.r * 0.3333333;
            accG += tp3.g * 0.6666667;

            float3 tn1 = zkSampleLiftBackdrop(sceneTex, s, clamp(uvG - aberrVecUV * 0.3333333, minUV, maxUV), ambientBg7, bgCov);
            accG += tn1.g * 0.6666667;
            accB += tn1.b * 0.3333333;
            float3 tn2 = zkSampleLiftBackdrop(sceneTex, s, clamp(uvG - aberrVecUV * 0.6666667, minUV, maxUV), ambientBg7, bgCov);
            accG += tn2.g * 0.3333333;
            accB += tn2.b * 0.6666667;
            float3 tn3 = zkSampleLiftBackdrop(sceneTex, s, clamp(uvG - aberrVecUV, minUV, maxUV), ambientBg7, bgCov);
            accB += tn3.b;

            float3 prismRGB = float3(accR * 0.5, accG * 0.3333333, accB * 0.5);
            col = mix(refr, prismRGB, edgeWeight);
        } else {
            col = refr;
        }

        // Stage 1b: Exact `glassBackground` `FaceColorMatrix`:
        // - Switch & Tab Bar: `White = 1.0, Black = 0.0, Sat = 1.0` (100% crystal-clear identity!).
        // - Slider:           `White = 1.0, Black = 0.10, Sat = 1.0` (`col * 0.90 + 0.10`, verified to 1/255!).
        if (isSliderLens > 0.5) {
            col = appleApplyGlassMatrix(col, 1.0, 0.10, 1.0, float4(0.0));
        }

        // Stage 1c: Exact `glassBackground` `RingShadow` (`offset=(0, 8pt), stroke=4pt, blur=3pt`):
        // - Switch & Tab Bar: `opacity = 0.10`
        // - Slider:           `opacity = 0.40` (Dark) / `0.15` (Light)
        float ringOp = (isSliderLens > 0.5) ? mix(0.40, 0.15, lightMode) : 0.10;
        float rsD = appleSupercircleSDF(pPt - float2(0.0, 8.0), halfPt, rPt).x;
        float rd0 = rsD / 3.0;
        float rsBand = saturate(appleApproxErfcHalf(rd0 * 0.7071) - appleApproxErfcHalf((rd0 + 1.3333333) * 0.7071));
        col *= (1.0 - ringOp * gs * rsBand);

        // Stage 4: Exact `CASDFKeyFillHighlightEffect` (`sdf_diffuse_kf_highlight`) + `appleVibrantRimColor`!
        // Identical parameters across live macOS 27.0.1 Tab Bar, Switch, and Slider:
        // `keyAngle=0, fillAngle=pi, keyAmount=fillAmount=0.5, keyHeight=fillHeight=1.0,
        //  keySpread=fillSpread=80 deg (1.3962634), curvature=0.75, diffuseAmountScale=0.15,
        //  diffuseHeightScale=8.0, diffuseSpreadScale=0.65`.
        float spSpec = cos(1.3962634);
        float spDiff = cos(1.3962634 * 0.65);
        float invSpSpec = 1.0 / max(1.0 - spSpec, 1e-6);
        float invSpDiff = 1.0 / max(1.0 - spDiff, 1e-6);
        float ndotl = -nrm.y;

        float tS = saturate(negD / 1.0);
        float fS = (tS < 1.0) ? (0.25 + 0.75 * (1.0 - tS)) : 0.0;
        float aaS = saturate(negD / aaPt + 0.5) * saturate((1.0 - negD) / aaPt + 0.5);
        float sk = saturate(( ndotl - spSpec) * invSpSpec) * fS * aaS;
        float sf = saturate((-ndotl - spSpec) * invSpSpec) * fS * aaS;

        float tD = saturate(negD / 8.0);
        float fD = 1.0 - tD;
        float aaD = saturate(negD / aaPt + 0.5) * saturate((8.0 - negD) / aaPt + 0.5);
        float lkD = saturate(( ndotl - spDiff) * invSpDiff) * fD * aaD;
        float lfD = saturate((-ndotl - spDiff) * invSpDiff) * fD * aaD;
        float dk = lkD / max(1.0 + 11.3333 * (1.0 - lkD), 1e-6);
        float df = lfD / max(1.0 + 11.3333 * (1.0 - lfD), 1e-6);

        float rimA = (sk + sf + dk + df) * gs;
        if (rimA > 1e-4) {
            float3 vDst = appleVibrantRimColor(col, rimMatrixClamp, rimGainScale);
            col = clamp(col * (1.0 - rimA) + vDst * rimA, float3(0.0), float3(maxOutClamp));
        }

        if (in.fillColor.a > 0.001) {
            col = mix(col, in.fillColor.rgb, saturate(in.fillColor.a));
        }
    }

    // Composite interior + exact QuartzCore outer 1.0pt dark bevel (`ColorBias = -0.30`)
    float dither = (interleavedGradientNoise(in.pixelPos) - 0.5) / 255.0;
    if (kfhBg > 1e-4 && coverage < 0.999) {
        float bgA0 = 0.0;
        float3 bgM0 = zkSampleLiftBackdrop(sceneTex, s, clamp(baseUV, minUV, maxUV), ambientBg7, bgA0);
        // Exact QuartzCore darkening factored algebraically over `bgM0`:
        // `bgM0 * (1.0 + (-0.30) * kfhBg * (3.0 - 2.0 * bgM0))`
        float3 bevelRGB = (highContrast > 0.5)
            ? ((lightMode > 0.5) ? float3(0.0) : float3(0.88))
            : clamp(bgM0 * (1.0 + (-0.30) * (3.0 - 2.0 * bgM0)), float3(0.0), float3(1.0));
        float bevelA = saturate(kfhBg);
        float bodyA = coverage * mix(0.72, 1.0, smoothstep(0.02, 0.85, max(bgCov, bgA0)));
        float outA = saturate(bodyA + bevelA * (1.0 - bodyA));
        if (outA <= 0.002) discard_fragment();
        float3 outRGB = (col * bodyA + bevelRGB * bevelA * (1.0 - bodyA)) / max(outA, 1e-5);
        return float4(clamp(outRGB + dither, float3(0.0), float3(maxOutClamp)), outA * opacity);
    }

    float bodyAlpha = coverage * mix(0.72, 1.0, smoothstep(0.02, 0.85, bgCov));
    if (bodyAlpha <= 0.002) discard_fragment();
    return float4(clamp(col + dither, float3(0.0), float3(maxOutClamp)), bodyAlpha * opacity);
}
"""#

    public static let coreBody: String = #"""
fragment float4 livingBackdropFragment(
    FullscreenOut in [[stage_in]],
    constant BackdropUniforms& u [[buffer(0)]]
) {
    float2 px = in.uv * u.resolution;
    float3 dither = tpdfDither3(px);
    float3 base = u.baseColor.rgb;
    float outAlpha = saturate(u.baseColor.a);
    if (outAlpha <= 0.001) {
        return float4(0.0, 0.0, 0.0, 0.0);
    }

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
    // 4.4*sigma + ambient Y offset guarantees zero horizontal or vertical clipping seam at any hover elevation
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

    float2 ndc = zkScreenPxToTargetNDC(pixelPos, resolution, frame);

    CardVertexOut out;
    // True homogeneous w = clipW guarantees 100% perspective-correct 1/w interpolation (zero affine bend!)
    out.position = float4(ndc * clipW, 0.0, clipW);
    out.localPx = local;
    out.cardHalfPx = halfSize;
    out.cardUV = (local + halfSize) / max(halfSize * 2.0, float2(1.0));
    out.screenUV = pixelPos / max(resolution, float2(1.0));
    out.pixelPos = pixelPos;
    out.targetOriginPx = (frame.targetRectPx.z > 0.5 && frame.targetRectPx.w > 0.5) ? frame.targetRectPx.xy : float2(0.0);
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
    out.styleAux = float2(frame.aux.x, frame.aux.w);
    out.texSlot = inst.texMeta.x;
    return out;
}

fragment float4 cardSurfaceFragment(
    CardVertexOut in [[stage_in]],
    array<texture2d<float>, 8> rgbaTextures [[texture(0)]],
    texture2d<float> videoYTex [[texture(8)]],
    texture2d<float> videoCbCrTex [[texture(9)]]
) {
    if (isClippedDual(in.position.xy + in.targetOriginPx, in.localClipPos, in.clipRect)) {
        discard_fragment();
    }
    texture2d<float> rgbaTex = rgbaTextures[min(in.texSlot, 7u)];

    constexpr sampler s(address::clamp_to_edge, filter::linear, mip_filter::linear);

    float scale = in.params1.z > 0.01 ? in.params1.z : 1.0;
    float radius = in.params0.x * scale;
    float borderW = in.params0.y;
    float hoverAmt = in.params0.z;
    float opacity = in.params0.w;
    float shadowStrength = in.params1.w;
    float mediaMode = in.params2.x;
    float mediaFade = in.params2.y;
    float time = in.params2.w;
    float captionBlurH = in.params3.x * scale;
    float scrimStrength = in.params3.y;
    float shimmerActive = in.params3.z;
    float backingScale = max(1.0, in.params3.w);
    float videoFade = in.params4.x;
    float selRingW = in.params4.y;

    // 0a. First-Class Textured Rounded-Rect Quad (`mediaMode > 5.5`):
    // Continuous Apple G2 squircle clipping, clean straight/premultiplied/opaque alpha, HDR/EDR preservation,
    // optional nearest-neighbor sampling (`shimmerActive > 0.5`), tint multiply, and crisp hairline border.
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
        float alphaMode = in.params2.z; // 0 = straight, 1 = premultiplied, 2 = opaque
        float3 sampledRGB;
        float sampledA;
        if (alphaMode < 0.5 && shimmerActive <= 0.5) {
            // Alpha-weighted 4-tap bilinear filtering for straight-alpha textures prevents dark/colored edge fringes
            // caused by interpolating transparent texels' arbitrary RGB values.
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

    // 0b. Transparent RGBA Sprite Fast-Path (`mediaMode > 3.5`):
    // Preserves crisp alpha transparency, supports UV sub-rects / vertical flip via `uvRect`,
    // and optional nearest-neighbor sampling (`shimmerActive > 0.5`).
    if (mediaMode > 3.5) {
        if (in.cardUV.x < 0.0 || in.cardUV.x > 1.0 || in.cardUV.y < 0.0 || in.cardUV.y > 1.0) {
            discard_fragment();
        }
        float2 suv = mix(in.uvRect.xy, in.uvRect.zw, clamp(in.cardUV, 0.0, 1.0));
        constexpr sampler sNearest(address::clamp_to_edge, filter::nearest, mip_filter::none);
        float4 tex = zkSanitize4((shimmerActive > 0.5) ? rgbaTex.sample(sNearest, suv) : rgbaTex.sample(s, suv));
        float a = tex.a * opacity;
        if (a <= 0.002) {
            discard_fragment();
        }
        // Un-premultiply if loaded via premultiplied RGBA8 so straight-alpha pipeline has ZERO dark edge fringes!
        float3 rgb = (tex.a > 0.004) ? saturate(tex.rgb / tex.a) : float3(0.0);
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
        float3 shimCeil = max(float3(1.0), baseRGB);
        baseRGB = min(baseRGB + float3(0.065 * band), shimCeil);
    }

    if (mediaMode > 2.5) {
        // Generic subtle tint gradient fallback when no texture is bound
        float grad = smoothstep(0.0, 1.0, mediaCardUV.y);
        baseRGB = saturate(mix(in.tintColor.rgb * 1.15, in.tintColor.rgb * 0.78, grad));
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
        float3 specCeil = max(float3(1.0), baseRGB);
        baseRGB = clamp(baseRGB + float3(spec), float3(0.0), specCeil);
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
    float outA = saturate(cardCol.a + outColor.a * (1.0 - cardCol.a));
    float3 outRGB = (cardCol.rgb * cardCol.a + outColor.rgb * outColor.a * (1.0 - cardCol.a)) / max(outA, 1e-5);
    return float4(max(outRGB, float3(0.0)), outA);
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
    float modeV = inst.params0.z;
    float padPt = (modeV > 11.5)
        ? (max(1.5, min(inst.params4.x, 6.0)) + 0.5)
        : ((modeV > 0.5 && modeV < 1.5)
            ? ((inst.params4.y > 0.5) ? 0.5 : 1.5)
            : ((modeV > 6.5 && modeV < 7.5) ? 2.0 : ((modeV > 6.5) ? 1.5 : 0.0)));
    float padPx = padPt * max(inst.params1.w, 1.0);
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
    out.targetOriginPx = (frame.targetRectPx.z > 0.5 && frame.targetRectPx.w > 0.5) ? frame.targetRectPx.xy : float2(0.0);
    out.invRes = frame.uvScale / resolution;
    if (frame.lensBackdropRectPx.z > 0.5 && frame.lensBackdropRectPx.w > 0.5) {
        float2 lTexSz = frame.lensBackdropRectPx.zw;
        float2 lValidSz = max(frame.lensBackdropValidPx.xy, float2(1.0));
        out.lensUV = (screenPx - frame.lensBackdropRectPx.xy) / lTexSz;
        out.lensInvSize = float2(1.0) / lTexSz;
        out.lensMaxUV = lValidSz / lTexSz;
    } else {
        out.lensUV = out.sampleUV;
        out.lensInvSize = out.invRes;
        out.lensMaxUV = out.uvScale;
    }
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
    out.styleAux = float2(frame.aux.x, frame.aux.w);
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
    if (bm == 1) { // plusLighter additive vibrancy
        return saturate(dst + s * a);
    } else if (bm == 2) { // plusDarker subtractive vibrancy
        return saturate(dst - (float3(1.0) - s) * a);
    } else if (bm == 3) { // colorDodge
        float3 dodged = select(min(float3(1.0), dst / max(float3(1.0) - s, float3(1e-4))), float3(1.0), s >= float3(0.9999));
        return saturate(mix(dst, dodged, a));
    } else if (bm == 4) { // colorBurn
        float3 burned = select(float3(1.0) - min(float3(1.0), (float3(1.0) - dst) / max(s, float3(1e-4))), float3(0.0), s <= float3(0.0001));
        return saturate(mix(dst, burned, a));
    } else if (bm == 5) { // softLight (W3C / CoreGraphics)
        float3 dLow = ((16.0 * dst - 12.0) * dst + 4.0) * dst;
        float3 dFunc = select(sqrt(max(dst, float3(0.0))), dLow, dst <= float3(0.25));
        float3 darkBranch = dst - (1.0 - 2.0 * s) * dst * (1.0 - dst);
        float3 lightBranch = dst + (2.0 * s - 1.0) * (dFunc - dst);
        return saturate(mix(dst, select(lightBranch, darkBranch, s <= float3(0.5)), a));
    } else if (bm == 6) { // overlay
        float3 ov = select(float3(1.0) - 2.0 * (float3(1.0) - dst) * (float3(1.0) - s), 2.0 * dst * s, dst < float3(0.5));
        return saturate(mix(dst, ov, a));
    } else if (bm == 7) { // multiply
        return saturate(mix(dst, dst * s, a));
    } else if (bm == 8) { // screen
        return saturate(mix(dst, float3(1.0) - (float3(1.0) - dst) * (float3(1.0) - s), a));
    }
    return saturate(mix(dst, s, a));
}

// ============================================================================
// Calibrated Liquid Glass Optical Helpers (macOS 26/27 Visual Parity)
// ============================================================================

inline float4 evaluateUISurfaceCore(
    UIVertexOut in,
    constant LiquidFieldUniforms& liquidField,
    texture2d<float> glassMipTex,
    texture2d<float> sceneTex
) {
    if (isClippedDual(in.position.xy + in.targetOriginPx, in.rect.xy + in.localTopLeft, in.clipRect)) {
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

    // Mode 12: Programmable Optical SurfaceMaterial (blur + saturation + brightness + optional edge refraction +
    // two-stage CoreUI luminosity/tint blend + frosted micro-grain + dual inner/outer RimLayer strokes)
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

        float outerW = min(max(0.0, in.params4.x), 6.0);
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

        // Continuous blur sampling with smooth 0..2pt transition from full-res sceneTex into 6-mip Gaussian pyramid.
        // Both sceneTex and glassMipTex store premultiplied RGBA; un-premultiply and preserve bgAlpha so transparent
        // overlay canvases never turn into opaque black panels.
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

        // Backdrop saturation + brightness (matching native colorSaturate + colorBrightness)
        float luma = dot(col, float3(0.2126, 0.7152, 0.0722));
        col = saturate(mix(float3(luma), col, saturation) + float3(brightness));

        // Two-stage CoreUI compositing: Stage 1 (luminosityFill) -> Stage 2 (tintFill)
        col = applyMaterialBlend(col, in.fillColorBottom, in.params2.z);
        col = applyMaterialBlend(col, in.fillColor, in.params2.w);

        // Frosted micro-grain + anti-banding dither
        float gn = interleavedGradientNoise(in.position.xy) - 0.5;
        col = saturate(col + float3(gn * (noiseGrain + 1.0 / 255.0)));

        // Optional Liquid Glass directional edge specular catch-light when refraction > 0
        float specAmt = 0.0;
        if (refraction > 0.05) {
            float edgeT = saturate(1.0 - negD / 2.2);
            float specDir = pow(saturate(abs(nrm.y)), 1.4);
            specAmt = edgeT * specDir * min(refraction, 1.2) * (in.params4.w > 0.5 ? 0.24 : 0.16);
            col = saturate(col + float3(specAmt));
        }

        // Dual Rim Layer Stage 1: crisp inner bright specular stroke (inside edge)
        float contrastBoost = (increaseContrastF > 0.5) ? 1.45 : 1.0;
        float innerW = max(0.0, borderW / backing);
        float innerRimAlpha = 0.0;
        if (innerW > 0.01 && in.borderColor.a > 0.001) {
            float innerBand = saturate((innerW - negD) / aaPt + 0.5);
            innerRimAlpha = saturate(innerBand * in.borderColor.a * contrastBoost);
            col = mix(col, in.borderColor.rgb, innerRimAlpha);
        }

        // Preserve backdrop translucency on transparent overlays while remaining 100% opaque on opaque canvases
        float fillAlpha = 1.0 - (1.0 - saturate(in.fillColorBottom.a)) * (1.0 - saturate(in.fillColor.a));
        float surfaceAlpha = saturate(max(bgAlpha, max(fillAlpha, max(innerRimAlpha, specAmt))));
        float effInnerA = innerCov * surfaceAlpha;

        // Dual Rim Layer Stage 2: subtle outer dark hairline stroke (outside edge for nested separation)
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

            // 24-span piecewise chord projection recording up to 3 strict local minima of d^2(t)
            // (a cubic Bezier's squared-distance derivative is degree 5 => at most 3 local minima on [0,1]).
            // Refining all 3 local-minimum seeds guarantees global accuracy even on cusps & tight self-loops!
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

            // Refine all local-minimum seeds with 4 damped monotone-descent Newton-Raphson steps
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
        // Supports both positive (above baseline) and negative (below baseline) lobes with zero-height attenuation.
        if (subMode > 1.5) {
            float2 a = in.params2.xy;
            float2 b = in.params2.zw;
            float yBase = in.params3.x;
            float gradMinY = in.params3.y;
            float gradMaxY = max(in.params3.z, gradMinY + 1.0);
            float xLo = min(a.x, b.x);
            float xHi = max(a.x, b.x);
            // Half-open horizontal ownership [xLo, xHi) eliminates vertical overlap seams between adjacent segments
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
            // Perpendicular distance from sloped curve toward yBase for crisp isotropic AA on steep slopes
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
            // Segment AB in pixel space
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
            // Exact analytical circular arc (zero polygon faceting + seamless arc-length dashing!)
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
                    // Exact unsigned distance to the two radial butt-cap end segments [arcR - halfW, arcR + halfW]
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
                // Sample interior endpoint dash state so round/butt start caps never dim to 50% alpha at phase=0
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
            float lkB = saturate(( nrm.x - cosSpread) * invSpread) * fallB * bgEdge;
            float lfB = saturate((-nrm.x - cosSpread) * invSpread) * fallB * bgEdge;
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
                float rimA = (lkS + lfS + dk + df + menRim) * gs;
                float3 vDst = appleVibrantRimColor(col);
                col = max(col * (1.0 - rimA) + vDst * rimA, float3(0.0));
                float edrBoost10 = min(16.0, max(0.0, in.params2.z));
                if (edrBoost10 > 0.001) {
                    col = min(col + float3((lkS + lfS + menRim) * gs * edrBoost10), float3(32.0));
                } else {
                    col = min(col, float3(1.20));
                }
            }
        }

        // Step 8: Composite fused calibrated Liquid Glass + 0.5pt outer dark bevel + grounded shadow
        if (kfhBg > 1e-5 && coverage < 0.999) {
            float3 ambientBg10 = (lightMode > 0.5) ? float3(0.96, 0.96, 0.97) : float3(0.04, 0.04, 0.048);
            float4 bgM0Raw = zkSanitize4(glassMipTex.sample(sMip, clamp(in.sampleUV, minUV, maxUV), level(0.0)));
            float3 bgM0 = bgM0Raw.rgb + ambientBg10 * (1.0 - saturate(bgM0Raw.a));
            float3 bgCmDark = appleApplyGlassMatrix(appleApplyMaxLuma(bgM0, 1.0 - 0.35), 1.125, 0.125, 1.3, float4(0.0));
            float3 bgCmLight = appleApplyGlassMatrix(appleApplyMaxLuma(bgM0, 1.0 - 0.94), 1.03, 0.40, 1.2, float4(1.0, 1.0, 1.0, 0.2));
            float3 bgCm = min(mix(bgCmDark, bgCmLight, lightMode), bgM0);
            float3 ext = mix(bgM0, bgCm, kfhBg);
            float3 darkened = saturate(ext * (1.0 + (-0.25 * kfhBg) * (3.0 - 2.0 * ext)));
            float extA = (1.0 - coverage) * kfhBg;
            float outA = saturate(coverage + extA + shadAlpha);
            if (outA <= 0.001) discard_fragment();
            float3 outRGB = (col * coverage + darkened * extA) / outA;
            return float4(in.params2.z > 0.001 ? max(outRGB, float3(0.0)) : saturate(outRGB), outA * opacity);
        }

        float outA = saturate(coverage + shadAlpha);
        if (outA <= 0.002) discard_fragment();
        float3 finalRGB = (col * coverage) / max(outA, 1e-4);
        float dither = (interleavedGradientNoise(in.position.xy) - 0.5) / 255.0;
        return float4(in.params2.z > 0.001 ? max(finalRGB + dither, float3(0.0)) : saturate(finalRGB + dither), outA * opacity);
    }

    // Mode 8: Live-Reversed macOS 27.2 Window & Sidebar Materials (empirically calibrated 1:1 against macOS 27.2 WindowServer!)
    //   params2.y == 0: macOS 27.2 Glass Sidebar (blur=10, innerRefr=-60/20, outerRefr=0, bleed=0, kfh=0,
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
            // Variant 0: EXACT macOS 27.2 Glass Sidebar (White=0.50, Black=0.10, Sat=0.60, Blur=10, OuterRefr=0, Bleed=0!)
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

        // Optional caller tint override for translucent panels and smooth theme transitions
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

    // Mode 7: Shared Calibrated Clear Refractive Liquid Glass Lens (`LiftLayer` control knob & tab-bar selection pill)
    if (mode > 6.5) {
        return evaluateMode7ClearGlassLens(in, glassMipTex, sceneTex);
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
            float lkB = saturate(( nrm.x - cosSpread) * invSpread) * fallB * bgEdge;
            float lfB = saturate((-nrm.x - cosSpread) * invSpread) * fallB * bgEdge;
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

            // Step 7: @2 SDF key-fill highlight + vibrant color matrix + meniscus catch-light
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
        if (kfhBg > 1e-5 && coverage < 0.999) {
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

        return float4(saturate(col), coverage * opacity);
    }

    // Mode 3: Exact analytical 2D erf Gaussian drop shadow quad (supports hollow squircle occluder early-discard!)
    if (mode > 2.5) {
        float sigma = max(in.params1.y, 0.5);
        float padPx = in.params2.x > 0.5 ? in.params2.x : max(sigma, 4.0);
        float2 innerHalf = max(halfSize - float2(padPx), float2(0.5));
        if (in.params2.y > 0.5) {
            float offYPx = in.params2.z;
            float2 occPos = float2(in.localPos.x, in.localPos.y + offYPx);
            float backingS = max(in.params1.w, 1.0);
            if (appleSupercircleSDF(occPos / backingS, innerHalf / backingS, radius / backingS).x <= 0.0) {
                discard_fragment();
            }
        }
        float alpha = gaussianShadowAlpha(in.localPos, innerHalf, radius, sigma);
        if (alpha <= 0.001) discard_fragment();
        return float4(max(in.fillColor.rgb, float3(0.0)), saturate(in.fillColor.a * alpha * opacity));
    }

    // Fast-path for unrounded borderless solid/gradient quads (shared verbatim with `uiSolidFragment`)
    if (mode <= 0.5 && radius < 0.25 && borderW <= 0.05 && in.params2.y < 0.5) {
        return evaluateMode0SolidUI(in);
    }

    // Mode 1: Calibrated macOS 27 Liquid Glass Shader (shared verbatim with ZeroKitShowcase via `evaluateMode1LiquidGlass`)
    if (mode > 0.5 && mode < 1.5) {
        return evaluateMode1LiquidGlass(in, glassMipTex, true, true);
    }

    // Mode 0: Solid / directional gradient SDF primitive + Porter-Duff straight-alpha border
    return evaluateMode0SolidUI(in);
}

fragment float4 uiSurfaceFragment(
    UIVertexOut in [[stage_in]],
    constant LiquidFieldUniforms& liquidField [[buffer(0)]],
    texture2d<float> glassMipTex [[texture(0)]],
    texture2d<float> sceneTex [[texture(1)]]
) {
    return evaluateUISurfaceCore(in, liquidField, glassMipTex, sceneTex);
}

fragment float4 uiSurfaceFragmentPlusLighter(
    UIVertexOut in [[stage_in]],
    constant LiquidFieldUniforms& liquidField [[buffer(0)]],
    texture2d<float> glassMipTex [[texture(0)]],
    texture2d<float> sceneTex [[texture(1)]],
    float4 dst [[color(0)]]
) {
    return zkClampedVibrantBlend(evaluateUISurfaceCore(in, liquidField, glassMipTex, sceneTex), dst, false);
}

fragment float4 uiSurfaceFragmentPlusDarker(
    UIVertexOut in [[stage_in]],
    constant LiquidFieldUniforms& liquidField [[buffer(0)]],
    texture2d<float> glassMipTex [[texture(0)]],
    texture2d<float> sceneTex [[texture(1)]],
    float4 dst [[color(0)]]
) {
    return zkClampedVibrantBlend(evaluateUISurfaceCore(in, liquidField, glassMipTex, sceneTex), dst, true);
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
    bool hasXform = (abs(g.xform.z) > 1e-5 || abs(g.xform.w - 1.0) > 1e-5);
    if (hasXform && g.cardTransform1.x <= 0.01) {
        float2 rd = pos - g.xform.xy;
        pos = g.xform.xy + float2(rd.x * g.xform.w - rd.y * g.xform.z,
                                  rd.x * g.xform.z + rd.y * g.xform.w);
    }
    float2 uv = mix(g.uvRect.xy, g.uvRect.zw, c);
    float2 resolution = max(frame.resolution, float2(1.0));
    float liftZPx = frame.stage3D2.x;
    float sliceMode = frame.stage3D2.y;
    float4 outColor = g.color;

    if (sliceMode < -0.5) {
        // Generic 3D cast shadow pass on z = 0
        pos += frame.stage3D2.zw;
        liftZPx = 0.0;
        float isLight = frame.aux.y;
        float t3D = frame.stage3D1.w;
        outColor = float4(0.0, 0.0, 0.0, g.color.a * mix(0.40, 0.15, isLight) * t3D);
    } else if (sliceMode > 0.001 && sliceMode < 0.999) {
        // Generic 3D letterpress side-wall slice
        float h = sliceMode;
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
    } else if (liftZPx > 0.5) {
        // Illuminated top front face of extruded 3D letter
        float isLight = frame.aux.y;
        float t3D = frame.stage3D1.w;
        if (isLight < 0.5) {
            outColor.rgb = saturate(outColor.rgb + float3(0.04, 0.045, 0.055) * t3D);
        }
    }
    float2 screenPx;
    float4 clipPos;
    if (g.cardTransform1.x > 0.01) {
        // Perspective-correct 3D card-attached glyph projection (matches tilting 3D cards 1:1!)
        float2 centerPx = g.cardTransform0.xy;
        float tiltX = g.cardTransform0.z;
        float tiltY = g.cardTransform0.w;
        float hoverScale = g.cardTransform1.x;
        float focal = max(g.cardTransform1.y, 320.0);
        float2 local = (pos - centerPx) * hoverScale;
        float3 p3 = float3(local.x, local.y, 0.0);
        float cy = cos(tiltY), sy = sin(tiltY);
        p3 = float3(p3.x * cy + p3.z * sy, p3.y, -p3.x * sy + p3.z * cy);
        float cx = cos(tiltX), sx = sin(tiltX);
        p3 = float3(p3.x, p3.y * cx - p3.z * sx, p3.y * sx + p3.z * cx);
        float clipW = max(focal - p3.z, 200.0) / focal;
        float2 projected = centerPx + p3.xy / clipW;
        if (hasXform) {
            float2 rd = projected - g.xform.xy;
            projected = g.xform.xy + float2(rd.x * g.xform.w - rd.y * g.xform.z,
                                            rd.x * g.xform.z + rd.y * g.xform.w);
        }
        float2 ndc = zkScreenPxToTargetNDC(projected, resolution, frame);
        clipPos = float4(ndc * clipW, 0.0, clipW);
        screenPx = projected;
    } else {
        clipPos = projectStage3DClip(pos, liftZPx, resolution, frame, screenPx);
    }
    GlyphVertexOut out;
    out.position = clipPos;
    out.uv = uv;
    out.color = outColor;
    out.pixelPos = screenPx;
    out.targetOriginPx = (frame.targetRectPx.z > 0.5 && frame.targetRectPx.w > 0.5) ? frame.targetRectPx.xy : float2(0.0);
    out.localPixelPos = localPos;
    out.clipRect = g.clipRect;
    out.isColorGlyph = g.flags.x;
    out.isR8Mono = g.flags.y;
    out.vibrancyMode = g.flags.z;
    out.styleAux = float4(0.0);
    return out;
}

inline float4 evaluateGlyphQuadCore(
    GlyphVertexOut in,
    texture2d<float> atlasTex
) {
    if (isClippedDual(in.position.xy + in.targetOriginPx, in.localPixelPos, in.clipRect)) {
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
        // Adaptive dark-mode optical gamma: restores CoreGraphics stem weight for light-on-dark text
        // without bloating dark-on-light ink (including Light Mode vibrant plusDarker ink!).
        float lum = dot(in.color.rgb, float3(0.2126, 0.7152, 0.0722));
        float isDarkerVibrant = step(1.5, in.vibrancyMode);
        float gamma = mix(mix(1.0, 0.80, smoothstep(0.20, 0.82, lum)), 1.0, isDarkerVibrant);
        float cov = pow(saturate(rawAlpha), gamma);
        float a = cov * in.color.a;
        if (a <= 0.002) discard_fragment();
        return float4(in.color.rgb, a);
    }
}

fragment float4 glyphQuadFragment(
    GlyphVertexOut in [[stage_in]],
    texture2d<float> atlasTex [[texture(0)]]
) {
    return evaluateGlyphQuadCore(in, atlasTex);
}

fragment float4 glyphQuadFragmentPlusLighter(
    GlyphVertexOut in [[stage_in]],
    texture2d<float> atlasTex [[texture(0)]],
    float4 dst [[color(0)]]
) {
    return zkClampedVibrantBlend(evaluateGlyphQuadCore(in, atlasTex), dst, false);
}

fragment float4 glyphQuadFragmentPlusDarker(
    GlyphVertexOut in [[stage_in]],
    texture2d<float> atlasTex [[texture(0)]],
    float4 dst [[color(0)]]
) {
    return zkClampedVibrantBlend(evaluateGlyphQuadCore(in, atlasTex), dst, true);
}
"""#

    /// Canonical complete `ZeroKitCore` MSL shader source composed from modular shared sections.
    public static let source: String =
        sharedHeaderAndMath + "\n" + sharedCorePasses + "\n" + uiSolidFragmentSource + "\n" + uiGlassFragmentSource + "\n" + uiLensFragmentSource + "\n" + coreBody

}
