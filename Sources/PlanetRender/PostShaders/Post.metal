#include <metal_stdlib>
using namespace metal;

// Shared HDR post-processing (#24): bloom from the composited, already
// occluded linear scene, then one exposure + ACES tone map at the end.
// Scene shaders write linear HDR radiance and never tone map themselves.

struct PostParams {
    float exposure;     // linear multiplier (2^EV)
    float threshold;    // bloom threshold in exposed linear units
    float knee;         // soft knee width (fraction of threshold)
    float intensity;    // bloom strength added before tone mapping
    float2 texel;       // 1 / source size
    int tonemap;        // 1: ACES to display, 0: linear passthrough (host owns tone mapping)
    float pad;
};

struct QuadOut { float4 position [[position]]; float2 uv; };

vertex QuadOut postVertex(uint vid [[vertex_id]]) {
    float2 p = float2((vid << 1) & 2, vid & 2);
    QuadOut o;
    o.position = float4(p * 2.0 - 1.0, 0, 1);
    o.uv = float2(p.x, 1.0 - p.y);
    return o;
}

inline float3 postACES(float3 c) {
    return saturate((c * (2.51 * c + 0.03)) / (c * (2.43 * c + 0.59) + 0.14));
}

// Soft-knee bright pass: smooth ramp from threshold·(1−knee) to threshold·(1+knee).
inline float3 brightPass(float3 c, float threshold, float knee) {
    float b = max(c.r, max(c.g, c.b));
    float k = max(threshold * knee, 1e-4);
    float soft = clamp(b - threshold + k, 0.0, 2.0 * k);
    soft = soft * soft / (4.0 * k);
    float w = max(soft, b - threshold) / max(b, 1e-4);
    return c * max(w, 0.0);
}

// First downsample: bright pass + 13-tap filter (Jimenez 2014), with a
// Karis average against fireflies from the tiny, very bright star disc.
fragment float4 bloomPrefilter(QuadOut in [[stage_in]], texture2d<float> src [[texture(0)]],
                               constant PostParams &P [[buffer(0)]]) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float2 t = P.texel;
    float3 acc = 0; float wsum = 0;
    const float2 offs[5] = { float2(0, 0), float2(-1, -1), float2(1, -1), float2(-1, 1), float2(1, 1) };
    for (int i = 0; i < 5; i++) {
        float3 c = src.sample(s, in.uv + offs[i] * t).rgb * P.exposure;
        // A stray non-finite or fp16-max pixel must never seed a bloom blob (#34).
        c = select(c, float3(0), isnan(c) || isinf(c));
        c = min(c, float3(1024.0));
        c = brightPass(c, P.threshold, P.knee);
        float w = 1.0 / (1.0 + max(c.r, max(c.g, c.b)));   // Karis
        acc += c * w; wsum += w;
    }
    return float4(acc / max(wsum, 1e-4), 1);
}

fragment float4 bloomDown(QuadOut in [[stage_in]], texture2d<float> src [[texture(0)]],
                          constant PostParams &P [[buffer(0)]]) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float2 t = P.texel;
    float3 a = src.sample(s, in.uv + t * float2(-2, 2)).rgb, b = src.sample(s, in.uv + t * float2(0, 2)).rgb;
    float3 c = src.sample(s, in.uv + t * float2(2, 2)).rgb,  d = src.sample(s, in.uv + t * float2(-2, 0)).rgb;
    float3 e = src.sample(s, in.uv).rgb,                       f = src.sample(s, in.uv + t * float2(2, 0)).rgb;
    float3 g = src.sample(s, in.uv + t * float2(-2, -2)).rgb, h = src.sample(s, in.uv + t * float2(0, -2)).rgb;
    float3 i = src.sample(s, in.uv + t * float2(2, -2)).rgb;
    float3 j = src.sample(s, in.uv + t * float2(-1, 1)).rgb,  k = src.sample(s, in.uv + t * float2(1, 1)).rgb;
    float3 l = src.sample(s, in.uv + t * float2(-1, -1)).rgb, m = src.sample(s, in.uv + t * float2(1, -1)).rgb;
    float3 o = e * 0.125 + (a + c + g + i) * 0.03125 + (b + d + f + h) * 0.0625 + (j + k + l + m) * 0.125;
    return float4(o, 1);
}

// Tent upsample, blended additively onto the next larger level.
fragment float4 bloomUp(QuadOut in [[stage_in]], texture2d<float> src [[texture(0)]],
                        constant PostParams &P [[buffer(0)]]) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float2 t = P.texel;
    float3 o = src.sample(s, in.uv).rgb * 4.0;
    o += (src.sample(s, in.uv + t * float2(-1, 0)).rgb + src.sample(s, in.uv + t * float2(1, 0)).rgb
        + src.sample(s, in.uv + t * float2(0, -1)).rgb + src.sample(s, in.uv + t * float2(0, 1)).rgb) * 2.0;
    o += src.sample(s, in.uv + t * float2(-1, -1)).rgb + src.sample(s, in.uv + t * float2(1, -1)).rgb
       + src.sample(s, in.uv + t * float2(-1, 1)).rgb + src.sample(s, in.uv + t * float2(1, 1)).rgb;
    return float4(o / 16.0, 1);
}

// Final composite: exposed scene + bloom, then ACES (or linear for a host).
// After tone mapping, ±0.5 LSB of display-space dither hides 8-bit steps in
// smooth gradients (twilight) without adding grain to black.
fragment float4 postComposite(QuadOut in [[stage_in]], texture2d<float> scene [[texture(0)]],
                              texture2d<float> bloom [[texture(1)]], constant PostParams &P [[buffer(0)]]) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float4 sc = scene.sample(s, in.uv);
    float3 c = sc.rgb * P.exposure;
    if (P.intensity > 0) c += bloom.sample(s, in.uv).rgb * P.intensity;
    // Alpha is the scene's coverage; bloom and glows add (premultiplied).
    float a = saturate(sc.a);
    if (P.tonemap == 0) return float4(c, a);
    c = postACES(c);
    float2 px = in.position.xy;
    float dn = fract(52.9829189 * fract(dot(px, float2(0.06711056, 0.00583715)))) - 0.5;
    float3 enc = pow(c, 1.0 / 2.2) + dn / 255.0 * step(1e-4, c);
    return float4(pow(max(enc, 0.0), 2.2), a);
}
