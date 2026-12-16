#include <metal_stdlib>
using namespace metal;

/// Strictly 16-byte aligned (7 x float4 = 112 bytes) shared uniform block between Swift and Metal.
struct LiquidDockUniforms {
    float4 stripAndBlur;  // x: stripWidthPt, y: stripHeightPt, z: blurSigmaPt, w: hasMiniPlayer (0 or 1)
    float4 navRect;       // x: cx, y: cy, z: halfW, w: halfH (radius = halfH)
    float4 miniRect;      // x: cx, y: cy, z: halfW, w: halfH (radius = halfH)
    float4 loupeGeom;     // x: cx, y: cy, z: scaleX, w: scaleY
    float4 opticsA;       // x: refraction, y: chromatic, z: bezelPercent, w: morph
    float4 opticsB;       // x: tintOpacity (0..1), y: saturation (e.g. 2.2), z: overLight (0 or 1), w: blurAxis (0=H, 1=V)
    float4 reserved;      // 16-byte alignment padding (keeps 112-byte uniform layout)
};

struct VertexOut {
    float4 position [[position]];
    float2 uv;
};

vertex VertexOut liquidDockVertex(uint vid [[vertex_id]]) {
    const float2 positions[4] = {
        float2(-1.0, -1.0),
        float2( 1.0, -1.0),
        float2(-1.0,  1.0),
        float2( 1.0,  1.0)
    };
    const float2 uvs[4] = {
        float2(0.0, 1.0),
        float2(1.0, 1.0),
        float2(0.0, 0.0),
        float2(1.0, 0.0)
    };
    VertexOut out;
    out.position = float4(positions[vid], 0.0, 1.0);
    out.uv = uvs[vid];
    return out;
}

// MARK: - Shared Math Helpers

static inline float sdCapsule(float2 p, float halfW, float halfH) {
    float r = min(halfW, halfH);
    float innerHalfW = max(0.0, halfW - r);
    float qx = max(abs(p.x) - innerHalfW, 0.0);
    float qy = max(abs(p.y) - max(0.0, halfH - r), 0.0);
    float outside = length(float2(qx, qy));
    float inside = min(max(abs(p.x) - (halfW - r), abs(p.y) - (halfH - r)), 0.0);
    return outside + inside - r;
}

static inline float3 applySaturation(float3 rgb, float sat) {
    float luma = dot(rgb, float3(0.2126, 0.7152, 0.0722));
    return mix(float3(luma), rgb, sat);
}

static inline float pillShadowAlpha(float2 pt, float4 rect, float overLight) {
    float2 p = pt - rect.xy;
    float sd = sdCapsule(p, rect.z, rect.w);
    if (sd <= 0.0) {
        return 0.0;
    }
    float edgeRamp = smoothstep(0.0, 0.85, sd);
    float sdFar = sdCapsule(p - float2(0.0, 12.0), rect.z, rect.w);
    float sdNear = sdCapsule(p - float2(0.0, 3.5), rect.z, rect.w);
    float raw = (exp(-max(sdFar, 0.0) / 16.0) * 0.44 + exp(-max(sdNear, 0.0) / 5.5) * 0.28) * edgeRamp;
    float scale = (overLight > 0.5) ? 0.34 : 1.0;
    return clamp(raw * scale, 0.0, 0.64);
}

static inline float sampleRimCurve(float diag, float a0, float a1, float a2, float a3, float a4) {
    if (diag < 0.26) {
        return mix(a0, a1, diag / 0.26);
    } else if (diag < 0.50) {
        return mix(a1, a2, (diag - 0.26) / 0.24);
    } else if (diag < 0.74) {
        return mix(a2, a3, (diag - 0.50) / 0.24);
    } else {
        return mix(a3, a4, (diag - 0.74) / 0.26);
    }
}

// MARK: - Pass 1a / 1b: 17-Tap Separable Gaussian Blur (Horizontal & Vertical)

