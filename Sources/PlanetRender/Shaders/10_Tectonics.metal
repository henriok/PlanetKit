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

// Maria: a few giant, ancient impact basins on airless rocky bodies, flooded
// by dark basalt to a flat level that spills into neighbouring lows. How much
// a body has is random per seed (none ... Moon-like nearside). Returns
// (height offset in radii, basalt fraction 0...1). Lava fill also hides older
// craters, which the caller fades with (1 - fraction).
inline float2 maria(float3 p, float3 seed, float amount) {
    if (amount <= 0.0) return float2(0);
    // Favoured hemisphere, like the Moon's nearside.
    float3 near = normalize(hashVec(int3(int(seed.x * 3.0), 51, 7)) + 1e-4);
    float depthSum = 0;
    for (int i = 0; i < 9; i++) {
        float3 c = normalize(hashVec(int3(int(seed.y * 5.0) + i, 23, 91)) + near * (0.6 * amount) + 1e-4);
        uint hv = hash3(int3(i, int(seed.z * 11.0), 5));
        if (float(hv & 255u) / 255.0 > amount * 1.6) continue;
        float r = 0.14 + 0.32 * float((hv >> 8) & 255u) / 255.0;   // radians: ~250-800 km on the Moon
        float d = acos(clamp(dot(p, c), -1.0, 1.0)) / r;
        // Wide, shallow, old: no sharp rim left, only a broad bowl.
        depthSum += -0.006 * (1.0 - smoothstep(0.0, 1.25, d)) * (1.0 + 0.6 * float((hv >> 16) & 255u) / 255.0);
    }
    // Basalt level: the bowl floods to a fraction of its depth; lobate,
    // fractal shoreline from noise on the fill level.
    float edge = fbm(p * 14.0 + seed + 61.0, 5) * 0.0012 + fbm(p * 60.0 + seed, 3) * 0.0003;
    float fill = -0.0018 * (0.6 + amount);
    float frac = smoothstep(0.0, 0.0006, fill - depthSum - edge);
    // Lava surface sits at the fill level, gently wrinkled (wrinkle ridges).
    float wrinkle = (1.0 - abs(gnoise(p * 45.0 + seed + 3.0))) * 0.00012;
    float surface = mix(depthSum, max(depthSum, fill + wrinkle), frac);
    return float2(surface, frac);
}

// How much mare a body has: only airless, dry, dark-rock bodies (not icy
// moons); random per seed, about a third none, the rest up to Moon-like.
inline float mariaAmount(constant PlanetParams &P) {
    float rockLum = dot(P.rockColor, float3(0.3, 0.5, 0.2));
    if (P.kind != 0 || P.craterDensity <= 0.001 || P.atmoDensity >= 0.05 || P.waterLevel > -1.0 || rockLum >= 0.45) return 0;
    float3 s = P.seedOffset;
    float u = float(hash3(int3(int(s.x * 13.0), int(s.y * 7.0), 77)) & 1023u) / 1023.0;
    return saturate((u - 0.3) / 0.7);
}

