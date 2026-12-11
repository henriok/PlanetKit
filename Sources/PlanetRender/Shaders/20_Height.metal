// Terrain height composition for solid bodies.
#include <metal_stdlib>
using namespace metal;

// lodOctaves grows with patch depth, so zooming adds detail indefinitely.
// Returns (height, coarse height): the coarse value uses `coarseOctaves`, the
// detail of the parent patch, so the renderer can morph between levels.
inline float2 terrainHeightPair(float3 p, constant PlanetParams &P, constant Plate *plates, device const FieldCell *F, int lodOctaves, int coarseOctaves) {
    float3 s = P.seedOffset;
    float h;
    if (P.plateCount > 0) {
        TectonicSample t = tectonics(p, plates, P.plateCount, s);
        // Continents sit high, ocean floor low; waterLevel decides what floods.
        float base = mix(-0.55, 0.12, t.continental) + t.baseOffset;
        // Mountain ranges along converging borders, rift valleys on diverging ones.
        float border = exp(-t.boundary * 22.0);
        float uplift = max(t.convergence, 0.0) * border;
        float rift = max(-t.convergence, 0.0) * border;
        float ranges = ridged(p * 9.0 + s, 6) * uplift * 1.4;
        // Plate history: a moving continent is pushed up and crumpled along
        // its leading edge (young cordillera, like the Andes) and thins
        // into broad shelves and lowland at its trailing edge (passive margin).
        float lead = clamp(t.leading * 1.6, -1.0, 1.0) * t.continental;
        base += lead * 0.08;
        float front = saturate(lead) * exp(-t.boundary * 9.0);
        ranges += ridged(p * 7.0 + s + 2.3, 6) * front * 0.55;
        // Ancient sutures: worn ranges where continents once welded together,
        // wandering through plate interiors (Urals, Appalachians).
        float suture = 1.0 - abs(fbm(p * 1.6 + s + 9.1, 4) * 2.0);
        suture = pow(saturate(suture), 6.0) * t.continental * saturate(t.boundary * 8.0);
        ranges += ridged(p * 6.0 + s + 4.4, 5) * suture * 0.3;
        // Old, eroded highlands inside continents.
        float hills = ridged(p * 5.0 + s + 5.0, 5) * 0.18 * t.continental;
        h = base + ranges + hills - rift * 0.25 + fbm(p * 3.0 + s, 4) * 0.12;
        // Global layer: valleys cut by simulated rivers (eroded minus raw height).
        // Faded out near sea level: the field is coarse (~25 km) and would
        // otherwise flatten and blur the fractal coastline into a flooded band.
        float above0 = h - P.waterLevel;
        h += sampleField(p, F, P.fieldN).dh * smoothstep(0.02, 0.12, above0);
    } else {
        h = fbm(p * 2.0 + s, 5) * 0.3;
    }
    // Fractal amplification: detail octaves beyond the global layer.
    // Ridged noise keeps valleys and crests sharp at every scale.
    float3 w = p + 0.02 * float3(gnoise(p * 40 + s), gnoise(p * 40 + s + 3.1), gnoise(p * 40 + s + 6.7));
    float detail = 0, amp = 0.05, freq = 60.0, coarseDetail = 0;
    float roughness = 0.4 + 0.6 * saturate(h * 2.0);   // mountains rougher than plains
    for (int i = 0; i < lodOctaves; i++) {
        float n = 1.0 - abs(gnoise(w * freq + s + float(i) * 13.0));
        if (i == coarseOctaves) coarseDetail = detail;
        detail += (n * n - 0.4) * amp * roughness;
        freq *= 2.07; amp *= 0.5;
    }
    if (coarseOctaves >= lodOctaves) coarseDetail = detail;
    float hc = h + coarseDetail;
    h += detail;
    if (P.craterDensity > 0.001) {
        int co = min(lodOctaves / 2 + 2, 7), cc = min(coarseOctaves / 2 + 2, 7);
        float cr = craters(p, P.craterDensity, s, co) * 0.5;
        h += cr;
        hc += cc == co ? cr : craters(p, P.craterDensity, s, cc) * 0.5;
    }
    return float2(h, hc);
}

inline float terrainHeight(float3 p, constant PlanetParams &P, constant Plate *plates, device const FieldCell *F, int lodOctaves) {
    return terrainHeightPair(p, P, plates, F, lodOctaves, lodOctaves).x;
}

inline float cloudDensity(float3 dir, constant PlanetParams &P, int octaves = 7) {
    float3 s = P.seedOffset;
    float lat = dir.y;
    // Cyclones: swirl the lookup around a few seeded centres.
    float3 q = dir;
    for (int i = 0; i < 4; i++) {
        float3 c = normalize(hashVec(int3(i, 17, int(P.seedOffset.x * 7.0))));
        float d = length(dir - c);
        float a = 3.5 * exp(-d * d * 30.0) * sign(c.y + 0.0001);
        float ca = cos(a), sa = sin(a);
        float3 r = q - c * dot(q, c);
        q = c * dot(q, c) + r * ca + cross(c, r) * sa;
    }
    float3 w = q * 3.0 + 0.4 * float3(fbm(q * 2.0 + s, 4), fbm(q * 2.0 + s + 5.2, 4), 0);
    // Streaky in the trade wind belts, puffy elsewhere.
    float3 stretch = float3(1.0, 2.5 - abs(lat) * 1.5, 1.0);
    float n = fbm(w * stretch + s, octaves) * 0.5 + 0.5;
    float belt = 0.85 + 0.25 * cos(lat * 6.2);  // ITCZ and mid-latitude storm tracks
    float cov = P.cloudCoverage;
    // Threshold chosen so the covered fraction roughly follows `cov`.
    float thr = mix(0.78, 0.30, cov);
    return smoothstep(thr, thr + 0.12, n * belt);
}