fragment half4 separableGaussianBlurFragment(
    VertexOut in [[stage_in]],
    texture2d<half> inputTex [[texture(0)]],
    constant LiquidDockUniforms& uniforms [[buffer(0)]]
) {
    constexpr sampler linSampler(coord::normalized, address::clamp_to_edge, filter::linear);

    float sigma = uniforms.stripAndBlur.z;
    if (sigma < 0.05) {
        return inputTex.sample(linSampler, in.uv);
    }

    float2 stripSize = max(uniforms.stripAndBlur.xy, float2(1.0));
    float2 axis = (uniforms.opticsB.w < 0.5) ? float2(1.0, 0.0) : float2(0.0, 1.0);
    float stepPt = max(0.35, sigma * 0.34);
    float invTwoSigmaSq = 1.0 / max(2.0 * sigma * sigma, 0.001);

    float3 accum = float3(0.0);
    float weightSum = 0.0;

    for (int i = -8; i <= 8; ++i) {
        float offsetPt = float(i) * stepPt;
        float w = exp(-(offsetPt * offsetPt) * invTwoSigmaSq);
        float2 sampleUV = clamp(in.uv + (axis * offsetPt) / stripSize, float2(0.0), float2(1.0));
        accum += float3(inputTex.sample(linSampler, sampleUV).rgb) * w;
        weightSum += w;
    }

    return half4(half3(accum / max(weightSum, 0.0001)), 1.0h);
}

// MARK: - Pass 2: Dock Glass Backdrop + Curved Edge Refraction + Layer 2 Foreground Composite

static inline void evaluateGlassPill(
    float2 pt,
    float2 stripSize,
    float4 rect,
    texture2d<half> blurredTex,
    sampler linSampler,
    float tintOpacity,
    float saturation,
    float overLight,
    thread float3& outRGB,
    thread float& outPillMask
) {
    float2 p = pt - rect.xy;
    float halfW = rect.z;
    float halfH = rect.w;
    float radius = min(halfW, halfH);
    float sd = sdCapsule(p, halfW, halfH);

    // 1. Apply grounded drop shadow onto backdrop outside pill
    if (sd > 0.0) {
        float sh = pillShadowAlpha(pt, rect, overLight);
        outRGB *= (1.0 - sh);
    }

    // 2. Inside pill: curved 10pt outer glass edge refraction + 220% sat + 38% tint + 152deg 1px rim
    if (sd <= 1.2) {
        float mask = clamp((0.8 - sd) / 1.4, 0.0, 1.0);
        float distIn = max(0.0, -sd);

        float edgeT = clamp(1.0 - distIn / 10.0, 0.0, 1.0);
        float edgeCurve = pow(edgeT, 1.8) * min(1.0, distIn / 1.2);

        float innerHalfW = max(0.0, halfW - radius);
        float qx = max(abs(p.x) - innerHalfW, 0.0);
        float spine = max(length(float2(qx, p.y)), 0.0001);
        float signX = (p.x > 0.0) ? 1.0 : ((p.x < 0.0) ? -1.0 : 0.0);
        float2 outDir = float2(signX * qx / spine, p.y / spine);

        float refractPt = 5.5 * edgeCurve;
        float2 uvCenter = clamp((pt - outDir * refractPt) / stripSize, float2(0.0), float2(1.0));
        float3 blurred = float3(blurredTex.sample(linSampler, uvCenter).rgb);
        float3 vivid = clamp(applySaturation(blurred, saturation), 0.0, 1.0);

        // Subtle curved outer-bezel RGB tint (matches reference frame_020 glass wall glow)
        if (edgeCurve > 0.005) {
            float2 uvR = clamp((pt - outDir * (refractPt * 1.25)) / stripSize, float2(0.0), float2(1.0));
            float2 uvB = clamp((pt - outDir * (refractPt * 0.72)) / stripSize, float2(0.0), float2(1.0));
            float edgeR = float(blurredTex.sample(linSampler, uvR).r);
            float edgeB = float(blurredTex.sample(linSampler, uvB).b);
            float mixAmt = edgeCurve * 0.45;
            vivid.r = mix(vivid.r, clamp(edgeR * 1.15, 0.0, 1.0), mixAmt);
            vivid.b = mix(vivid.b, clamp(edgeB * 1.18, 0.0, 1.0), mixAmt);
        }

        // Exact tint blend (`rgba(22, 22, 28, 38%)` dark or `rgba(246, 248, 252, 38%)` light)
        float3 tintColor = (overLight > 0.5)
            ? float3(246.0 / 255.0, 248.0 / 255.0, 252.0 / 255.0)
            : float3(22.0 / 255.0, 22.0 / 255.0, 28.0 / 255.0);
        float3 glass = mix(vivid, tintColor, clamp(tintOpacity, 0.0, 1.0));

        // `.ios-bar-glass::before` subtle top-to-bottom volume depth
        float nx = clamp((p.x + halfW) / max(2.0 * halfW, 1.0), 0.0, 1.0);
        float ny = clamp((p.y + halfH) / max(2.0 * halfH, 1.0), 0.0, 1.0);

        if (overLight > 0.5) {
            float topHL = clamp((0.40 - ny) / 0.40, 0.0, 1.0) * 0.20;
            float botB = clamp((ny - 0.85) / 0.15, 0.0, 1.0) * 0.10;
            glass = clamp(glass + (topHL + botB), 0.0, 1.0);
        } else {
            float topHL = clamp((0.35 - ny) / 0.35, 0.0, 1.0) * 0.08;
            float lowSh = clamp((ny - 0.35) / 0.43, 0.0, 1.0) * clamp((1.0 - ny) / 0.22, 0.0, 1.0) * 0.08;
            float botB = clamp((ny - 0.78) / 0.22, 0.0, 1.0) * 0.04;
            float insetDark = exp(-distIn / 6.0) * 0.18;
            glass = (glass + (topHL + botB)) * (1.0 - lowSh) * (1.0 - insetDark);
        }

        // `.ios-bar-glass::after` crisp 1px 152deg diagonal Apple specular rim
        float rimMask = clamp((1.4 - distIn) / 0.8, 0.0, 1.0) * mask;
        if (rimMask > 0.001) {
            float diag = clamp(nx * 0.47 + ny * 0.88, 0.0, 1.0);
            float rimA = (overLight > 0.5)
                ? sampleRimCurve(diag, 0.96, 0.40, 0.18, 0.25, 0.92)
                : sampleRimCurve(diag, 0.56, 0.28, 0.22, 0.28, 0.52);
            glass = mix(glass, float3(1.0), rimA * rimMask);
        }

        glass = clamp(glass, 0.0, 1.0);
        outRGB = mix(outRGB, glass, mask);
        outPillMask = max(outPillMask, mask);
    }
}

