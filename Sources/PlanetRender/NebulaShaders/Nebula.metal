#include <metal_stdlib>
using namespace metal;

// Emission nebulae (#73, #111): planetary nebulae and supernova remnants
// ray-marched as optically thin gas. Density from a shape mode times 3D
// noise; ions layered by radius as in photoionised shells ([O III] inside,
// Hα and [N II] outside), synchrotron glow filling a wind nebula. Units:
// nebula outer radius = 1. Linear HDR out.

struct NebParams {
    float4x4 invViewProj;
    float3 camPos;
    int shape;              // 0 shell, 1 ring, 2 bipolar, 3 filaments, 4 wind nebula
    float3 axis;            // symmetry axis (unit)
    float thickness;
    float hAlpha;
    float nitrogen;
    float oxygen;
    float synchrotron;
    float turbulence;
    float scale;            // display expansion (1 … 1.25)
    float time;
    float exposure;
    float3 starColor;
    float starSize;         // angular core size factor (0 = none)
    float seed;
    int steps;
    float pad0;
    float pad1;
};

struct NebOut { float4 position [[position]]; float2 ndc; };

vertex NebOut nebVertex(uint vid [[vertex_id]]) {
    float2 p = float2((vid << 1) & 2, vid & 2) * 2.0 - 1.0;
    NebOut o; o.position = float4(p, 0, 1); o.ndc = p;
    return o;
}

inline float nHash(float3 p) {
    p = fract(p * 0.1031); p += dot(p, p.yzx + 33.33);
    return fract((p.x + p.y) * p.z);
}

inline float nNoise(float3 x) {
    float3 i = floor(x), f = fract(x);
    f = f * f * (3.0 - 2.0 * f);
    return mix(mix(mix(nHash(i), nHash(i + float3(1, 0, 0)), f.x), mix(nHash(i + float3(0, 1, 0)), nHash(i + float3(1, 1, 0)), f.x), f.y),
               mix(mix(nHash(i + float3(0, 0, 1)), nHash(i + float3(1, 0, 1)), f.x), mix(nHash(i + float3(0, 1, 1)), nHash(i + float3(1, 1, 1)), f.x), f.y), f.z);
}

inline float nFbm(float3 p) {
    float a = 0.5, s = 0.0;
    for (int i = 0; i < 5; i++) { s += a * nNoise(p); p = p * 2.03 + 17.1; a *= 0.5; }
    return s;
}

// Ridged noise: thin sheets where the noise crosses 0.5 (filaments).
inline float nRidge(float3 p) {
    float a = 0.5, s = 0.0;
    for (int i = 0; i < 4; i++) { s += a * (1.0 - abs(nNoise(p) * 2.0 - 1.0)); p = p * 2.1 + 5.3; a *= 0.5; }
    return s;
}

inline float3 nStarfield(float3 d) {
    d = normalize(d);
    float3 col = float3(0.006, 0.007, 0.012);
    float h = nHash(floor(d * 480.0));
    if (h > 0.993) col += float3(0.9, 0.92, 1.0) * pow((h - 0.993) / 0.007, 3.0) * 1.6;
    return col;
}

// Density 0 … ~1 and normalised radius u (0 centre … 1 outer edge of the
// emitting layer) at p, for the shape. `along` is the axis coordinate.
// Cheap conservative test (#148): false where the shape's density is below
// about 1e-3 whatever the noise does, so the march skips the noise there.
inline bool nebMayEmit(float3 p, constant NebParams &P) {
    float r = length(p);
    if (r > 1.35) return false;
    float th = P.thickness;
    float z = dot(p, P.axis);
    float rho = length(p - P.axis * z);
    if (P.shape == 0) {                         // noise moves the shell by ≤ 0.125·turbulence
        return abs(r - (1.0 - th * 0.5)) - 0.125 * P.turbulence < 1.35 * th;
    } else if (P.shape == 1) {
        float R0 = 1.0 - th * 0.5;
        float tor = length(float2(rho - R0 * 0.9, z * 1.6));
        return tor < 1.45 * th || abs(r - R0) < 1.6 * th;
    } else if (P.shape == 2) {
        float cz = abs(z) / max(r, 1e-3);
        float rr = r / mix(0.25, 1.0, pow(cz, 0.7));
        return (abs(rr - (1.0 - th * 0.5)) < 1.6 * th && cz > 0.05)
            || length(float2(rho - 0.18, z * 2.5)) < 0.21;
    } else if (P.shape == 3) {                  // noise moves the shell by ≤ 0.15
        return abs(r - 0.85) - 0.15 < 2.9 * (th + 0.12);
    } else {
        float ell = length(p - P.axis * z * 0.3);
        return ell > 0.35 && ell < 1.0;
    }
}

