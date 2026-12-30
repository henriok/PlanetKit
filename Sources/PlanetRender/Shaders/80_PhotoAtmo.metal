#include <metal_stdlib>
using namespace metal;

// Final render photo (#159): physically scaled atmosphere. Real scale heights
// and Earth's scattering coefficients (per km), scaled by the planet's air
// density and tinted by its atmosphere colour; positions in planet radii.

struct PhotoAir {
    float top;        // shell radius (planet radii)
    float hR, hM;     // Rayleigh and Mie scale heights (radii)
    float3 betaR;     // Rayleigh scattering per radius
    float betaM;      // Mie scattering per radius
    float3 betaO;     // ozone absorption per radius (layer at ~25 km)
    float R;          // km per planet radius
};

inline PhotoAir photoAir(constant PlanetParams &P) {
    PhotoAir a;
    float R = max(P.radiusKm, 1.0);
    float dens = P.atmoDensity;
    a.R = R;
    a.hR = 8.0 / R; a.hM = 1.2 / R;
    a.top = 1.0 + 12.0 * a.hR;
    // Earth Rayleigh (1/km) at sea level, nudged towards the authored air colour.
    float3 earth = float3(5.8e-3, 13.5e-3, 33.1e-3);
    float3 tint = P.atmoColor / max(dot(P.atmoColor, float3(0.333)), 1e-3);
    a.betaR = mix(earth, earth * tint, 0.35) * dens * R;
    // Ground-level aerosol extinction ~0.01–0.02 /km (clean continental air):
    // it greys the disc and is why real ocean from orbit is not saturated blue.
    a.betaM = (1.2e-2 + 0.03 * P.haze) * dens * R;
    a.betaO = float3(0.65e-3, 1.88e-3, 0.085e-3) * dens * R;
    return a;
}

inline float2 photoSphere(float3 ro, float3 rd, float r) {
    float b = dot(ro, rd), c = dot(ro, ro) - r * r, h = b * b - c;
    if (h < 0) return float2(1e30, -1e30);
    h = sqrt(h);
    return float2(-b - h, -b + h);
}

// Densities (Rayleigh, Mie, ozone) at radius r.
inline float3 photoDens(float r, PhotoAir a) {
    float h = max(r - 1.0, 0.0);
    float oz = max(0.0, 1.0 - abs(h * a.R - 25.0) / 15.0);
    return float3(exp(-h / a.hR), exp(-h / a.hM), oz);
}

// Transmittance from p towards l to space (0 if the planet blocks it).
inline float3 photoTransSun(float3 p, float3 l, PhotoAir a) {
    float2 g = photoSphere(p, l, 0.9995);
    if (g.x > 0.0 && g.y > g.x) return 0.0;
    float2 t = photoSphere(p, l, a.top);
    float len = max(t.y, 0.0);
    const int N = 12;
    float3 od = 0;
    float dt = len / N;
    for (int i = 0; i < N; i++) {
        float3 d = photoDens(length(p + l * (float(i) + 0.5) * dt), a);
        od += d * dt;
    }
    return exp(-(a.betaR * od.x + a.betaM * 1.1 * od.y + a.betaO * od.z));
}

inline float photoPhaseR(float c) { return 3.0 / (16.0 * M_PI_F) * (1.0 + c * c); }
inline float photoPhaseM(float c, float g) {
    return 3.0 / (8.0 * M_PI_F) * (1 - g * g) * (1 + c * c) / ((2 + g * g) * pow(1 + g * g - 2 * g * c, 1.5));
}

// In-scattered light and transmittance along ro + rd * [t0, t1]. Single
// scattering plus a multiple-scattering term (isotropic, from the local sun
// transmittance), so the limb and twilight are not too dark. `jit` 0…1.
inline float3 photoAirLight(float3 ro, float3 rd, float t0, float t1, float3 l, PhotoAir a,
                            float jit, thread float3 &trans) {
    const int N = 24;
    float dt = (t1 - t0) / N;
    float c = dot(rd, l);
    float pr = photoPhaseR(c), pm = photoPhaseM(c, 0.76);
    float3 od = 0, sum = 0;
    trans = 1.0;
    if (dt <= 0) return 0.0;
    for (int i = 0; i < N; i++) {
        float3 p = ro + rd * (t0 + (float(i) + jit) * dt);
        float3 d = photoDens(length(p), a);
        od += d * dt;
        float3 tv = exp(-(a.betaR * od.x + a.betaM * 1.1 * od.y + a.betaO * od.z));
        float3 ts = photoTransSun(p, l, a);
        float3 sR = a.betaR * d.x, sM = float3(a.betaM * d.y);
        // Multiple scattering: a share of the scattered light re-scatters
        // roughly isotropically (Hillaire-style approximation, one bounce).
        float3 ms = (sR + sM) * 0.25 * (1.0 - exp(-(a.betaR + a.betaM) * a.hR)) / (4.0 * M_PI_F);
        sum += tv * (ts * (sR * pr + sM * pm) + ms * max(dot(normalize(p), l) + 0.2, 0.0)) * dt;
    }
    trans = exp(-(a.betaR * od.x + a.betaM * 1.1 * od.y + a.betaO * od.z));
    return sum;
}