fragment half4 dockBackdropAndCompositeFragment(
    VertexOut in [[stage_in]],
    texture2d<half> rawBackdropTex [[texture(0)]],
    texture2d<half> blurredBackdropTex [[texture(1)]],
    texture2d<half> foregroundTex [[texture(2)]],
    constant LiquidDockUniforms& uniforms [[buffer(0)]]
) {
    constexpr sampler linSampler(coord::normalized, address::clamp_to_edge, filter::linear);

    float2 stripSize = max(uniforms.stripAndBlur.xy, float2(1.0));
    float2 pt = in.uv * stripSize;
    float hasMini = uniforms.stripAndBlur.w;
    float tintOpacity = uniforms.opticsB.x;
    float saturation = uniforms.opticsB.y;
    float overLight = uniforms.opticsB.z;

    float3 outRGB = float3(rawBackdropTex.sample(linSampler, in.uv).rgb);
    float pillMask = 0.0;

    if (hasMini > 0.5) {
        evaluateGlassPill(
            pt, stripSize, uniforms.miniRect,
            blurredBackdropTex, linSampler,
            tintOpacity, saturation, overLight,
            outRGB, pillMask
        );
    }

    evaluateGlassPill(
        pt, stripSize, uniforms.navRect,
        blurredBackdropTex, linSampler,
        tintOpacity, saturation, overLight,
        outRGB, pillMask
    );

    // Composite Layer 2 (premultiplied SwiftUI icons, labels, resting pill, mini-player controls)
    // strictly inside the glass pills so nothing can ever bleed outside the capsules.
    if (pillMask > 0.01) {
        float4 fg = float4(foregroundTex.sample(linSampler, in.uv));
        float3 fgComposited = fg.rgb + outRGB * (1.0 - fg.a);
        outRGB = mix(outRGB, fgComposited, pillMask);
    }

    return half4(half3(clamp(outRGB, 0.0, 1.0)), 1.0h);
}