// Io-like volcanism: scattered paterae (flat-floored calderas, often with a
// dark lava lake), resurfaced plains and plume deposit rings. Returns
// (height offset in radii, caldera 0...1, plume ring 0...1, hot spot 0...1).
inline float4 volcanoes(float3 p, float3 seed, float amount) {
    if (amount <= 0.0) return float4(0);
    float h = 0, cal = 0, ring = 0, hot = 0;
    float scale = 7.0;
    for (int l = 0; l < 2; l++) {
        float3 c = p * scale + seed + 41.0;
        int3 cell = int3(floor(c));
        for (int dz = -1; dz <= 1; dz++)
        for (int dy = -1; dy <= 1; dy++)
        for (int dx = -1; dx <= 1; dx++) {
            int3 k = cell + int3(dx, dy, dz);
            uint hv = hash3(k + int3(l * 57 + 300));
            if (float(hv & 255u) / 255.0 > amount * 0.75) continue;
            float3 centre = float3(k) + 0.5 + 0.4 * hashVec(k + int3(19));
            float3 off = c - centre;
            float lr = length(off);
            if (lr > 1.0) continue;
            float window = 1.0 - smoothstep(0.7, 1.0, lr);
            float r = 0.06 + 0.12 * float((hv >> 8) & 255u) / 255.0;
            // Irregular, scalloped caldera outline.
            float edge = 1.0 + 0.25 * gnoise(normalize(off + 1e-5) * 3.0 + float3(k));
            float d = lr / (r * edge);
            float pit = 1.0 - smoothstep(0.85, 1.0, d);
            h -= pit * r / scale * 0.05 * window;
            cal = max(cal, pit * window);
            // Plume deposit: a broad pale ring several caldera radii out.
            float active = float((hv >> 16) & 255u) / 255.0;
            if (active > 0.55) {
                float pr = d / 5.0;
                ring = max(ring, exp(-pow((pr - 1.0) * 3.0, 2.0)) * window * (active - 0.55) * 2.2);
                hot = max(hot, pit * window * smoothstep(0.55, 0.9, active));
            }
        }
        scale *= 2.6;
    }
    return float4(h, cal, saturate(ring), hot);
}

// Multi-scale impact craters. Each level has 2.7x smaller craters on a 2.7x
// finer lattice, so counts grow ~7x per level: N(>D) ∝ D^-2, like real
// cratered surfaces. Depth follows crater size (not mountain height): small
// craters are deep bowls (depth/diameter ~0.2), large ones complex, shallow,
// flat-floored with a central peak. Old craters are worn; young ones are
// bright with ejecta rays. Height in radii; `bright` receives the albedo cue.
inline float craters(float3 p, float density, float3 seed, int levels, float radiusKm, thread float &bright) {
    float h = 0;
    float scale = 3.0;
    bright = 0;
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
            float3 off = c - centre;
            float d = length(off) / r;
            // Centres beyond the 3x3x3 search lie >= 1.1 lattice units away, so
            // every crater must fade to zero by 1.0 or it would leave a step.
            float lr = length(off);
            if (lr > 1.0) continue;
            float window = 1.0 - smoothstep(0.7, 1.0, lr);
            float rRad = r / scale;                  // crater radius in planet radii
            float rKm = rRad * radiusKm;
            float age = float((hv >> 16) & 255u) / 255.0;   // 0 young ... 1 old
            float complexity = smoothstep(4.0, 20.0, rKm);
            float depth = rRad * 0.4 / (1.0 + rKm / 8.0) * (1.0 - 0.6 * age);
            // Bowl, flattened into a floor for complex craters.
            float bowl = 0.0;
            if (d < 1.0) {
                float b = d * d - 1.0;
                bowl = max(b, -1.0 + 0.55 * complexity);
                bowl += complexity * 0.35 * exp(-pow(d / 0.15, 2.0));   // central peak
            }
            float rimW = mix(3.2, 2.0, age);
            float rim = exp(-pow((d - 1.0) * rimW, 2.0)) * 0.35 * (1.0 - 0.5 * age);
            // Ejecta blanket: continuous at the rim (no step inside the bowl).
            float ejecta = 0.08 * (d > 1.0 ? exp(-(d - 1.0) * 2.5) : 1.0);
            h += (bowl + rim + ejecta) * depth * window;
            // Albedo: fresh ejecta blanket and rays fade with age.
            float young = saturate(1.0 - age * 3.0);
            if (young > 0.0 && d > 0.8) {
                float ray = gnoise(normalize(off) * 9.0 + float3(k)) * 0.5 + 0.5;
                ray = pow(saturate(ray), 4.0) * 3.0;
                float reach = exp(-(d - 1.0) / 1.6) * window;
                bright += young * (ray * reach + 0.6 * exp(-(d - 1.0) * 3.0) * window);
            }
            if (d < 1.0) bright += young * 0.3;
        }
        scale *= 2.7;
    }
    return h;
}
