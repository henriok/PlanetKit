// Terrain height composition for solid bodies.
#include <metal_stdlib>
using namespace metal;

// Authored features (#94 step 2), from `FeatureBuffer`: one primitive per
// landmass blob, range segment or region disc. Distances are chords on the
// unit sphere; edges are broken up with noise so they read as natural.
struct FeatureGPU {
    float3 a;
    float radius;
    float3 b;
    float amount;
    float3 color;
    int kind;            // 0 landmass, 1 range, 2 region
};

// Chord distance from p to the segment a-b (a == b: a disc centre).
inline float featureDistance(float3 p, FeatureGPU f) {
    float3 ab = f.b - f.a;
    float t = saturate(dot(p - f.a, ab) / max(dot(ab, ab), 1e-8));
    return length(p - (f.a + ab * t));
}

// Coverage 0...1 of a disc or band primitive with a ragged edge.
inline float featureMask(float3 p, FeatureGPU f, float3 s) {
    float d = featureDistance(p, f);
    if (d > f.radius * 1.6) return 0.0;
    float edge = fbm(p * 7.0 + s + 21.0, 4) * 0.35 + fbm(p * 23.0 + s + 5.0, 3) * 0.12;
    return 1.0 - smoothstep(0.75, 1.05, d / f.radius + edge);
}

// Height with authored landmasses and ranges blended over procedural terrain.
// On ocean worlds with authored land, the land defines the continents: the
// procedural relief stays as texture, its continents are replaced.
inline float applyFeatureHeight(float3 p, float h, constant PlanetParams &P, device const FeatureGPU *feats) {
    if (P.featureCount <= 0) return h;
    float3 s = P.seedOffset;
    float land = 0.0, elev = 0.0, add = 0.0;
    bool authoredLand = false;
    for (int i = 0; i < P.featureCount; i++) {
        FeatureGPU f = feats[i];
        if (f.kind == 0) {
            float m = featureMask(p, f, s);
            if (f.amount > 0.0) { authoredLand = true; if (m > land) { land = m; elev = f.amount; } }
            else add += f.amount * 0.6 * m;
        } else if (f.kind == 1) {
            float d = featureDistance(p, f) / max(f.radius, 1e-5);
            if (d > 1.5) continue;
            float profile = exp(-d * d * 2.2);
            float relief = f.amount > 0.0 ? 0.55 + 0.45 * ridged(p * 40.0 + s + float(i), 4) : 1.0;
            add += f.amount * 0.8 * profile * relief;
        }
    }
    if (authoredLand && P.waterLevel > -1.0) {
        // Sea level is the datum (0) here; the coast lies at mask ~0.5.
        // Procedural relief as texture only: clamped so a procedural ocean
        // floor or plateau under authored land cannot sink or lift it.
        // Lowland a few hundred metres up; `elevation` 1 adds about a
        // kilometre on an Earth-like scale (ranges add the mountains).
        float relief = clamp(h - 0.12, -0.05, 0.35);
        float continent = 0.02 + elev * 0.12 + relief * 0.3;
        float ocean = -0.45 + clamp(h + 0.4, -0.15, 0.15);
        h = mix(ocean, continent, land);
    } else if (authoredLand) {
        h += land * elev * 0.5;
    }
    return h + add;
}

// Authored region tint (biome) over the land colour; 0 coverage when none.
inline float4 featureRegion(float3 p, constant PlanetParams &P, device const FeatureGPU *feats) {
    float4 out = float4(0);
    for (int i = 0; i < P.featureCount; i++) {
        FeatureGPU f = feats[i];
        if (f.kind != 2) continue;
        float m = featureMask(p, f, P.seedOffset + 3.0);
        if (m > out.w) out = float4(f.color, m);
    }
    return out;
}

