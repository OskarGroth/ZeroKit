import Foundation
import Metal
import ZeroKitCore

/// Precompiled Metal Shading Language (MSL) shader suite for `ZeroKitUI` higher-level visual recipes:
/// - `mediaCardVertex` / `mediaCardFragment`: 8-slot instanced 3D perspective media card (hover tilt,
///   dual Gaussian drop shadow, RGBA/YCbCr 420v video, shimmer, Vogel-disk caption blur, scrim, specular).
/// - `bezierRibbonVertex` / `bezierRibbonFragment`: analytical cubic Hermite ribbon connector (diff views).
/// - `liquidFieldVertex` / `liquidFieldFragment`: N-body 10-shape Liquid-Crystal SDF + capillary ripples.
/// - `uiAuroraFragment`: dual-tone C2-quintic stretched radial GPU Aurora backdrop.
///
/// Compiled at build time by `Scripts/compile-metallib.sh` into `ZeroKitUICompiledShaders.swift`
/// (zero runtime MSL compilation stalls on cold launch).
public enum ZeroKitUIShaderSource {
    public static let extensionSource: String = #"""
// ============================================================================
// ZeroKitUI: 3D Perspective Media Card (8-Slot Multi-Texture Instanced)
// ============================================================================

struct ZKUIQuadOut {
    float4 position [[position]];
    float2 localPx;
    float2 halfPx;
    float2 localTopLeft;
    float2 quadUV;
    float2 screenUV;
    float2 sampleUV;
    float2 uvScale;
    float2 invRes;
    float2 pixelPos;
    float2 targetOriginPx [[flat]];
    float2 localClipPos;
    float4 rect;
    float4 clipRect;
    float4 uvRect;
    float4 borderColor;
    float4 tintColor;
    float4 params0;
    float4 params1;
    float4 params2;
    float4 params3;
    float4 params4;
    uint texSlot [[flat]];
};

vertex ZKUIQuadOut mediaCardVertex(
    uint vid [[vertex_id]],
    uint iid [[instance_id]],
    const device TexturedQuadInstance* instances [[buffer(0)]],
    constant UIFrameUniforms& frame [[buffer(1)]]
) {
    float2 resolution = max(frame.resolution, float2(1.0));
    TexturedQuadInstance inst = instances[iid];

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

    float2 ndc = zkScreenPxToTargetNDC(pixelPos, resolution, frame);

    ZKUIQuadOut out;
    out.position = float4(ndc * clipW, 0.0, clipW);
    out.localPx = local;
    out.halfPx = halfSize;
    out.localTopLeft = local + halfSize;
    out.quadUV = (local + halfSize) / max(halfSize * 2.0, float2(1.0));
    out.screenUV = pixelPos / resolution;
    out.sampleUV = out.screenUV * frame.uvScale;
    out.uvScale = frame.uvScale;
    out.invRes = frame.uvScale / resolution;
    out.pixelPos = pixelPos;
    out.targetOriginPx = (frame.targetRectPx.z > 0.5 && frame.targetRectPx.w > 0.5) ? frame.targetRectPx.xy : float2(0.0);
    out.localClipPos = localClipPos;
    out.rect = inst.rect;
    out.clipRect = inst.clipRect;
    out.uvRect = inst.uvRect;
    out.borderColor = inst.borderColor;
    out.tintColor = inst.tintColor;
    out.params0 = inst.params0;
    out.params1 = inst.params1;
    out.params2 = inst.params2;
    out.params3 = inst.params3;
    out.params4 = inst.params4;
    out.texSlot = inst.texMeta.x;
    return out;
}

fragment float4 mediaCardFragment(
    ZKUIQuadOut in [[stage_in]],
    array<texture2d<float>, 8> rgbaTex [[texture(0)]],
    texture2d<float> videoYTex [[texture(8)]],
    texture2d<float> videoCbCrTex [[texture(9)]]
) {
    if (isClippedDual(in.position.xy + in.targetOriginPx, in.localClipPos, in.clipRect)) {
        discard_fragment();
    }

    constexpr sampler s(address::clamp_to_edge, filter::linear, mip_filter::linear);
    const uint slot = min(in.texSlot, 7u);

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
    float dimAmount = in.params4.z;

    float d = sdRoundedRect(in.localPx, in.halfPx, radius);
    float aa = max(fwidth(d), 0.75);

    // 1. Dual-layer physical Gaussian drop shadow (tight contact + wide ambient) with 2-tap TPDF dither
    float4 outColor = float4(0.0);
    if (shadowStrength > 0.001 && d > -1.0) {
        float contactY = mix(1.5, 4.0, hoverAmt) * backingScale;
        float contactSigma = mix(2.5, 6.0, hoverAmt) * backingScale;
        float contactA = gaussianShadowAlpha(in.localPx - float2(0.0, contactY), in.halfPx, radius, contactSigma) * mix(0.14, 0.24, hoverAmt);

        float ambientY = mix(6.0, 18.0, hoverAmt) * backingScale;
        float ambientSigma = mix(12.0, 26.0, hoverAmt) * backingScale;
        float ambientA = gaussianShadowAlpha(in.localPx - float2(0.0, ambientY), in.halfPx, radius, ambientSigma) * mix(0.14, 0.34, hoverAmt);

        float combined = saturate(contactA + ambientA * (1.0 - contactA * 0.5));
        float shadowAlpha = combined * shadowStrength * smoothstep(-1.0, 1.5, d);
        if (shadowAlpha > 0.001) {
            float tpdf = (interleavedGradientNoise(in.position.xy) - interleavedGradientNoise(in.position.xy + float2(17.0, 31.0))) / 255.0;
            shadowAlpha = saturate(shadowAlpha + tpdf);
        }
        outColor = float4(0.0, 0.0, 0.0, shadowAlpha * opacity);
    }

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

    // 2. Sample media: solid/shimmer, RGBA texture, zero-copy YCbCr 420v video, or procedural gradient
    float2 mediaCardUV = clamp(in.quadUV, 0.0, 1.0);
    float2 uv = mix(in.uvRect.xy, in.uvRect.zw, mediaCardUV);
    float3 baseRGB = in.tintColor.rgb;

    if (shimmerActive > 0.5 && mediaFade < 0.99) {
        float diag = (in.quadUV.x * 0.72 + in.quadUV.y * 0.28) - fract(time * 0.55) * 2.2 + 0.6;
        float band = exp(-diag * diag * 16.0);
        float3 shimCeil = max(float3(1.0), baseRGB);
        baseRGB = min(baseRGB + float3(0.065 * band), shimCeil);
    }

    if (mediaMode > 2.5) {
        float grad = smoothstep(0.0, 1.0, mediaCardUV.y);
        baseRGB = saturate(mix(in.tintColor.rgb * 1.15, in.tintColor.rgb * 0.78, grad));
    } else if (mediaMode > 0.5) {
        float3 texRGB = zkSanitize4(rgbaTex[slot].sample(s, uv)).rgb;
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
        float distFromBottom = (in.halfPx.y - in.localPx.y);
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
                    float3 sampleRGB = mix(in.tintColor.rgb, zkSanitize4(rgbaTex[slot].sample(s, suv, level(1.8))).rgb, mediaFade);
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
        float scrimT = smoothstep(0.45, 1.0, in.quadUV.y);
        baseRGB = mix(baseRGB, float3(0.0), scrimT * scrimStrength);
    }

    // 4. Cursor-tracked Apple TV specular highlight
    if (hoverAmt > 0.005) {
        float2 specCenter = (in.params1.xy + 1.0) * 0.5;
        float2 aspectDelta = (in.quadUV - specCenter) * float2(in.halfPx.x / max(in.halfPx.y, 1.0), 1.0);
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
// ZeroKitUI: Flat Instanced Effect Quad Vertex (Bezier Ribbon & Liquid Field)
// ============================================================================

vertex ZKUIQuadOut zkUIEffectQuadVertex(
    uint vid [[vertex_id]],
    uint iid [[instance_id]],
    const device TexturedQuadInstance* instances [[buffer(0)]],
    constant UIFrameUniforms& frame [[buffer(1)]]
) {
    float2 resolution = max(frame.resolution, float2(1.0));
    TexturedQuadInstance inst = instances[iid];

    float2 corners[6] = {
        float2(0.0, 0.0), float2(1.0, 0.0), float2(0.0, 1.0),
        float2(1.0, 0.0), float2(1.0, 1.0), float2(0.0, 1.0)
    };
    float2 uv = corners[vid];
    float2 localTL = uv * inst.rect.zw;
    float2 localClipPos = inst.rect.xy + localTL;
    float2 pixelPos = localClipPos;
    if (abs(inst.xform.z) > 1e-5 || abs(inst.xform.w - 1.0) > 1e-5) {
        float2 rd = pixelPos - inst.xform.xy;
        pixelPos = inst.xform.xy + float2(rd.x * inst.xform.w - rd.y * inst.xform.z,
                                          rd.x * inst.xform.z + rd.y * inst.xform.w);
    }

    float2 ndc = zkScreenPxToTargetNDC(pixelPos, resolution, frame);

    ZKUIQuadOut out;
    out.position = float4(ndc, 0.0, 1.0);
    out.localPx = localTL - inst.rect.zw * 0.5;
    out.halfPx = inst.rect.zw * 0.5;
    out.localTopLeft = localTL;
    out.quadUV = uv;
    out.screenUV = pixelPos / resolution;
    out.sampleUV = out.screenUV * frame.uvScale;
    out.uvScale = frame.uvScale;
    out.invRes = frame.uvScale / resolution;
    out.pixelPos = pixelPos;
    out.targetOriginPx = (frame.targetRectPx.z > 0.5 && frame.targetRectPx.w > 0.5) ? frame.targetRectPx.xy : float2(0.0);
    out.localClipPos = localClipPos;
    out.rect = inst.rect;
    out.clipRect = inst.clipRect;
    out.uvRect = inst.uvRect;
    out.borderColor = inst.borderColor;
    out.tintColor = inst.tintColor;
    out.params0 = inst.params0;
    out.params1 = inst.params1;
    out.params2 = inst.params2;
    out.params3 = inst.params3;
    out.params4 = inst.params4;
    out.texSlot = inst.texMeta.x;
    return out;
}

// ============================================================================
// ZeroKitUI: Analytical GPU Cubic Bezier Ribbon (Zipper Diff Connector)
// ============================================================================

fragment float4 bezierRibbonFragment(ZKUIQuadOut in [[stage_in]]) {
    if (isClippedDual(in.position.xy + in.targetOriginPx, in.localClipPos, in.clipRect)) {
        discard_fragment();
    }
    float opacity = in.params0.w;
    float2 uv = clamp(in.localTopLeft / max(in.rect.zw, float2(1.0)), float2(0.0), float2(1.0));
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
    float rim = (1.0 - smoothstep(0.0, 2.2 * max(in.params1.w, 1.0), min(abs(distTop), abs(distBot)))) * 0.45;
    float3 col = mix(in.tintColor.rgb, in.borderColor.rgb, rim);
    float alpha = (in.tintColor.a + rim * 0.35) * edge * opacity;
    return float4(col, saturate(alpha));
}

// ============================================================================
// ZeroKitUI: N-Body 3D Liquid-Crystal SDF Field (10 Shapes + Capillary Ripples)
// ============================================================================

struct ZKUILiquidFieldUniforms {
    float4 meta;                // x: count (0..10), y: smoothKPt, z: frost (0..1), w: rippleCount (0..3)
    float4 shapes[10];          // local cx, cy (relative to rect.xy), halfW, halfH (pt)
    float4 radii[10];           // radiusPt, sinA, cosA, jiggleScale
    float4 ripples[3];          // xy: local centerPt (relative to rect.xy), z: age, w: amplitude
    float4 style;               // x: lightMode, y: time, z: chromaStrength, w: shadowStrength
};

inline float evalZKUILiquidFieldSDF(float2 pLocalPt, constant ZKUILiquidFieldUniforms& lf, thread float& outMeniscus) {
    int count = min(10, int(lf.meta.x + 0.5));
    float k = max(lf.meta.y, 1.0);
    float d = 1e6;
    float men = 0.0;
    for (int i = 0; i < count; ++i) {
        float4 sh = lf.shapes[i];
        float4 rd = lf.radii[i];
        float2 q = pLocalPt - sh.xy;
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

fragment float4 liquidFieldFragment(
    ZKUIQuadOut in [[stage_in]],
    texture2d<float> glassMipTex [[texture(10)]],
    texture2d<float> sceneTex [[texture(11)]],
    constant ZKUILiquidFieldUniforms& liquidField [[buffer(0)]]
) {
    if (isClippedDual(in.position.xy + in.targetOriginPx, in.localClipPos, in.clipRect)) {
        discard_fragment();
    }

    constexpr sampler s(address::clamp_to_edge, filter::linear);
    constexpr sampler sMip(address::clamp_to_edge, filter::linear, mip_filter::linear);

    float lightMode = in.params1.x;
    float gs = saturate(in.params1.y);
    float backing = max(in.params1.w, 1.0);
    float opacity = in.params0.w;
    // Evaluated in rect-local points so `withTransform` (translate/scale/rotate) transforms the entire field automatically!
    float2 pPt = in.localTopLeft / backing;

    float meniscus = 0.0;
    float dPt = evalZKUILiquidFieldSDF(pPt, liquidField, meniscus);
    float aaPt = max(fwidth(dPt), 1e-4);
    float coverage = saturate(0.5 - dPt / aaPt);

    float userFrost = saturate(liquidField.meta.z);
    float reduceTransp = in.params2.x;

    float eps = 0.55;
    float tmpM = 0.0;
    float dx = evalZKUILiquidFieldSDF(pPt + float2(eps, 0.0), liquidField, tmpM) - dPt;
    float dy = evalZKUILiquidFieldSDF(pPt + float2(0.0, eps), liquidField, tmpM) - dPt;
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

    float shadMen = 0.0;
    float dShad = evalZKUILiquidFieldSDF(pPt - float2(0.0, 9.0), liquidField, shadMen);
    float shadAlpha = smoothstep(22.0, -2.0, dShad) * mix(0.42, 0.16, lightMode) * (1.0 - coverage);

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

            float bfLod = appleBlurRadiusToLod(mix(1.5, 8.0, userFrost));
            float2 bfOff = float2(bfLod) * quarterTexel;
            float4 bf0 = glassMipTex.sample(sMip, clamp(in.sampleUV + bfOff, minUV, maxUV), level(bfLod));
            float4 bf1 = glassMipTex.sample(sMip, clamp(in.sampleUV - bfOff, minUV, maxUV), level(bfLod));
            float4 bfAvg = (bf0 + bf1) * 0.5;
            float3 bfRGB = bfAvg.rgb / max(bfAvg.a, 1e-6);

            float3 blendedDark = 0.9 * min(baseRGB, bfRGB) + 0.1 * baseRGB;
            float3 blendedLight = 0.9 * max(baseRGB, bfRGB) + 0.1 * baseRGB;
            float3 faceRGB = mix(mix(blendedDark, blendedLight, lightMode), bfRGB, 0.5 * userFrost);

            float outerDisp = appleRefractionOffset(negD, 1.0 / 39.2, 49.0 * gs);
            float4 outerRaw = glassMipTex.sample(sMip, clamp(in.sampleUV + outerDisp * dispDir, minUV, maxUV), level(max(0.0, baseLod - 0.5)));
            float3 outerRGB = outerRaw.rgb / max(outerRaw.a, 1e-6);
            float rt = saturate(dPt + 1.0) * 0.6;
            faceRGB = mix(faceRGB, outerRGB, rt);

            float darkMlc = mix(0.25, 0.65, userFrost);
            float3 darkPre = appleApplyMaxLuma(faceRGB, darkMlc);
            float3 darkCol = appleApplyGlassMatrix(darkPre, 1.125, mix(0.04, 0.125, userFrost), 1.3, float4(0.0));
            float3 lightPre = appleApplyMaxLuma(faceRGB, 1.0 - 0.94);
            float3 lightCol = appleApplyGlassMatrix(lightPre, 1.03, mix(0.16, 0.40, userFrost), 1.2, float4(1.0, 1.0, 1.0, mix(0.06, 0.20, userFrost)));
            col = mix(darkCol, lightCol, lightMode);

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

            float rsMen = 0.0;
            float rsD = evalZKUILiquidFieldSDF(pPt - float2(0.0, 8.0), liquidField, rsMen);
            float rd0 = rsD / 5.0;
            float rsBand = saturate(appleApproxErfcHalf(rd0 * 0.7071) - appleApproxErfcHalf((rd0 + 0.8) * 0.7071));
            col *= (1.0 - 0.06 * rsBand);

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
            float edrBoost10 = min(16.0, max(0.0, in.params2.z));
            if (edrBoost10 > 0.001) {
                col = min(col + float3((lkS + lfS + menRim) * gs * edrBoost10), float3(32.0));
            }
            if (in.tintColor.a > 0.001) {
                col = mix(col, in.tintColor.rgb, saturate(in.tintColor.a));
            }
        }
    }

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

// ============================================================================
// ZeroKitUI: Stretched Dual-Tone C2-Quintic Aurora Backdrop
// ============================================================================

struct ZKUIAuroraUniforms {
    float2 resolution;
    float2 pad;
    float4 baseColor;
    float4 tintColor;
    float4 secondaryTintColor;
    float leadingInsetPx;
    float backingScale;
    float isLightMode;
    float intensity;
};

fragment float4 uiAuroraFragment(
    ZKUIQuadOut in [[stage_in]],
    constant ZKUIAuroraUniforms& u [[buffer(0)]]
) {
    if (isClippedDual(in.position.xy + in.targetOriginPx, in.localClipPos, in.clipRect)) {
        discard_fragment();
    }
    float2 px = in.localTopLeft;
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
        float w2 = saturate(glow2 * secondaryStrength * 0.28);
        rgb = mix(base, primaryTint, w1);
        rgb = mix(rgb, secondaryTint, w2);
    } else {
        rgb = base + primaryTint * (glow * primaryStrength) + secondaryTint * (glow2 * secondaryStrength);
    }
    float dither = (interleavedGradientNoise(in.position.xy) - interleavedGradientNoise(in.position.xy + float2(13.0, 29.0))) / 255.0;
    return float4(saturate(rgb + dither), saturate(in.params0.w));
}
"""#

    public static let source: String = ZeroKitShaderSource.sharedHeaderAndMath + "\n" + extensionSource

    public static let sourceHash: UInt64 = {
        var h: UInt64 = 14695981039346656037
        for b in source.utf8 {
            h = (h ^ UInt64(b)) &* 1099511628211
        }
        return h
    }()

    /// Loads ZeroKitUI's precompiled `.metallib` (zero runtime MSL compilation!), falling back to
    /// runtime source compilation only if the precompiled payload hash differs during shader iteration.
    public static func makeLibrary(device: MTLDevice) -> MTLLibrary? {
        if let data = ZeroKitUICompiledShaders.makeDispatchDataIfCurrent(expectedSourceHash: sourceHash),
           let lib = try? device.makeLibrary(data: data) {
            return lib
        }
        let opts = MTLCompileOptions()
        opts.fastMathEnabled = false
        return try? device.makeLibrary(source: source, options: opts)
    }
}

/// Shared precompiled `CustomQuadPipeline` instances for `ZeroKitUI` recipes.
public enum ZeroKitUIPipelines {
    /// Shared precompiled `CustomQuadPipeline` instances for `ZeroKitUI` recipes.
    public static let mediaCard = CustomQuadPipeline(
        label: "ZeroKitUI.MediaCard",
        vertexFunction: "mediaCardVertex",
        fragmentFunction: "mediaCardFragment",
        libraryProvider: { ZeroKitUIShaderSource.makeLibrary(device: $0) }
    )

    public static let bezierRibbon = CustomQuadPipeline(
        label: "ZeroKitUI.BezierRibbon",
        vertexFunction: "zkUIEffectQuadVertex",
        fragmentFunction: "bezierRibbonFragment",
        libraryProvider: { ZeroKitUIShaderSource.makeLibrary(device: $0) }
    )

    public static let liquidField = CustomQuadPipeline(
        label: "ZeroKitUI.LiquidField",
        vertexFunction: "zkUIEffectQuadVertex",
        fragmentFunction: "liquidFieldFragment",
        libraryProvider: { ZeroKitUIShaderSource.makeLibrary(device: $0) }
    )

    public static let auroraBackdrop = CustomQuadPipeline(
        label: "ZeroKitUI.AuroraBackdrop",
        vertexFunction: "zkUIEffectQuadVertex",
        fragmentFunction: "uiAuroraFragment",
        libraryProvider: { ZeroKitUIShaderSource.makeLibrary(device: $0) }
    )
}
