// Terrain height: simplified plate tectonics (global layer) plus fractal
// amplification (local layer). Returns height in normalised units where 1.0
// equals the peak mountain height.
#include <metal_stdlib>
using namespace metal;

struct Plate {
    float4 centre;   // xyz unit vector, w = 1 continental, 0 oceanic
    float4 motion;   // xyz tangent motion, w = base elevation offset
};

struct TectonicSample {
    float boundary;     // 0 at a plate boundary, grows inside plates
    float convergence;  // >0 colliding, <0 rifting
    float continental;  // 0..1 blended crust type
    float baseOffset;
};

inline TectonicSample tectonics(float3 p, constant Plate *plates, int count, float3 seed) {
    // Warp the lookup so plate borders become irregular coastlines.
    float3 q = p + 0.18 * float3(fbm(p * 2.0 + seed, 5), fbm(p * 2.0 + seed + 11.3, 5), fbm(p * 2.0 + seed + 23.9, 5));
    float d1 = 1e9, d2 = 1e9; int i1 = 0, i2 = 0;
    for (int i = 0; i < count; i++) {
        float d = 1.0 - dot(q, plates[i].centre.xyz);
        if (d < d1) { d2 = d1; i2 = i1; d1 = d; i1 = i; }
        else if (d < d2) { d2 = d; i2 = i; }
    }
    TectonicSample s;
    s.boundary = d2 - d1;
    float3 n = normalize(plates[i2].centre.xyz - plates[i1].centre.xyz);
    s.convergence = dot(plates[i1].motion.xyz - plates[i2].motion.xyz, n);
    // Blend crust type across the border so shelves form instead of cliffs.
    float t = smoothstep(0.0, 0.06, s.boundary);
    float c1 = plates[i1].centre.w, c2 = plates[i2].centre.w;
    s.continental = mix(0.5 * (c1 + c2), c1, t);
    s.baseOffset = plates[i1].motion.w;
    return s;
}

// Multi-scale impact craters: bowl, raised rim and faint ejecta.
inline float craters(float3 p, float density, float3 seed, int levels) {
    float h = 0;
    float scale = 3.0;
    for (int l = 0; l < levels; l++) {
        float3 c = p * scale + seed;
        int3 cell = int3(floor(c));
        for (int dz = -1; dz <= 1; dz++)
        for (int dy = -1; dy <= 1; dy++)
        for (int dx = -1; dx <= 1; dx++) {
            int3 k = cell + int3(dx, dy, dz);
            uint hv = hash3(k + int3(l * 101));
            if (float(hv & 255u) / 255.0 > density) continue;
            float3 centre = float3(k) + 0.5 + 0.4 * hashVec(k + int3(7));
            float r = 0.15 + 0.3 * float((hv >> 8) & 255u) / 255.0;
            float d = length(c - centre) / r;
            if (d > 2.2) continue;
            float bowl = d < 1.0 ? (d * d - 1.0) : 0.0;
            float rim = exp(-pow((d - 1.0) * 3.2, 2.0)) * 0.35;
            float ejecta = d > 1.0 ? 0.08 * exp(-(d - 1.0) * 2.5) : 0.0;
            h += (bowl + rim + ejecta) * 0.6 / scale;
        }
        scale *= 2.7;
    }
    return h;
}