// lodOctaves grows with patch depth, so zooming adds detail indefinitely.
// Returns (height, coarse height): the coarse value uses `coarseOctaves`, the
// detail of the parent patch, so the renderer can morph between levels.
inline float2 terrainHeightPairB(float3 p, constant PlanetParams &P, constant Plate *plates, device const FieldCell *F,
                                 int lodOctaves, int coarseOctaves, thread float &craterBright, thread float &mareFrac,
                                 device const FeatureGPU *feats) {
    craterBright = 0; mareFrac = 0;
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
        // Desert worlds: sharper, higher crests (no water erosion rounds them off).
        if (P.surfaceStyle == 1) ranges = pow(ranges, 1.4) * 1.5;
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
        // River channels along the simulated drainage: a carved bed that
        // widens downstream; fades out near the coast (estuary) and on peaks.
        if (P.fieldN > 0 && P.waterLevel > -1.0) {
            float2 rv = riverDistance(p, F, P.fieldN, s);
            if (rv.x < 4.0) {
                float bed = 1.0 - smoothstep(0.0, 1.0, rv.x);
                float bank = 1.0 - smoothstep(1.0, 4.0, rv.x);
                float cut = (0.012 + 0.03 * rv.y) * (bed * 0.8 + bank * 0.2);
                h = max(h - cut * smoothstep(0.0, 0.05, above0), min(h, P.waterLevel + 1e-4));
            }
        }
    } else {
        h = fbm(p * 2.0 + s, 5) * 0.3;
    }
    h = applyFeatureHeight(p, h, P, feats);
    // Fractal amplification: detail octaves beyond the global layer.
    // Ridged noise keeps valleys and crests sharp at every scale.
    float3 w = p + 0.02 * float3(gnoise(p * 40 + s), gnoise(p * 40 + s + 3.1), gnoise(p * 40 + s + 6.7));
    float detail = 0, amp = 0.05, freq = 60.0, coarseDetail = 0;
    float roughness = 0.4 + 0.6 * saturate(h * 2.0);   // mountains rougher than plains
    if (P.surfaceStyle == 1) {
        // Dry desert world (Mars): wind and dust have smoothed the lowlands into
        // broad flat plains, while highlands and ranges stay sharp and jagged.
        roughness = mix(0.06, 1.35, smoothstep(0.08, 0.4, h));
    }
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
        float toUnits = 1.0 / max(P.mountainScale, 1e-5);
        float amount = mariaAmount(P);
        float2 mr = amount > 0.0 ? maria(p, s, amount) : float2(0);
        h += mr.x * toUnits; hc += mr.x * toUnits;
        mareFrac = mr.y;
        // Lava buried the older craters: inside maria only a fraction remain.
        float keep = 1.0 - 0.75 * mr.y;
        // Crater depth is physical (km from crater size), converted to height
        // units, so it no longer shrinks with the mountain-height setting.
        // More levels: small craters reach down to ~100 m at deep zoom.
        int co = min(lodOctaves / 2 + 3, 9), cc = min(coarseOctaves / 2 + 3, 9);
        // Air burns up small impactors and weather erases small craters:
        // only the largest levels survive on worlds with an atmosphere.
        int maxLevels = P.atmoDensity > 0.3 ? 3 : (P.atmoDensity > 0.05 ? 5 : 9);
        co = min(co, maxLevels); cc = min(cc, maxLevels);
        float bc;
        float cr = craters(p, P.craterDensity, s, co, P.radiusKm, craterBright) * toUnits * keep;
        h += cr;
        hc += cc == co ? cr : craters(p, P.craterDensity, s, cc, P.radiusKm, bc) * toUnits * keep;
    }
    if (P.volcanism > 0.001) {
        // Calderas are physical depressions (km), like craters.
        float v = volcanoes(p, s, P.volcanism).x / max(P.mountainScale, 1e-5);
        h += v; hc += v;
    }
    return float2(h, hc);
}

inline float2 terrainHeightPair(float3 p, constant PlanetParams &P, constant Plate *plates, device const FieldCell *F,
                                int lodOctaves, int coarseOctaves, device const FeatureGPU *feats) {
    float b, m;
    return terrainHeightPairB(p, P, plates, F, lodOctaves, coarseOctaves, b, m, feats);
}

inline float terrainHeight(float3 p, constant PlanetParams &P, constant Plate *plates, device const FieldCell *F,
                           int lodOctaves, device const FeatureGPU *feats) {
    return terrainHeightPair(p, P, plates, F, lodOctaves, lodOctaves, feats).x;
}

// Magma ocean of a solid protoplanet (F:N), at the scale seen from orbit:
// molten seas where the crust has foundered (low ground), and glowing cracks
// between crust rafts. One definition for patches, summaries and the global
// melt field (#105). x = open melt 0…1, y = large-scale crack line 0…1 (not
// yet gated by the crust), z = the broad "sea" value (crust-to-melt
// distance). `warp` is returned for finer cracks.
inline float3 magmaOcean(float3 d, float h, float3 s, thread float3 &warp) {
    warp = float3(fbm(d * 3.0 + s + 61.0, 3), fbm(d * 3.0 + s + 67.0, 3), fbm(d * 3.0 + s + 71.0, 3)) * 0.35;
    float sea = fbm(d * 1.8 + s + 50.0 + warp, 5) - h * 0.15;
    float melt = smoothstep(0.10, 0.22, sea);
    float c1 = 1.0 - smoothstep(0.0, 0.05 + 0.05 * melt, abs(gnoise(d * 9.0 + s + warp * 3.0)));
    return float3(melt, c1, sea);
}

// Where cracks can glow: through thin crust near the seas.
inline float magmaCrackGate(float sea) { return smoothstep(-0.35, 0.05, sea); }