inline float nebDensity(float3 p, constant NebParams &P, thread float &u) {
    float r = length(p);
    float z = dot(p, P.axis);
    float rho = length(p - P.axis * z);         // distance from the axis
    float th = P.thickness;
    u = saturate(r);
    // Cheap factors first (#148): the torn gaps of the filament web and the
    // cage envelope of the wind nebula are zero over much of the volume.
    float pre = 1.0;
    if (P.shape == 3) {
        pre = smoothstep(0.3, 0.55, nNoise(p * 1.3 + P.seed * 0.7));
        if (pre <= 0.0) return 0.0;
        pre *= pow(saturate(nRidge(p * 3.0 + P.seed) - 0.35) * 1.6, 3.0);
        if (pre <= 0.0) return 0.0;
    } else if (P.shape == 4) {
        float ell = length(p - P.axis * z * 0.3);
        pre = smoothstep(1.0, 0.75, ell) * smoothstep(0.35, 0.8, ell);
        u = saturate(ell);
        if (pre <= 0.0) return 0.0;
        pre *= pow(saturate(nRidge(p * 4.0 + P.seed) - 0.4) * 1.7, 3.0);
        if (pre <= 0.0) return 0.0;
    }
    float3 q = p * 2.2 + P.seed;
    float n = nFbm(q);
    float clump = mix(1.0, smoothstep(0.35, 0.75, n) * 1.8, P.turbulence);
    float d = 0.0;
    if (P.shape == 0) {                         // shell
        float rr = r + (n - 0.5) * 0.25 * P.turbulence;
        d = exp(-pow((rr - (1.0 - th * 0.5)) / (th * 0.5), 2.0));
        u = saturate((rr - (1.0 - th)) / th);
    } else if (P.shape == 1) {                  // ring: torus round the axis + faint caps
        float R0 = 1.0 - th * 0.5;
        float tor = length(float2(rho - R0 * 0.9, z * 1.6));
        d = exp(-pow(tor / (th * 0.55), 2.0));
        d += 0.18 * exp(-pow((r - R0) / (th * 0.6), 2.0)) * smoothstep(0.2, 0.9, abs(z) / max(r, 1e-3));
        u = saturate((rho - (R0 * 0.9 - th * 0.55)) / (th * 1.1));
    } else if (P.shape == 2) {                  // bipolar: two lobes, pinched waist
        float cz = abs(z) / max(r, 1e-3);
        float lobeR = mix(0.25, 1.0, pow(cz, 0.7));     // radius of the lobe surface
        float rr = r / lobeR;
        d = exp(-pow((rr - (1.0 - th * 0.5)) / (th * 0.6), 2.0)) * smoothstep(0.05, 0.3, cz);
        // Dense dusty waist torus.
        d += 0.6 * exp(-pow(length(float2(rho - 0.18, z * 2.5)) / 0.08, 2.0));
        u = saturate(rr);
    } else if (P.shape == 3) {                  // filaments: torn web on a shell
        float rr = r + (n - 0.5) * 0.3;
        float shell = exp(-pow((rr - 0.85) / (th + 0.12), 2.0));
        d = shell * 2.0 * pre;                  // pre: torn gaps × ridged web
        u = saturate(nNoise(p * 0.9 + 3.0) * 1.4 - 0.2);   // ions in separate bands
    } else {                                    // wind nebula: filament cage, elongated along the axis
        d = pre * 1.2;
    }
    return max(d, 0.0) * clump * smoothstep(1.35, 1.0, r);
}

fragment float4 nebFragment(NebOut in [[stage_in]], constant NebParams &P [[buffer(0)]]) {
    float4 w = P.invViewProj * float4(in.ndc, 0.5, 1.0);
    float3 rd = normalize(w.xyz / w.w - P.camPos);
    float3 ro = P.camPos / P.scale;             // expansion: shrink the camera instead
    float bound = 1.4;
    float b = dot(ro, rd), disc = b * b - (dot(ro, ro) - bound * bound);
    float3 acc = float3(0);
    // Line colours (linear): Hα red, [N II] deeper red-magenta, [O III] teal.
    const float3 cHa = float3(1.0, 0.12, 0.16), cN = float3(0.85, 0.06, 0.28), cO = float3(0.1, 0.85, 0.72);
    const float3 cSyn = float3(0.55, 0.7, 1.0);
    if (disc > 0.0) {
        float t0 = max(-b - sqrt(disc), 0.0), t1 = -b + sqrt(disc);
        int n = clamp(P.steps, 24, 256);
        float dt = (t1 - t0) / float(n);
        // Jitter the start to trade banding for fine noise.
        float t = t0 + dt * nHash(float3(in.ndc * 913.0, P.time * 0.0));
        for (int i = 0; i < n; i++, t += dt) {
            float3 p = ro + rd * t;
            float3 e = float3(0);
            if (nebMayEmit(p, P)) {
                float u;
                float d = nebDensity(p, P, u);
                // Ionisation layers: O III where the gas is hottest (inner),
                // H and N II toward the ionisation front (outer).
                float o3 = P.oxygen * (1.0 - smoothstep(0.25, 0.75, u));
                float ha = P.hAlpha * smoothstep(0.2, 0.7, u);
                float n2 = P.nitrogen * smoothstep(0.55, 0.95, u);
                e = (cO * o3 + cHa * ha + cN * n2) * d;
            }
            if (P.synchrotron > 0.0) {
                // Smooth diffuse glow filling the inside (wind nebula, remnants).
                // Skip the noise where the envelope is negligible (#148).
                float r = length(p);
                float env = exp(-r * r / (P.shape == 4 ? 0.35 : 0.15));
                if (env > 2e-3) {
                    float fill = env * (0.6 + 0.4 * nFbm(p * 3.0 + 11.0));
                    e += cSyn * P.synchrotron * fill * 0.22;
                }
            }
            acc += e * dt * 2.4;
        }
    }
    // Central star: a small hot point (white dwarf, neutron star).
    if (P.starSize > 0.0) {
        float3 toC = -ro;
        float along = dot(toC, rd);
        if (along > 0.0) {
            float miss = length(toC - rd * along) / max(along, 1e-3);
            float core = exp(-pow(miss / (P.starSize * 0.004), 2.0)) * 30.0
                       + exp(-miss / (P.starSize * 0.02)) * 0.4;
            acc += P.starColor * core;
        }
    }
    acc += nStarfield(rd);
    return float4(acc * P.exposure, 1.0);
}