// MARK: - Pass 3: Crystal-Clear Snell's Law Liquid Loupe Presentation (Exact 1:1 `liquid-nav`)

static inline float3 sampleDispersedChannel(
    texture2d<half> tex,
    sampler s,
    float2 pt,
    float2 dir,
    float dispPt,
    float wallCurve,
    float2 stripSize
) {
    float2 uv0 = clamp((pt + dir * dispPt) / stripSize, float2(0.0), float2(1.0));
    if (wallCurve <= 0.02 || dispPt <= 0.25) {
        return float3(tex.sample(s, uv0).rgb);
    }
    float spread = clamp(wallCurve * 0.9, 0.20, 1.0);
    float2 uv1 = clamp((pt + dir * (dispPt - spread)) / stripSize, float2(0.0), float2(1.0));
    float2 uv2 = clamp((pt + dir * (dispPt + spread)) / stripSize, float2(0.0), float2(1.0));
    return float3(tex.sample(s, uv0).rgb) * 0.50
         + float3(tex.sample(s, uv1).rgb) * 0.25
         + float3(tex.sample(s, uv2).rgb) * 0.25;
}

fragment half4 liquidLoupePresentFragment(
    VertexOut in [[stage_in]],
    texture2d<half> compositedTex [[texture(0)]],
    constant LiquidDockUniforms& uniforms [[buffer(0)]]
) {
    constexpr sampler linSampler(coord::normalized, address::clamp_to_edge, filter::linear);

    float2 stripSize = max(uniforms.stripAndBlur.xy, float2(1.0));
    float2 pt = in.uv * stripSize;
    float overLight = uniforms.opticsB.z;

    // 1. Native 120Hz UIVisualEffectView pills render the resting/scrolling Nav Bar & Mini-Player glass;
    //    Metal renders ONLY the overflowing 114x80 Snell's Law Liquid Loupe & its drop shadow on top!
    float morph = clamp(uniforms.opticsA.w, 0.0, 1.0);
    if (morph <= 0.002) {
        return half4(0.0);
    }

    float2 loupeCenter = uniforms.loupeGeom.xy;
    float sx = max(uniforms.loupeGeom.z, 0.05);
    float sy = max(uniforms.loupeGeom.w, 0.05);
    float2 rel = pt - loupeCenter;

    // Quick reject outside loupe + full drop shadow tail (zero rectangular cutoff)
    if (abs(rel.x) > 57.0 * sx + 48.0 || abs(rel.y) > 40.0 * sy + 72.0) {
        return half4(0.0);
    }

    // Canonical 114x80 capsule space (exact `liquid-nav` generateLiquidLoupeMap)
    float2 p = float2(rel.x / sx, rel.y / sy);
    const float halfW = 57.0;
    const float halfH = 40.0;
    const float radius = 40.0;
    const float innerHalfW = 17.0;

    float qx = max(abs(p.x) - innerHalfW, 0.0);
    float distSpine = length(float2(qx, p.y));
    float signedDist = distSpine - radius;

    // Grounded drop shadow (`0 14 34 black 0.42`, `0 2 10 black 0.24`)
    float pyFar = (rel.y - 11.0) / sy;
    float sdFar = length(float2(qx, pyFar)) - radius;
    float pyNear = (rel.y - 2.0) / sy;
    float sdNear = length(float2(qx, pyNear)) - radius;
    float shScale = (overLight > 0.5) ? 0.36 : 1.0;
    float shA = clamp(
        (exp(-max(sdFar, 0.0) / 14.0) * 0.36 + exp(-max(sdNear, 0.0) / 4.5) * 0.20) * morph * shScale,
        0.0,
        0.54
    );

    if (signedDist > 0.75) {
        return half4(0.0h, 0.0h, 0.0h, half(shA));
    }

    // Exact Snell's Law curved bezel refraction (`bezelWidth = 20%`, flat center dome = ZERO distortion!)
    float distEdge = max(0.0, -signedDist);
    float bezelPt = max(6.0, radius * (uniforms.opticsA.z / 100.0));
    float wallCurve = 0.0;
    float2 dxdy = float2(0.0);

    if (distEdge < bezelPt) {
        float t = clamp(1.0 - distEdge / bezelPt, 0.0, 1.0);
        wallCurve = pow(t, 1.35) * min(1.0, distEdge / 1.25);
        float safeSpine = max(distSpine, 0.0001);
        float signX = (p.x > 0.0) ? 1.0 : ((p.x < 0.0) ? -1.0 : 0.0);
        float2 outVec = float2((signX * qx) / safeSpine, p.y / safeSpine);
        dxdy = -outVec * wallCurve;
    }

    // Exact W3C feDisplacementMap RGB Chromatic Dispersion scale (`refraction = 13`, `chromatic = 6`)
    float refraction = uniforms.opticsA.x;
    float chromatic = uniforms.opticsA.y;
    float dispR = (refraction + chromatic) * 0.5;
    float dispG = refraction * 0.5;
    float dispB = max(0.0, refraction - chromatic) * 0.5;

    float2 dir = float2(dxdy.x * sx, dxdy.y * sy);
    float rCh = sampleDispersedChannel(compositedTex, linSampler, pt, dir, dispR, wallCurve, stripSize).r;
    float gCh = sampleDispersedChannel(compositedTex, linSampler, pt, dir, dispG, wallCurve, stripSize).g;
    float bCh = sampleDispersedChannel(compositedTex, linSampler, pt, dir, dispB, wallCurve, stripSize).b;
    float3 rgb = float3(rCh, gCh, bCh);

    // Exact CSS `.ios-liquid-loupe` optical color grade:
    // `saturate(150%) brightness(1.06) contrast(1.05)` — ZERO milky grey fill!
    rgb = applySaturation(rgb, 1.50);
    rgb *= 1.06;
    rgb = (rgb - 0.5) * 1.05 + 0.5;
    rgb = clamp(rgb, 0.0, 1.0);

    // Exact `.loupe-specular-rim` delicate top white & bottom cyan optical glints
    float nx = clamp((p.x + halfW) / (2.0 * halfW), 0.0, 1.0);
    float ny = clamp((p.y + halfH) / (2.0 * halfH), 0.0, 1.0);

    float topD = length(float2((nx - 0.5) / 0.45, (ny - 0.04) / 0.24));
    float topGlow = pow(clamp(1.0 - topD / 0.60, 0.0, 1.0), 1.5) * ((overLight > 0.5) ? 0.22 : 0.16);
    rgb = mix(rgb, float3(1.0), topGlow);

    float botD = length(float2((nx - 0.5) / 0.425, (ny - 0.96) / 0.21));
    float botGlow = pow(clamp(1.0 - botD / 0.55, 0.0, 1.0), 1.5) * 0.10;
    float3 cyanBounce = float3(200.0 / 255.0, 235.0 / 255.0, 1.0);
    rgb = mix(rgb, cyanBounce, botGlow);

    // Subtle inset edge shadow (`inset 0 0 6px rgba(0,0,0,0.18)`)
    float insetDark = exp(-distEdge / 3.2) * ((overLight > 0.5) ? 0.06 : 0.14);
    rgb *= (1.0 - insetDark);

    // Crisp 1px 145deg specular rim (`.loupe-specular-rim::after`)
    float edgeMask = clamp((0.75 - signedDist) / 1.4, 0.0, 1.0);
    float rimMask = clamp((1.35 - distEdge) / 0.8, 0.0, 1.0) * edgeMask;
    if (rimMask > 0.001) {
        float diag = clamp(nx * 0.57 + ny * 0.82, 0.0, 1.0);
        float rimA = (overLight > 0.5)
            ? sampleRimCurve(diag, 0.94, 0.52, 0.34, 0.52, 0.92)
            : sampleRimCurve(diag, 0.76, 0.40, 0.30, 0.42, 0.72);
        rgb = mix(rgb, float3(1.0), rimA * rimMask);
    }

    float blend = clamp(edgeMask * morph, 0.0, 1.0);
    float outA = clamp(blend + shA * (1.0 - blend), 0.0, 1.0);
    float4 finalPremul = float4(clamp(rgb, 0.0, 1.0) * blend, outA);
    return half4(finalPremul);
}