inline float cloudDensity(float3 dir, constant PlanetParams &P, int octaves = 7) {
    float3 s = P.seedOffset;
    float lat = dir.y;
    // Cyclones: swirl the lookup around a few seeded centres.
    // Moving weather (#62): `wt` is planet days. Each cyclone lives `kLife`
    // days, drifts west in the tropics and east and polewards beyond, then
    // fades and respawns elsewhere. At wt = 0 this is the static layout.
    float wt = P.weatherDays;
    float3 q = dir;
    for (int i = 0; i < 4; i++) {
        const float kLife = 12.0;
        float ph = 0.3 + 0.1 * float(i);             // life phase at wt = 0
        float u = wt / kLife + ph;
        float gen = floor(u), f = u - gen;
        float3 c = normalize(hashVec(int3(i, 17 + int(gen) * 31, int(P.seedOffset.x * 7.0))));
        float env = 1.0;
        if (wt != 0.0) {
            env = smoothstep(0.0, 0.15, f) * (1.0 - smoothstep(0.85, 1.0, f));
            float age = (f - ph) * kLife;
            float clat = asin(clamp(c.y, -1.0, 1.0));
            float clon = safeLon(c.z, c.x);
            float hemi = sign(c.y + 0.0001);
            float tropic = 1.0 - smoothstep(0.35, 0.6, abs(clat));
            clon += age * mix(0.06, -0.08, tropic);
            clat = clamp(clat + hemi * 0.025 * age, -1.4, 1.4);
            c = float3(cos(clat) * cos(clon), sin(clat), cos(clat) * sin(clon));
        }
        float d = length(dir - c);
        float a = 3.5 * env * exp(-d * d * 30.0) * sign(c.y + 0.0001);
        float ca = cos(a), sa = sin(a);
        float3 r = q - c * dot(q, c);
        q = c * dot(q, c) + r * ca + cross(c, r) * sa;
    }
    if (wt != 0.0) {
        // Slow eastward drift of the whole pattern over the ground, and a
        // drift through noise space so systems grow and decay.
        float za = wt * 0.05, cz = cos(za), sz = sin(za);
        q = float3(q.x * cz + q.z * sz, q.y, q.z * cz - q.x * sz);
        s += float3(0.0, wt * 0.04, wt * 0.11);
    }
    float3 w = q * 3.0 + 0.4 * float3(fbm(q * 2.0 + s, 4), fbm(q * 2.0 + s + 5.2, 4), 0);
    // Streaky in the trade wind belts, puffy elsewhere.
    float3 stretch = float3(1.0, 2.5 - abs(lat) * 1.5, 1.0);
    float n = fbm(w * stretch + s, octaves) * 0.5 + 0.5;
    float belt = 0.85 + 0.25 * cos(lat * 6.2);  // ITCZ and mid-latitude storm tracks
    float cov = P.cloudCoverage;
    // Threshold chosen so the covered fraction roughly follows `cov`.
    float thr = mix(0.78, 0.30, cov);
    float d = smoothstep(thr, thr + 0.12, n * belt);
    // Cumulus fields: small puffy cells in the fair-weather gaps between the
    // large systems, densest in the subtropics and over the trade winds.
    // Skipped for soft shadow lookups (few octaves) and overcast worlds.
    if (octaves >= 6 && cov > 0.05 && cov < 0.85 && d < 0.95) {
        float3 cu = dir * 38.0 + s + 7.0;
        float puffs = smoothstep(0.62, 0.78, fbm(cu, 3) * 0.5 + 0.5 + 0.12 * gnoise(cu * 2.3));
        d = max(d, puffs * saturate(cov * 1.6) * (0.55 + 0.45 * cos(lat * 4.0)) * 0.75);
    }
    // Overcast worlds (Venus, Titan): a closed deck, but with structure —
    // a darker, lighter banded/V-shaped pattern carried by the zonal wind.
    if (cov > 0.85) {
        float deck = 0.82 + 0.18 * (fbm(float3(dir.x * 2.0, lat * 9.0, dir.z * 2.0) + w * 0.6 + s, 5) * 0.5 + 0.5);
        d = mix(d, deck, smoothstep(0.85, 1.0, cov));
    }
    return d;
}

// Cloud tone variation for overcast decks: returns a brightness/tint mix
// factor 0...1 (0 = darker, more saturated band; 1 = bright top).
inline float cloudTone(float3 dir, constant PlanetParams &P) {
    float3 s = P.seedOffset;
    // Zonal bands with a Venus-like 'Y' shear: longitude offset grows with latitude.
    float lat = dir.y;
    float lon = safeLon(dir.z, dir.x);
    float3 q = float3(cos(lon + abs(lat) * 2.2) , lat * 3.0, sin(lon + abs(lat) * 2.2));
    return saturate(fbm(q * 2.5 + s + 5.0, 5) * 0.8 + 0.5);
}

