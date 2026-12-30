#include <metal_stdlib>
using namespace metal;

// Final render photo (#159): volumetric clouds. A cloud deck 1–12 km up with
// density from the climate-driven coverage pattern (cloudDensity, all octaves)
// shaped into cumulus towers in the tropics and flatter decks elsewhere.

struct PhotoCloud { float base, top; };   // radii

inline PhotoCloud photoCloudLayer(constant PlanetParams &P) {
    float R = max(P.radiusKm, 1.0);
    return PhotoCloud{1.0 + 1.0 / R, 1.0 + 12.0 / R};
}

// Density (per km, scaled to per radius by the caller) at point p.
inline float photoCloudDensity(float3 p, PhotoCloud L, constant PlanetParams &P, device const FieldCell *F) {
    if (P.cloudCoverage <= 0.01) return 0.0;
    float r = length(p);
    if (r < L.base || r > L.top) return 0.0;
    float3x3 Rt = transpose(float3x3(P.planetRot[0].xyz, P.planetRot[1].xyz, P.planetRot[2].xyz));
    float3 d = Rt * (p / r);                                  // planet frame: weather follows the ground
    float hgt = (r - L.base) / (L.top - L.base);           // 0…1 in the layer
    float2 wx = photoWeather(d, P, F);
    float cov = wx.x;
    if (cov <= 0.02) return 0.0;
    // Convective towers reach the top; decks and fronts stay in the lower
    // half, with cirrus wisps at the top.
    float ceiling = mix(0.3, 1.0, saturate(wx.y * 1.5 + cov * 0.2));
    float profile = smoothstep(0.0, 0.08, hgt) * (1.0 - smoothstep(ceiling * 0.6, ceiling, hgt));
    // Billows: detail noise eroding edges, finer near the top.
    float3 q = d * P.radiusKm / 6.0 + P.seedOffset;
    float bill = fbm(q, 5) * 0.5 + 0.5;
    float fine = fbm(q * 4.3 + 11.0, 4) * 0.5 + 0.5;
    float dens = saturate(cov * profile - (1.0 - bill) * 0.45 - (1.0 - fine) * 0.2 * hgt);
    // Cirrus: thin streaks at the top where coverage is moderate.
    float cir = smoothstep(0.85, 0.95, hgt) * smoothstep(0.55, 0.75, fbm(d * 40.0 + P.seedOffset + 3.0, 5) * 0.5 + 0.5);
    // Extinction per planet radius / R = per km: real liquid clouds run
    // 20–100 /km in their cores (optical depth 10–50 for a deck).
    return dens * 4.0 + cir * 0.15;   // extinction per km
}
