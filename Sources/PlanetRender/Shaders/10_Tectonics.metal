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
    float leading;      // >0 on the front of the plate (in its motion direction), <0 at the back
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
    // Every plate property is a soft-min blend over all plates, weighted by
    // distance relative to the nearest. Unlike nearest/second-nearest lookups,
    // this stays continuous where the plate order changes (borders and triple
    // junctions), so no height or colour steps appear when zooming in.
    // k sets the shelf width: at boundary 0.06 the far plate weighs ~2%.
    const float k = 0.015;
    float w[64];
    float wSum = 0, cont = 0, offset = 0, lead = 0;
    for (int i = 0; i < count; i++) {
        float3 c = plates[i].centre.xyz;
        float d = 1.0 - dot(q, c);
        w[i] = exp(-(d - d1) / k);
        wSum += w[i];
        cont += w[i] * plates[i].centre.w;
        offset += w[i] * plates[i].motion.w;
        // Where on its plate the point sits relative to the plate's motion.
        // Unnormalised tangent: grows from 0 at the plate centre, so no singularity.
        float3 t = q - c * dot(q, c);
        lead += w[i] * dot(plates[i].motion.xyz, t) * 2.5;
    }
    s.leading = lead / wSum;
    // Convergence is a property of a plate pair and symmetric in it, so the
    // pair-weighted mean is continuous across borders and triple junctions.
    float conv = 0, pSum = 0;
    for (int i = 0; i < count; i++) {
        for (int j = i + 1; j < count; j++) {
            float pw = w[i] * w[j];
            float3 n = normalize(plates[j].centre.xyz - plates[i].centre.xyz);
            conv += pw * dot(plates[i].motion.xyz - plates[j].motion.xyz, n);
            pSum += pw;
        }
    }
    s.continental = cont / wSum;
    s.baseOffset = offset / wSum;
    // pSum only underflows deep inside a plate, where the border term is ~0.
    s.convergence = pSum > 1e-30 ? conv / pSum : 0.0;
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
