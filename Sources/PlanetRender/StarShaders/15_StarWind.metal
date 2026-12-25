#include <metal_stdlib>
using namespace metal;

// Massive-star winds (#112), layered over the star: red supergiant dust,
// hot supergiant and Wolf-Rayet winds, the WR 104 dust pinwheel. `q` is
// the screen-plane offset from the centre (star radii), `rimR` its length.

// Soft emission of an optically thick wind: falls off ∝ r⁻³ outside the
// limb; inside it covers the disc by exp(−τ) with τ = density / r.
inline float3 windGlow(float rimR, float2 q, constant StarParams &P) {
    if (P.windDensity <= 0.0) return float3(0);
    float r = max(rimR, 1.0);
    float ang = atan2(q.y, q.x);
    // Clumpy streaks flowing outward.
    float flow = snoise(float3(ang * 5.0, r * 2.0 - P.time * P.windSpeed, P.seed)) * 0.5 + 0.5;
    float clump = mix(0.75, 1.25, flow);
    float fall = pow(r, -3.0) * smoothstep(P.windExtent, P.windExtent * 0.5, r);
    float3 hue = mix(P.color, float3(0.75, 0.85, 1.0), 0.35);
    return hue * min(P.windDensity, 1.0) * fall * clump * 0.85;
}

// Dust: a reddish-brown, patchy envelope (red supergiants), seen as
// reflected light and faint thermal glow.
inline float3 dustGlow(float rimR, float2 q, constant StarParams &P) {
    if (P.dust <= 0.0 || P.pinwheel > 0.5) return float3(0);
    float r = max(rimR, 1.0);
    float n = fbm(float3(q * 1.6, P.seed * 0.1));
    float shell = exp(-pow((r - 1.8) / 1.1, 2.0)) * smoothstep(0.35, 0.75, n);
    return float3(0.55, 0.28, 0.14) * P.dust * shell * 0.12;
}

// WR 104 pinwheel: an Archimedean spiral of hot dust from the colliding
// winds, turning once per pinwheelPeriod, seen near face-on.
inline float3 pinwheelGlow(float2 q, constant StarParams &P) {
    if (P.pinwheel < 0.5) return float3(0);
    float r = length(q);
    if (r < 1.2) return float3(0);
    float ang = atan2(q.y, q.x) + 6.2831 * P.time / P.pinwheelPeriod;
    // Spiral: r = a·θ, arm spacing ~ 2.2 star radii (scaled display).
    float a = P.windExtent / 4.5;
    float phase = fract((r / a - ang / 6.2831));
    float arm = exp(-pow((phase - 0.5) / 0.09, 2.0));
    float fade = smoothstep(1.2, 2.2, r) * exp(-r / (P.windExtent * 0.45));
    float clump = 0.7 + 0.6 * snoise(float3(q * 2.0, P.seed));
    return float3(1.0, 0.55, 0.25) * arm * fade * clump * P.dust * 1.4;
}
