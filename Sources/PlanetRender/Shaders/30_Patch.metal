// Patch generation for the adaptive cube sphere. Each quadtree node is a
// (N+2)x(N+2) grid; pass 1 evaluates heights, pass 2 derives normals and
// per-vertex colour. All surface detail lives in these vertices.
#include <metal_stdlib>
using namespace metal;

struct PatchInfo {
    float3 faceOrigin;  // cube-face corner of this patch
    float3 faceU;       // cube-face span along u
    float3 faceV;
    float3 patchCentre; // unit-sphere centre, subtracted for precision
    int grid;           // N vertices per side
    int octaves;
    int depth;
    int coarseOctaves;  // octaves of the parent patch, for geomorphing
};

struct SurfaceVertex {
    packed_float3 position; // relative to patch centre, in planet radii
    packed_float3 normal;
    packed_float4 color;    // rgb albedo, a = specular/water mask
    float cloud;            // cloud density above this vertex (cached with the patch)
    packed_float3 morph;    // offset to the parent patch's shape at this vertex (geomorphing)
    packed_float4 style;    // micro-relief weights: forest, plains, sand, rock (all 0 = snow/water)
    float shadow;           // cloud shadow, 1 = full sun (cached with the patch)
    float lights;           // night-side emission 0...~2 (cities, roads, farms)
    float urban;            // built-up share 0...1 (city pattern in the fragment shader)
    float skyglow;          // broad settlement light 0...~1 (haze, cloud bases, water)
    float trunk;            // trunk-road corridor 0...1 inside cities (wide avenues, industry)
    float downtown;         // city centre 0...1 (CBD: towers, tight blocks)
    float port;             // waterfront of a coastal city 0...1 (docks, warehouses)
    float road;             // distance to the nearest trunk road, in road half-widths (1000 = none)
};

// Colour of artificial light by tech level: fire and oil lamps (dim, deep
// orange) to electric (sodium-warm with some white).
inline float3 cityLightColor(constant PlanetParams &P) {
    return mix(float3(1.0, 0.42, 0.12) * 0.35, mix(float3(1.0, 0.55, 0.22), float3(1.0, 0.85, 0.65), 0.35), P.techLevel);
}

inline float3 cubeToSphere(float3 c) {
    // Area-preserving mapping keeps vertex density even across the face.
    float3 c2 = c * c;
    return float3(c.x * sqrt(1 - c2.y / 2 - c2.z / 2 + c2.y * c2.z / 3),
                  c.y * sqrt(1 - c2.z / 2 - c2.x / 2 + c2.z * c2.x / 3),
                  c.z * sqrt(1 - c2.x / 2 - c2.y / 2 + c2.x * c2.y / 3));
}

kernel void patchHeights(constant PlanetParams &P [[buffer(0)]],
                         constant Plate *plates [[buffer(1)]],
                         device const FieldCell *F [[buffer(6)]],
                         constant PatchInfo &I [[buffer(2)]],
                         device float4 *scratch [[buffer(3)]],
                         device const FeatureGPU *feats [[buffer(7)]],
                         uint2 gid [[thread_position_in_grid]]) {
    int g = I.grid + 2;
    if (int(gid.x) >= g || int(gid.y) >= g) return;
    float u = (float(gid.x) - 1.0) / float(I.grid - 1);
    float v = (float(gid.y) - 1.0) / float(I.grid - 1);
    float3 dir = normalize(cubeToSphere(I.faceOrigin + I.faceU * u + I.faceV * v));
    // Fine height for this level and coarse height with the parent's octaves.
    float cb = 0, mare = 0;
    float2 h = P.kind == 0 ? terrainHeightPairB(dir, P, plates, F, I.octaves, I.coarseOctaves, cb, mare, feats) : float2(0);
    scratch[gid.y * g + gid.x] = float4(dir, h.x);
    // Lake surface (or very low): vertices below it are flooded like the sea.
    float lake = (P.kind == 0 && P.fieldN > 0) ? sampleField(dir, F, P.fieldN).lake : -1e9;
    scratch[g * g + gid.y * g + gid.x] = float4(h.y, lake, cb, mare);
}

// One water model for sea, lakes and rivers, so they read as the same water
// where they meet: a water column of depth dKm (km, light reach exaggerated so
// shelves read from orbit) over a bed. Returns the colour seen straight down;
// `waterOut` is the column colour alone and `bedOut` the nadir bed weight,
// both used for view-dependent transparency in the fragment shader.
inline float3 waterOver(constant PlanetParams &P, float dKm, float3 bed,
                        thread float3 &waterOut, thread float &bedOut) {
    float shelf = 1.0 - smoothstep(0.12, 0.35, dKm);
    float abyss = smoothstep(1.0, 4.5, dKm);
    float3 shallowW = P.oceanColor * 2.6 + float3(0.02, 0.07, 0.06);
    float3 deepW = mix(P.oceanColor * 1.15, P.oceanColor * 0.6, abyss);
    waterOut = mix(deepW, shallowW, shelf * 0.75);
    bedOut = exp(-dKm / 0.035) * 0.85;
    return mix(waterOut, bed * 0.9, bedOut);
}

// Suspended sediment: rivers carry it, and it spreads as plumes off their mouths.
constant float3 kSediment = float3(0.20, 0.18, 0.11);

inline float3 surfaceColor(float3 dir, float h, float slope, constant PlanetParams &P, device const FieldCell *F,
                           thread float &waterOut, thread int &classOut, thread float4 &seaOut,
                           device const FeatureGPU *feats, bool finalMaterials = false) {
    waterOut = 0.0;
    classOut = 1;
    seaOut = 0.0;
    float3 s = P.seedOffset;
    float lat = abs(dir.y);
    // Height above sea level; worlds without oceans use the datum instead.
    bool hasOcean = P.waterLevel > -1.0;
    float above = h - (hasOcean ? P.waterLevel : 0.0);
    // Moisture: banded by latitude (Hadley cells) and broken up by noise.
    float moist = 0.55 + 0.45 * cos(lat * 6.0) + 0.35 * fbm(dir * 4.0 + s + 40.0, 5);
    moist = saturate(moist - saturate(above * 1.5) * 0.4);
    float temp = 1.0 - lat * 1.25 - max(above, 0.0) * 0.9 + 0.08 * fbm(dir * 6.0 + s, 3);

    float3 rock = P.rockColor * (0.8 + 0.4 * fbm(dir * 30.0 + s, 4));
    float3 sand = mix(P.rockColor, float3(0.76, 0.66, 0.48), 0.6);
    float3 grass = mix(P.vegColor, P.vegColor * float3(1.6, 1.3, 0.6), saturate(1 - moist));
    float3 col = mix(sand, grass, saturate(moist * 1.6 - 0.3) * step(0.0, P.vegetation) * saturate(P.vegetation * 1.8));
    bool useField = P.fieldN > 0 && P.atmoDensity > 0.05;
    FieldSample fs;
    float4 vb = useField ? vertexBiome(dir, h, P, F, fs, finalMaterials) : float4(0);
    if (!useField) fs = sampleField(dir, F, 0);
    if (useField) {
        // Biome albedo from the climate simulation; the vegetated part is tinted
        // towards the planet's own vegetation colour (alien flora stays alien).
        float3 earthVeg = float3(0.06, 0.10, 0.035);
        float3 tint = P.vegColor / max(earthVeg, float3(1e-3));
        float3 b = vb.rgb;
        // Break up biome borders with a little noise in brightness.
        b *= 0.85 + 0.3 * (fbm(dir * 18.0 + s + 7.0, 4) * 0.5 + 0.5);
        col = mix(b, b * tint, vb.w);
        // Bare ground (deserts, rock) takes the planet's rock hue.
        col = mix(col, col * P.rockColor / float3(0.30, 0.26, 0.21), (1.0 - vb.w) * 0.6);
        temp = fs.temperature - (h - fs.cellHeight) * P.mountainScale * P.radiusKm * 6.5;
    }
    // Regional soil and canopy mosaics share spatial structure with local
    // moisture, instead of applying the same brightness noise to all biomes.
    if (finalMaterials && useField && above >= 0.0) {
        float regional = fbm(dir * 11.0 + s + 53.0, 4);
        float local = fbm(dir * 85.0 + s + 61.0, 4);
        float wetness = saturate(fs.rain + regional * 0.10 + local * 0.04);
        float canopy = vb.w * smoothstep(0.20, 0.60, wetness);
        float3 litter = float3(1.08, 0.98, 0.82);
        float3 foliage = float3(0.88, 0.96, 0.90);
        float3 materialTint = mix(litter, foliage, canopy);
        float variation = 1.0 + regional * 0.14 + local * mix(0.12, 0.22, canopy);
        col *= materialTint * variation;
    }
    // Bound the combined exposure: adding two saturated masks could exceed
    // one, extrapolating beyond rock and producing negative reflectance.
    float exposure = saturate(saturate(slope * 2.5 - 0.6) + saturate(above * 2.0 - 0.6));
    col = mix(col, rock, exposure);
    // Authored highland colour: high ground shifts from the rock (lowland)
    // palette towards it, as Galaxy Simulator's palette low/high (#94).
    if (P.highland.w > 0.5 && !(above < 0.0 && hasOcean)) {
        float hi = smoothstep(0.02, 0.35, above) * (0.75 + 0.25 * fbm(dir * 12.0 + s + 3.0, 3));
        col = mix(col, P.highland.rgb * (0.85 + 0.3 * (fbm(dir * 30.0 + s, 4) * 0.5 + 0.5)), saturate(hi));
    }
    // Authored regions force their biome colour on land (#94 step 2).
    if (P.featureCount > 0 && !(above < 0.0 && hasOcean)) {
        float4 rg = featureRegion(dir, P, feats);
        float3 tex = rg.rgb * (0.85 + 0.3 * (fbm(dir * 18.0 + s + 9.0, 4) * 0.5 + 0.5));
        col = mix(col, tex, rg.w * 0.95);
    }
    if (above < 0.0 && hasOcean) {
        // Seabed seen through water. Depth in km (exaggerated light reach so
        // shelves read from orbit): shallow water shows the seabed (sand near
        // shore, mud and rock further out), the shelf break shows as a clear
        // step to deep blue, abyssal plains are darkest and seabed relief
        // (ridges, canyons, seamounts) stays faintly visible as tone.
        float kmPerUnit = P.mountainScale * P.radiusKm;
        float dKm = -above * kmPerUnit;
        float3 seabedSand = mix(sand, float3(0.80, 0.74, 0.58), 0.5);
        float3 seabed = mix(seabedSand, P.rockColor * 0.8, smoothstep(0.02, 0.15, dKm) * 0.7 + saturate(slope * 0.5) * 0.3);
        float shelf = 1.0 - smoothstep(0.12, 0.35, dKm);          // continental shelf vs. slope
        float3 water; float tr;
        col = waterOver(P, dKm, seabed, water, tr);
        // Seabed relief: steep slopes and canyons slightly darker even at depth.
        float relief = (1.0 - 0.18 * saturate(slope * 0.6) * (1.0 - shelf)) * (1.0 + 0.06 * fbm(dir * 40.0 + s + 31.0, 3) * shelf);
        water *= relief; col *= relief;
        // For view-dependent transparency in the fragment shader: the water
        // colour without seabed, and how much seabed shows looking straight down.
        seaOut = float4(water, tr);
        if (useField) {
            float t = fs.temperature;
            // Coral reefs: warm, clear, very shallow water; turquoise lagoons
            // with patchy reef flats.
            float reefZone = smoothstep(19.0, 24.0, t) * (1.0 - smoothstep(0.015, 0.05, dKm));
            float reefs = smoothstep(0.1, 0.4, fbm(dir * 120.0 + s + 17.0, 4));
            col = mix(col, mix(float3(0.10, 0.45, 0.45), float3(0.45, 0.42, 0.32), reefs * 0.6), reefZone * 0.7);
            // Turbid coastal water: sediment plumes off river mouths, and a
            // muddy fringe on wet coasts.
            if (dKm < 0.3) {
                float2 rv = riverDistance(dir, F, P.fieldN, s);
                float plume = (1.0 - smoothstep(2.0, 14.0 + 20.0 * rv.y, rv.x)) * (0.3 + 0.7 * rv.y);
                float fringe = (1.0 - smoothstep(0.005, 0.06, dKm)) * saturate(fs.rain * 1.5) * 0.5;
                float turbid = saturate(max(plume, fringe)) * (1.0 - smoothstep(0.05, 0.3, dKm));
                float3 sed = kSediment * (0.8 + 0.4 * fbm(dir * 60.0 + s, 3));
                col = mix(col, sed, turbid * 0.6);
                // Suspended mud is in the water column: it stays at a slant.
                seaOut.rgb = mix(seaOut.rgb, sed, turbid * 0.6);
            }
        }
    }
    // Ice caps: area above |sin(lat)| = 1 - iceCoverage equals iceCoverage exactly.
    // An authored ice cap (feature iceCap) sets the edge latitude directly.
    float iceLine = P.iceLatitude > 0.0 ? P.iceLatitude : 1.0 - P.iceCoverage;
    float edge = fbm(dir * 9.0 + s, 4) * 0.06;
    float ice = smoothstep(iceLine - 0.01, iceLine + 0.01, lat + edge);
    // Snow on high ground, lower towards the poles; only with weather.
    if (P.atmoDensity > 0.05 && hasOcean) {
        float snowline = 0.75 - lat * 0.6 + fbm(dir * 20.0 + s, 3) * 0.1;
        float snow = smoothstep(snowline, snowline + 0.08, above);
        // With a climate field: snow where the simulated annual mean is below freezing.
        if (useField) snow = (1.0 - smoothstep(-12.0, -7.0, temp + fbm(dir * 20.0 + s, 3) * 3.0)) * step(0.0, above);
        ice = max(ice, snow * saturate(1.0 - slope * 0.8));
    }
    // Riparian corridors and visible river water along simulated channels.
    if (useField && above > 0.0 && hasOcean) {
        float2 rv = riverDistance(dir, F, P.fieldN, s);
        float bank = 1.0 - smoothstep(1.0, 5.0, rv.x);
        col = mix(col, col * float3(0.7, 0.95, 0.7), bank * 0.5 * saturate(P.vegetation * 2.0));
        float water = 1.0 - smoothstep(0.6, 1.0, rv.x);
        // Same water model as the sea: a shallow column (metres, deeper
        // downstream) over the river bed, carrying the sediment that forms
        // the plume at the mouth, so river, estuary and coast are one water.
        float3 rw; float rb;
        float3 bedCol = mix(col, sand, 0.5);
        float3 river = waterOver(P, 0.006 + 0.03 * rv.y, bedCol, rw, rb);
        float turbid = (0.2 + 0.5 * rv.y) * 0.5;
        float3 sed = kSediment * (0.8 + 0.4 * fbm(dir * 60.0 + s, 3));
        river = mix(river, sed, turbid);
        rw = mix(rw, sed, turbid);
        float wk = water * (1.0 - ice);
        col = mix(col, river, wk);
        if (wk > 0.5) { waterOut = 1.0; seaOut = float4(rw, rb * (1.0 - turbid)); }
    }
    // Surface class for micro detail: 0 forest, 1 plains (grass, shrub,
    // savanna, tundra), 2 sand, 3 snow/ice, 4 rock.
    if (useField) {
        if (vb.w > 0.9) classOut = 0;
        else if (vb.w > 0.2) classOut = 1;
        else classOut = vb.r > vb.b * 1.6 ? 2 : 4;
    }
    if (saturate(slope * 2.5 - 0.6) + saturate(above * 2.0 - 0.6) > 0.5) classOut = 4;
    if (P.surfaceStyle == 1) {
        // Dry desert world: no vegetation classes at all. Smooth lowland plains
        // become sand seas with dunes, highlands and slopes bare jagged rock.
        float dunes = smoothstep(0.4, 0.6, fbm(dir * 7.0 + s + 15.0, 4) * 0.5 + 0.5);
        bool high = above > 0.22 || slope > 0.35;
        classOut = high ? 4 : (dunes > 0.5 || above < 0.05 ? 2 : 4);
        // Dust plains: ochre-tan, paler on dune fields; darker basaltic rock above.
        float3 dust = P.rockColor * float3(1.25, 1.05, 0.85);
        float3 dark = P.rockColor * float3(0.62, 0.55, 0.52);
        float3 dc = high ? mix(dust, dark, saturate((above - 0.15) * 3.0 + slope)) : mix(dust, dust * float3(1.12, 1.0, 0.88), dunes);
        col = mix(col, dc, 0.8);
    }
    if (P.surfaceStyle == 2) classOut = above > 0.25 || slope > 0.4 ? 4 : 1;
    if (ice > 0.5) classOut = 3;
    (void)temp;
    col = mix(col, float3(0.92, 0.94, 0.97), ice);
    return col;
}

// Ring optical density at normalised radius x in [0, 1] (inner..outer edge):
// ringlets from a 1D noise spectrum and a Cassini-like division. Shared by the
// ring mesh and the ring shadow cast on the planet.
// Impact craters and maria on the albedo (shared by patches and the flat map).
// Maria: dark, slightly bluish-grey basalt against bright highlands. Flows of
// different age and titanium content differ in tone (bluish high-Ti, browner
// low-Ti), so overlapping basins read as separate. Fresh ejecta and rays are
// bright (immature regolith); strongest without air.
inline float3 craterAlbedo(float3 col, float3 up, constant PlanetParams &P, float cb, float mare) {
    float airless = 1.0 - saturate(P.atmoDensity * 4.0);
    float3 sm = P.seedOffset;
    float flow = fbm(up * 4.0 + sm + 13.0, 3) * 0.5 + 0.5;
    float lobes = smoothstep(0.35, 0.65, fbm(up * 11.0 + sm + 29.0, 4) * 0.5 + 0.5);
    float3 mareTint = mix(float3(0.47, 0.44, 0.42), float3(0.38, 0.42, 0.50), saturate(flow * 0.7 + lobes * 0.5));
    mareTint *= 0.88 + 0.24 * lobes;
    col = mix(col, col * mareTint * (0.92 + 0.16 * fbm(up * 30.0 + sm, 3)), mare);
    return col * (1.0 + saturate(cb) * mix(0.25, 0.9, airless));
}

inline float ringDensity(float x, constant PlanetParams &P) {
    if (x <= 0.0 || x >= 1.0) return 0.0;
    float dens = 0;
    float f = 6.0, a = 0.5;
    for (int i = 0; i < 6; i++) { dens += a * gnoise(float3(x * f + P.seedOffset.x, 0.5, 0.5)); f *= 2.3; a *= 0.6; }
    dens = saturate(dens + 0.55);
    dens *= smoothstep(0.0, 0.03, x) * smoothstep(1.0, 0.94, x);
    if (P.ringGapCount > 0) {
        // Authored gaps (Cassini division etc.) replace the procedural one.
        for (int i = 0; i < P.ringGapCount; i++) {
            float2 g = P.ringGaps[i].xy;
            float w = max(g.y - g.x, 1e-4) * 0.15;
            dens *= 1.0 - 0.95 * smoothstep(g.x - w, g.x + w, x) * (1.0 - smoothstep(g.y - w, g.y + w, x));
        }
    } else {
        dens *= 1.0 - 0.9 * exp(-pow((x - 0.62) * 40.0, 2.0));
    }
    return dens * P.ringOpacity;
}

// Impact debris ring around a solid protoplanet (F:N): fresh, unsorted rock
// and dust, so no ringlets or divisions. A broad band, densest inside, with
// clumps and a ragged outer edge. `q` is the point in the ring plane (planet
// frame, planet radii), so the clumps are seamless around the ring.
inline float debrisDensity(float x, float2 q, constant PlanetParams &P) {
    if (x <= 0.0 || x >= 1.0) return 0.0;
    float3 s = P.seedOffset;
    float edge = 0.55 + 0.3 * gnoise(float3(q * 1.3 + s.xy, 7.0));
    float band = smoothstep(0.0, 0.12, x) * (1.0 - smoothstep(edge, 1.0, x));
    // Coarse clumps (forming moonlets) and finer streaky clods.
    float clump = gnoise(float3(q * 3.2 + s.yz, 1.0)) * 0.6 + gnoise(float3(q * 8.0 + s.zx, 3.0)) * 0.3;
    // Weak, irregular radial structure: a few wide lanes, not ringlets.
    float lanes = gnoise(float3(x * 9.0 + s.x, 0.5, 2.5)) * 0.25;
    return saturate(band * (0.55 + clump + lanes)) * 0.85;
}

// Fraction of sunlight reaching a point on the planet (world frame, unit
// sphere around the centre) after passing through the ring plane.
inline float ringShadow(float3 up, constant PlanetParams &P) {
    if (P.hasRings == 0) return 1.0;
    float3 nr = normalize((P.planetRot * float4(0, 1, 0, 0)).xyz);
    float denom = dot(P.sunDir, nr);
    if (abs(denom) < 1e-4) return 1.0;
    float t = -dot(up, nr) / denom;
    if (t <= 0.0) return 1.0;
    float r = length(up + P.sunDir * t);
    float x = (r - P.ringInner) / max(P.ringOuter - P.ringInner, 1e-4);
    if (P.proto == 1) {
        // Debris clumps depend on the position in the ring plane.
        float3x3 rot = float3x3(P.planetRot[0].xyz, P.planetRot[1].xyz, P.planetRot[2].xyz);
        float3 local = transpose(rot) * (up + P.sunDir * t);
        return 1.0 - 0.85 * debrisDensity(x, local.xz, P);
    }
    return 1.0 - 0.85 * ringDensity(x, P);
}

struct GiantStormGPU {
    float3 direction;
    float size;
    float3 colorLo;
    int style;          // 0 oval, 1 dark ice-giant spot
    float3 colorHi;
    float isGreat;
};

// Storm list from the CPU (`GiantStorms.storms`); buffer may be null when count is 0.
inline float3 applyGiantStorms(float3 dir, float3 col, constant PlanetParams &P,
                               device const GiantStormGPU *storms, float3 s) {
    for (int i = 0; i < P.stormCount; i++) {
        GiantStormGPU st = storms[i];
        float3 c = st.direction;
        float size = st.size;
        float3 d = dir - c;
        float e = length(d * float3(1.0, 2.0, 1.0)) / size;
        if (e > 1.6) continue;
        float3 tangent = normalize(float3(-c.z, 0, c.x));
        float ang = safeLon(d.y * 2.0, dot(d, tangent));
        float swirl = fbm(float3(e * 3.0, ang + e * 5.0, float(i) + s.z), 4) * 0.5 + 0.5;
        float3 sc = mix(st.colorLo, st.colorHi, swirl);
        float m = (1.0 - smoothstep(0.6, 1.2, e)) * 0.9;
        float collar = exp(-pow((e - 1.1) * 4.0, 2.0)) * 0.25;
        col = mix(col, sc, m);
        col = mix(col, P.bandA * 1.15, collar);
        if (st.style > 0) {
            col = mix(col, float3(0.95, 0.97, 1.0),
                      exp(-pow(length(d - float3(0, size * 0.9, 0)) / (size * 0.35), 2.0)) * 0.7);
        }
    }
    return col;
}

// Gas and ice giants, per class (Q..W): zonal jets shear the bands, eddies
// (Kelvin–Helmholtz) curl along band edges, and storms (a great red spot,
// white ovals, dark ice-giant spots, polar hexagon on cold gas giants) sit on
// the bands. Detail grows with LOD via `octaves`. Returns linear albedo; the
// emissive glow of hot and self-luminous classes is in `giantEmission`.
inline float3 giantColor(float3 dir, constant PlanetParams &P,
                         device const GiantStormGPU *storms, int octaves = 6) {
    float3 s = P.seedOffset;
    // 0...6 = Q...W; a giant without a class letter (-1) draws as T (Jupiter).
    int gc = P.giantClass < 0 ? 3 : P.giantClass;
    float lat = dir.y;
    float lon = safeLon(dir.z, dir.x);
    // Per-class banding: count, contrast and turbulence.
    float nBands = gc == 0 ? 8.0 : gc == 1 ? 12.0 : gc == 2 ? 18.0 : gc == 4 ? 30.0 : gc == 6 ? 14.0 : 22.0;
    float contrast = gc <= 1 ? 0.25 : gc == 2 ? 0.55 : gc == 6 ? 0.7 : 1.0;
    float turbAmt = gc <= 1 ? 0.4 : gc == 2 ? 0.6 : gc == 5 ? 1.6 : 1.0;
    if (P.bandCountOverride > 0.0) nBands = P.bandCountOverride;
    if (P.bandTurbulence >= 0.0) turbAmt = P.bandTurbulence * 1.6;
    // Zonal jets: alternating east/west flow, faster near the equator.
    float jet = sin(lat * nBands * 0.5 + s.x) * (1.0 - 0.5 * abs(lat));
    float shear = jet * 0.8;
    float3 q = float3(cos(lon + shear), lat * 3.0, sin(lon + shear));
    float turb = fbm(q * 3.0 + s, octaves);
    // Eddies concentrate at band edges, where shear is strongest.
    float edge = abs(cos(lat * nBands * 0.5 + s.x));
    float3 qe = float3(cos(lon * 2.0 + shear * 3.0), lat * 12.0, sin(lon * 2.0 + shear * 3.0));
    float eddy = fbm(qe * 4.0 + s + 11.0 + turb * 2.0, max(octaves - 1, 3)) * edge;
    float warped = lat + 0.03 * turb * turbAmt + 0.012 * eddy * turbAmt + 0.006 * fbm(dir * 40.0 + s, max(octaves - 2, 2));
    float bands = sin(warped * nBands + s.y) * 0.5 + 0.5;
    bands = mix(bands, sin(warped * nBands * 2.8 + s.z) * 0.5 + 0.5, 0.3);
    float b = mix(0.5, smoothstep(0.2, 0.8, bands), contrast);
    float3 col = mix(P.bandA, P.bandB, b);
    if (P.bandPaletteCount >= 2) {
        // Authored palette: one colour per band from the equator polewards,
        // mirrored on both hemispheres; warped latitude keeps the turbulence.
        float n = float(P.bandPaletteCount);
        float bi = saturate(abs(warped)) * nBands * 0.5 / 3.14159;
        float k = fmod(bi, n);
        int i0 = int(k), i1 = (i0 + 1) % P.bandPaletteCount;
        float t = smoothstep(0.25, 0.75, fract(k));
        col = mix(P.bandPalette[i0].rgb, P.bandPalette[i1].rgb, mix(t, b, 0.25));
    }
    // Polar regions: darker, bluer haze on gas giants; ice giants stay smooth.
    col = mix(col, col * float3(0.75, 0.8, 0.95), smoothstep(0.65, 0.95, abs(lat)) * (gc >= 2 ? 0.7 : 0.3));
    col = applyGiantStorms(dir, col, P, storms, s);
    // Hexagonal polar jet on cold, ringed gas giants (Saturn).
    if (gc == 2 && dir.y > 0.8) {
        float a = safeLon(dir.z, dir.x);
        float r = sqrt(1.0 - dir.y * dir.y);
        float hex = r * cos(3.14159 / 6.0) / cos(fmod(a + 6.2832, 1.0472) - 0.5236);
        col = mix(col, P.bandB * 0.8, (1.0 - smoothstep(0.0, 0.03, abs(hex - 0.42))) * 0.6);
    }
    return col * (0.92 + 0.12 * turb);
}

// Emitted light (not lit by the star): hot Jupiters glow deep red on the
// night side, brown dwarfs glow everywhere with darker, cooler bands.
inline float3 giantEmission(float3 dir, constant PlanetParams &P) {
    int gc = P.giantClass;
    if (P.proto == 2) {
        // Gas protoplanet (F:O): glowing from its own contraction heat, with
        // churning convective cells and hotter, brighter belts; accretion
        // hot spots near the poles where infalling gas strikes.
        float3 s = P.seedOffset;
        float cells = fbm(dir * 9.0 + s + 5.0, 6) * 0.5 + 0.5;
        float band = sin((dir.y + 0.05 * fbm(dir * 3.0 + s, 4)) * 22.0 + s.y) * 0.5 + 0.5;
        float polar = smoothstep(0.75, 0.97, abs(dir.y)) * (0.6 + 0.4 * cells);
        float t = mix(0.55, 1.1, band) * mix(0.6, 1.4, cells) + polar * 1.2;
        return mix(float3(1.0, 0.30, 0.10), float3(1.0, 0.62, 0.30), saturate(t - 0.8)) * 0.6 * t;
    }
    if (gc != 5 && gc != 6) return 0;
    float3 s = P.seedOffset;
    float lat = dir.y;
    float cells = fbm(dir * 12.0 + s + 5.0, 5) * 0.5 + 0.5;    // convective cells
    float band = sin((lat + 0.03 * fbm(dir * 3.0 + s, 4)) * 14.0 + s.y) * 0.5 + 0.5;
    float t = mix(0.6, 1.0, band) * mix(0.7, 1.3, cells);
    float3 hot = float3(1.0, 0.32, 0.12);
    return (gc == 6 ? hot * 0.55 : hot * 0.22) * t;
}


// Biome texture on top of the albedo: forest stands, plains swathes, dune
// bands, snow, rock strata, shaded by curvature (valleys damp, crests bare).
// Returns the micro-relief weights (forest, plains, sand, rock). Shared by
// the patch vertices and the final render's world sample (#158).
inline int materialOctaves(float footprintKm, float frequency, int limit) {
    int oct = 0;
    while (oct < limit && footprintKm * frequency < 0.5) { oct++; frequency *= 2.03; }
    return oct;
}

inline float4 biomeStyle(thread float3 &col, int cls, float3 up, float h, float curv, constant PlanetParams &P,
                         float spacing = 0.0) {
    float4 styleW = float4(0);
    float amp = P.mountainScale;
    float3 lp = up * (P.radiusKm / 3.0) + P.seedOffset;
    float km = h * amp * P.radiusKm;
    float footprint = spacing * P.radiusKm;
    int fineOct = materialOctaves(footprint, 1.0 / 3.0, 4);
    int broadOct = materialOctaves(footprint, 1.0 / 12.0, 3);
    if (cls == 0) {
        // Forest: stands and clearings, damp green hollows.
        styleW.x = 1;
        col *= (1.0 - 0.22 * curv) * (1.0 + fbm(lp, fineOct) * 0.3);
        col = mix(col, col * float3(0.85, 1.05, 0.8), saturate(curv));
    } else if (cls == 1) {
        // Plains: broad, soft tonal swathes; greener only in shallow swales.
        styleW.y = 1;
        col *= (1.0 - 0.08 * curv) * (1.0 + fbm(lp * 0.25, broadOct) * 0.1);
        col = mix(col, col * float3(0.9, 1.06, 0.85), saturate(curv) * 0.6);
        col = mix(col, col * float3(1.1, 1.05, 0.9), saturate(fbm(lp * 0.6 + 9.0, 3)) * 0.4);
    } else if (cls == 2) {
        // Sand: dune fields as long wind-aligned bands, pale crests, darker
        // interdune flats and reddish gravel in hollows.
        styleW.z = 1;
        // Zonal wind makes approximately meridional crests. Latitude is a
        // continuous phase coordinate, unlike dot(up, tangentWind), which
        // is identically zero. Fade unresolved/polar bands into sand tone.
        float latitude = asin(clamp(up.y, -1.0, 1.0));
        float bend = fbm(lp * 0.5, 3) * 4.0;
        float band = sin(latitude * P.radiusKm * 1.6 + bend)
                   * (1.0 - smoothstep(0.9, 0.99, abs(up.y)))
                   * (1.0 - smoothstep(0.7, 1.8, footprint));
        col *= 1.0 + 0.07 * band - 0.1 * curv;
        col = mix(col, col * float3(1.08, 0.92, 0.8), saturate(curv) * 0.5);
    } else if (cls == 3) {
        // Snow: nearly uniform, faint blue in sheltered hollows.
        col = mix(col, col * float3(0.88, 0.93, 1.02), saturate(curv) * 0.6);
        col *= 1.0 + fbm(lp * 0.5, 2) * 0.03;
    } else {
        // Rock: strata banded by height, warped; dark gullies, pale ridges, scree.
        styleW.w = 1;
        float strata = sin(km * 9.0 + fbm(lp * 0.3, 3) * 3.0);
        col *= (1.0 - 0.3 * curv) * (1.0 + 0.1 * strata);
        col = mix(col, col * float3(1.1, 1.0, 0.88), saturate(fbm(lp * 0.4 + 3.0, 3)) * 0.4);
    }
    return styleW;
}

// Civilisation: farmland, towns and roads from the global settlement field.
// Day: tilled fields and grey built-up ground; night: lights. Shared by the
// patch vertices and the final render's world sample (#158).
struct CivSample { float3 col; float lights, urban, skyglow, trunk, down, port, road; };

inline CivSample civilisation(float3 up, float3 col, bool water, constant PlanetParams &P, device const FieldCell *F) {
    float lights = 0.0, urbanOut = 0.0, skyglow = 0.0, trunkOut = 0.0, downOut = 0.0, portOut = 0.0, roadOut = 1000.0;
    // Sky glow: light scattered by air, clouds and water around settlements.
    // From the smooth field (no fractal edges), over land and water alike, so
    // it spills past the coast and onto lakes and rivers inside cities.
    if (P.kind == 0 && P.population > 0.001 && P.fieldN > 0 && P.atmoDensity > 0.01) {
        FieldSample gs = sampleField(up, F, P.fieldN);
        skyglow = (saturate(gs.urban * 1.6) + gs.rural * 0.25) * (0.4 + 0.6 * P.population);
    }
    if (P.kind == 0 && P.population > 0.001 && P.fieldN > 0 && !water) {
        FieldSample cs = sampleField(up, F, P.fieldN);
        float3 sd = P.seedOffset;
        float cellRad = 2.0 / float(P.fieldN);
        // Built-up area: noisy-edged blobs around city centres, with suburbs
        // breaking into separate clusters (fractal like real sprawl).
        float sprawl = fbm(up / cellRad * 1.8 + sd + 21.0, 5);
        float urban = smoothstep(0.15, 0.6, cs.urban + sprawl * 0.25);
        // Rural: villages and farms scattered by settled density.
        float farms = cs.rural * smoothstep(0.0, 0.5, fbm(up / cellRad * 3.0 + sd + 33.0, 4) + cs.rural * 0.4);
        float roadDist = roadDistance(up, F, P.fieldN, sd);
        // Per-vertex distance gates the exact per-pixel road search in the
        // fragment shader (only pixels near a road pay for it).
        roadOut = min(roadDist, 1000.0);
        // Day colour: patchwork fields (lighter, yellower) and grey towns.
        // Roads themselves are drawn per pixel (surfaceFragment, roadCover).
        float patch = fbm(up / cellRad * 14.0 + sd + 41.0, 3);
        float3 field = mix(col, col * float3(1.35, 1.2, 0.8) * (0.85 + 0.3 * patch), 0.6);
        col = mix(col, field, farms * 0.5 * (1.0 - urban));
        // Built-up ground from afar: light, warm grey (concrete, roofs) that
        // stands out against dark forest; denser cores lighter still. Only a
        // faint broad variation, no canopy-like speckle.
        float3 built = mix(float3(0.24, 0.23, 0.21), float3(0.34, 0.32, 0.29), saturate(cs.urban * 1.4))
                       * (0.92 + 0.16 * fbm(up / cellRad * 6.0 + sd, 2));
        col = mix(col, built, urban * 0.9);
        // Villages: sparse bright points in settled land.
        float village = cs.rural * smoothstep(0.55, 0.75, fbm(up / cellRad * 9.0 + sd + 7.0, 3) + 0.25 * cs.rural);
        lights = (1.0 - smoothstep(0.6, 1.4, roadDist)) * 0.45 * (1.0 - urban) + farms * 0.18 + village * 0.9;
        // City lights are per pixel (surfaceFragment, cityLights). Road lights
        // between cities stay per vertex on purpose: the coarse sampling
        // breaks them into loose strings of light, which reads more organic
        // than a fully connected per-pixel network.
        lights *= P.population > 0 ? (0.4 + 0.6 * P.population) : 0.0;
        urbanOut = urban;
        // Trunk-road corridor (a few km either side), per vertex so the
        // fragment shader gets it without its own road search. Downtown and
        // port weights from the distance to the city centre, scaled with the
        // field cell (the urban footprint's own unit): a CBD of ~0.3-0.8
        // cells radius by size, docks within ~1.6x that on coastal cities.
        if (urban > 0.01) {
            trunkOut = 1.0 - smoothstep(2.5, 7.0, roadDist);
            float3 cc = cityCentre(up, F, P.fieldN, P.radiusKm);
            float cellKm = cellRad * P.radiusKm;
            float rDown = cellKm * (0.3 + 0.5 * sqrt(cc.y));
            float wob = 1.0 + 0.3 * fbm(up / cellRad * 4.0 + sd + 57.0, 3);   // ragged edge, not a disc
            downOut = cc.y > 0 ? (1.0 - smoothstep(rDown * 0.45, rDown, cc.x * wob)) * saturate(0.4 + cc.y * 3.0) : 0.0;
            portOut = cc.z * (1.0 - smoothstep(rDown * 0.9, rDown * 1.6, cc.x * wob));
        }
    }
    return CivSample{col, lights, urbanOut, skyglow, trunkOut, downOut, portOut, roadOut};
}

kernel void patchVertices(constant PlanetParams &P [[buffer(0)]],
                          device const FieldCell *F [[buffer(6)]],
                          constant PatchInfo &I [[buffer(2)]],
                          device const float4 *scratch [[buffer(3)]],
                          device SurfaceVertex *out [[buffer(4)]],
                          device const GiantStormGPU *storms [[buffer(5)]],
                         device const FeatureGPU *feats [[buffer(7)]],
                          uint2 gid [[thread_position_in_grid]]) {
    int N = I.grid, g = N + 2;
    if (int(gid.x) >= N || int(gid.y) >= N) return;
    int x = int(gid.x) + 1, y = int(gid.y) + 1;
    float amp = P.mountainScale;
    auto pos = [&](int xi, int yi) {
        float4 s = scratch[yi * g + xi];
        float hh = max(max(s.w, P.waterLevel), scratch[g * g + yi * g + xi].y);
        return s.xyz * (1.0 + hh * amp);
    };
    // Coarse shape: what the parent patch shows here. The parent has every
    // second vertex and one octave less; in-between vertices lie on its edges.
    auto coarsePos = [&](int xi, int yi) {
        float4 s = scratch[yi * g + xi];
        float hh = max(max(scratch[g * g + yi * g + xi].x, P.waterLevel), scratch[g * g + yi * g + xi].y);
        return s.xyz * (1.0 + hh * amp);
    };
    int gx = int(gid.x), gy = int(gid.y);
    bool ox = (gx & 1) != 0, oy = (gy & 1) != 0;
    float3 coarse;
    if (!ox && !oy)      coarse = coarsePos(x, y);
    else if (ox && !oy)  coarse = 0.5 * (coarsePos(x - 1, y) + coarsePos(x + 1, y));
    else if (!ox && oy)  coarse = 0.5 * (coarsePos(x, y - 1) + coarsePos(x, y + 1));
    else                 coarse = 0.25 * (coarsePos(x - 1, y - 1) + coarsePos(x + 1, y - 1) +
                                          coarsePos(x - 1, y + 1) + coarsePos(x + 1, y + 1));
    float3 c = pos(x, y);
    float3 n = normalize(cross(pos(x + 1, y) - pos(x - 1, y), pos(x, y + 1) - pos(x, y - 1)));
    float3 up = scratch[y * g + x].xyz;
    if (dot(n, up) < 0) n = -n;
    float slope = 1.0 - dot(n, up);
    float h = scratch[y * g + x].w;
    float lakeLevel = scratch[g * g + y * g + x].y;
    bool inLake = h < lakeLevel && h >= P.waterLevel;
    float river = 0.0; int cls = 1; float4 sea = 0.0;
    float3 col = P.kind == 0 ? surfaceColor(up, h, slope * 12.0, P, F, river, cls, sea, feats)
                             : giantColor(up, P, storms, clamp(5 + I.depth / 2, 5, 9));
    float4 styleW = float4(0);  // forest, plains, sand, rock; snow = none of them
    if (P.kind == 0 && !(h < P.waterLevel) && !inLake && river < 0.5) {
        // Curvature from the height Laplacian, relative to vertex spacing:
        // valleys collect water and soil, crests are dry and bare.
        float lap = 0.25 * (scratch[y * g + x - 1].w + scratch[y * g + x + 1].w +
                            scratch[(y - 1) * g + x].w + scratch[(y + 1) * g + x].w) - h;
        float spacing = length(scratch[y * g + x + 1].xyz - scratch[y * g + x - 1].xyz) * 0.5;
        float curv = clamp(lap * amp / max(spacing, 1e-7) * 4.0, -1.0, 1.0);
        styleW = biomeStyle(col, cls, up, h, curv, P);
    }
    if (inLake) {
        // Lakes use the sea's water model over their own bed, so a river
        // entering a lake (and a lake draining to the sea) is one water.
        float dKm = (lakeLevel - h) * P.mountainScale * P.radiusKm;
        float3 lw; float lb;
        col = waterOver(P, dKm, mix(col, float3(0.55, 0.50, 0.38), 0.5), lw, lb);
        sea = float4(lw, lb);
    }
    // Impact craters: fresh ejecta and rays are bright (immature regolith);
    // the space-weathered surroundings stay dark. Strongest without air.
    if (P.kind == 0 && P.craterDensity > 0.001 && !(h < P.waterLevel) && !inLake) {
        col = craterAlbedo(col, up, P, scratch[g * g + y * g + x].z, scratch[g * g + y * g + x].w);
    }
    bool water = h < P.waterLevel || inLake || river > 0.5;
    // Io: sulphur and SO₂ frost plains in yellow, cream and orange, dark
    // calderas with black lava lakes, reddish plume rings; hot lava glows.
    float volcLight = 0.0;
    if (P.volcanism > 0.001 && P.kind == 0 && !water) {
        float3 sv = P.seedOffset;
        float4 vc = volcanoes(up, sv, P.volcanism);
        float t1 = fbm(up * 3.0 + sv + 70.0, 5) * 0.5 + 0.5;
        float t2 = fbm(up * 9.0 + sv + 90.0, 4) * 0.5 + 0.5;
        float3 sulphur = mix(float3(0.80, 0.62, 0.16), float3(0.86, 0.76, 0.46), smoothstep(0.35, 0.7, t1));
        sulphur = mix(sulphur, float3(0.70, 0.42, 0.18), smoothstep(0.6, 0.85, t2) * 0.7);
        // Poles darker and redder (radiation-altered sulphur).
        sulphur = mix(sulphur, float3(0.42, 0.30, 0.22), smoothstep(0.55, 0.85, abs(up.y)) * 0.7);
        float3 ioCol = mix(sulphur, float3(0.72, 0.30, 0.16), vc.z * 0.8);   // red plume rings
        ioCol = mix(ioCol, float3(0.06, 0.05, 0.045), vc.y);                // dark paterae
        float k = saturate(P.volcanism * 1.5);
        col = mix(col, ioCol, k);
        volcLight = vc.w * (0.6 + 0.4 * fbm(up * 120.0 + sv, 2)) * k;
    }
    // Ice shell (Europa): bright water ice criss-crossed by long reddish-brown
    // lineae (double ridges) and mottled chaos terrain.
    if (P.surfaceStyle == 2 && P.kind == 0 && !water) {
        float3 se = P.seedOffset;
        float lin = 0.0;
        for (int i = 0; i < 4; i++) {
            float3 a = normalize(hashVec(int3(i, 61, int(se.x))) + 1e-4);
            float band = abs(dot(up, a) + 0.15 * fbm(up * 2.0 + se + float(i) * 5.0, 3));
            float wav = fract(band * (6.0 + float(i) * 3.0));
            lin = max(lin, 1.0 - smoothstep(0.0, 0.05, abs(wav - 0.5) * 2.0 - 0.92));
        }
        float fine = 1.0 - smoothstep(0.0, 0.12, abs(gnoise(up * 30.0 + se + 3.0)));
        float chaos = smoothstep(0.55, 0.75, fbm(up * 5.0 + se + 44.0, 4) * 0.5 + 0.5);
        float3 iceCol = mix(float3(0.86, 0.84, 0.80), float3(0.76, 0.72, 0.66), fbm(up * 12.0 + se, 3) * 0.5 + 0.5);
        iceCol = mix(iceCol, float3(0.52, 0.36, 0.24), saturate(lin * 0.8 + fine * 0.35));
        iceCol = mix(iceCol, float3(0.60, 0.48, 0.38), chaos * 0.6);
        col = mix(col, iceCol, 0.85);
    }
    // Solid protoplanet (F:N): a magma ocean under a thin, foundering crust.
    // Large molten seas, dark crust rafts broken by glowing cracks, fresh
    // impact scars still hot. Emission (day and night) goes in `lights`;
    // its broad share in `skyglow` lights the steam clouds and haze from below.
    float magma = 0.0, magmaBroad = 0.0;
    if (P.proto == 1) {
        float3 s = P.seedOffset;
        int oct = clamp(4 + I.depth / 2, 4, 9);
        float3 warp;
        float3 mo = magmaOcean(up, h, s, warp);
        float sea = mo.z, melt = mo.x;
        // Crust rafts: polygonal cracks at two scales, wider near the seas.
        float c1 = mo.y;
        float c2 = 1.0 - smoothstep(0.0, 0.04, abs(fbm(up * 34.0 + s + 13.0 + warp * 6.0, max(oct - 3, 2))));
        // Fine fissures for close views (fade in with patch depth).
        float c3 = (1.0 - smoothstep(0.0, 0.05, abs(fbm(up * 260.0 + s + 29.0, 3)))) * smoothstep(5.0, 9.0, float(I.depth));
        float cracks = max(max(c1, c2 * 0.7), c3 * 0.6) * magmaCrackGate(sea);
        // Fresh impacts: craters still glow at the floor.
        float cb = scratch[g * g + y * g + x].z;
        float impact = saturate(cb) * 0.8;
        float pulse = 0.75 + 0.5 * (fbm(up * 14.0 + s + 5.0, oct) * 0.5 + 0.5);
        magma = saturate(max(max(melt, cracks * 0.85), impact)) * pulse;
        magmaBroad = smoothstep(-0.1, 0.15, sea);
        // Day albedo: cooled black-brown crust with a glassy sheen, crusted-over
        // magma skin slightly redder; the glow itself is emitted, not reflected.
        float3 crust = P.rockColor * (0.7 + 0.5 * (fbm(up * 40.0 + s, 4) * 0.5 + 0.5));
        float3 skin = P.rockColor * float3(1.6, 0.9, 0.7);
        col = mix(crust, skin, saturate(melt + cracks * 0.5));
        styleW = float4(0, 0, 0, 1 - melt);   // rough rock on crust, smooth on melt
    }
    // Civilisation (see `civilisation`).
    CivSample cv = civilisation(up, col, water, P, F);
    col = cv.col;
    float lights = cv.lights, urbanOut = cv.urban, skyglow = cv.skyglow, trunkOut = cv.trunk,
          downOut = cv.down, portOut = cv.port, roadOut = cv.road;
    styleW *= 1.0 - urbanOut;
    // Alpha: 1 = water (specular). Land carries a roughness 0...0.45 for the
    // per-pixel relief in the fragment shader: steep, high and rocky ground is
    // rough; plains, sand and snow are smoother.
    float aboveSea = h - (P.waterLevel > -1.0 ? P.waterLevel : 0.0);
    float rough = saturate(0.3 + slope * 6.0 + saturate(aboveSea * 3.0) * 0.5);
    if (col.r > 0.85 && col.b > 0.85) rough *= 0.4;   // snow and ice
    float spec = water ? 1.0 : (P.kind == 0 ? rough * 0.45 : 0.0);
    SurfaceVertex v;
    v.position = c - I.patchCentre;
    v.morph = coarse - c;
    v.normal = water ? up : n;
    v.color = float4(col, spec);
    // Land: micro-relief weights. Sea: water colour and nadir seabed weight
    // (style.w > 0 only on sea vertices, which carry spec = 1).
    v.style = water ? sea : styleW;
    v.lights = lights;
    v.urban = urbanOut;
    v.skyglow = skyglow;
    v.trunk = trunkOut;
    v.downtown = downOut;
    v.port = portOut;
    v.road = roadOut;
    if (P.proto == 1) { v.lights = magma; v.skyglow = magmaBroad * 0.45; }
    // Volcanic hot spots: negative lights = lava glow (shaded orange-red).
    if (volcLight > 0.001) v.lights = -volcLight;
    // Cloud shadow: cloud density where the ray towards the sun crosses the
    // cloud shell, cached with the patch (planet frame). Shadows are soft:
    // fewer octaves than the clouds. The sun direction is the one at
    // generation time; spin is slow, and patches are regenerated often.
    v.shadow = 1.0;
    if (P.kind == 0 && P.cloudCoverage > 0.01) {
        float3x3 R = float3x3(P.planetRot[0].xyz, P.planetRot[1].xyz, P.planetRot[2].xyz);
        float3 sunL = transpose(R) * P.sunDir;
        float mu = dot(up, sunL);
        if (mu > -0.05) {
            float alt = 9.0 / P.radiusKm + P.mountainScale * 0.2;
            float3 q = normalize(up + (sunL - up * mu) * (alt / max(mu, 0.08)));
            v.shadow = 1.0 - 0.65 * cloudDensity(q, P, clamp(3 + I.depth, 5, 9)) * smoothstep(-0.05, 0.1, mu);
        }
    }
    v.cloud = (P.kind == 0 && P.cloudCoverage > 0.01) ? cloudDensity(up, P, clamp(5 + I.depth, 6, 13)) : 0.0;
    out[gid.y * N + gid.x] = v;
    // Skirts: a lowered copy of each edge vertex hides cracks between LOD levels.
    float skirt = 0.04 / float(1 << I.depth) * max(amp * 40.0, 0.02);
    v.position = c * (1.0 - skirt) - I.patchCentre;
    if (gid.y == 0)              out[N * N + 0 * N + gid.x] = v;
    if (int(gid.y) == N - 1)     out[N * N + 1 * N + gid.x] = v;
    if (gid.x == 0)              out[N * N + 2 * N + gid.y] = v;
    if (int(gid.x) == N - 1)     out[N * N + 3 * N + gid.y] = v;
}

// Samples heights at random directions to map water coverage to a sea level.
kernel void sampleHeights(constant PlanetParams &P [[buffer(0)]],
                          constant Plate *plates [[buffer(1)]],
                         device const FieldCell *F [[buffer(6)]],
                          device float *out [[buffer(2)]],
                         device const FeatureGPU *feats [[buffer(7)]],
                          uint id [[thread_position_in_grid]]) {
    float3 d = normalize(hashVec(int3(int(id), 77, 1234)) + 1e-4);
    out[id] = terrainHeight(d, P, plates, F, 3, feats);
}

// Equirectangular albedo map (debug view and editor overview).
kernel void albedoMap(constant PlanetParams &P [[buffer(0)]],
                      constant Plate *plates [[buffer(1)]],
                         device const FieldCell *F [[buffer(6)]],
                      device uchar4 *out [[buffer(2)]],
                      constant uint2 &size [[buffer(3)]],
                      device const GiantStormGPU *storms [[buffer(5)]],
                         device const FeatureGPU *feats [[buffer(7)]],
                      uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= size.x || gid.y >= size.y) return;
    float lon = (float(gid.x) + 0.5) / float(size.x) * 2.0 * M_PI_F - M_PI_F;
    float lat = M_PI_2_F - (float(gid.y) + 0.5) / float(size.y) * M_PI_F;
    float3 d = float3(cos(lat) * cos(lon), sin(lat), cos(lat) * sin(lon));
    float cb = 0, mare = 0;
    float h = P.kind == 0 ? terrainHeightPairB(d, P, plates, F, 6, 6, cb, mare, feats).x : 0.0;
    float wtr; int cls; float4 sea;
    float3 c = P.kind == 0 ? surfaceColor(d, h, 0.0, P, F, wtr, cls, sea, feats) : giantColor(d, P, storms);
    // Same crater/maria albedo as the globe (patchVertices), on dry land only.
    float lake = (P.kind == 0 && P.fieldN > 0) ? sampleField(d, F, P.fieldN).lake : -1e9;
    if (P.kind == 0 && P.craterDensity > 0.001 && !(h < P.waterLevel) && !(h < lake)) {
        c = craterAlbedo(c, d, P, cb, mare);
    }
    c = pow(saturate(c), 1.0 / 2.2);
    out[gid.y * size.x + gid.x] = uchar4(uchar3(c * 255.0), 255);
}

// Terrain height for a list of directions (tests and tools).
kernel void heightsAt(constant PlanetParams &P [[buffer(0)]],
                      constant Plate *plates [[buffer(1)]],
                         device const FieldCell *F [[buffer(6)]],
                      device const float4 *dirs [[buffer(2)]],
                      device float *out [[buffer(3)]],
                      constant int &octaves [[buffer(4)]],
                         device const FeatureGPU *feats [[buffer(7)]],
                      uint id [[thread_position_in_grid]]) {
    out[id] = P.kind == 0 ? terrainHeight(normalize(dirs[id].xyz), P, plates, F, octaves, feats) : 0.0;
}

// Terrain height under the camera, so the camera never sinks into mountains.
kernel void heightAt(constant PlanetParams &P [[buffer(0)]],
                     constant Plate *plates [[buffer(1)]],
                         device const FieldCell *F [[buffer(6)]],
                     device float4 *io [[buffer(2)]],
                         device const FeatureGPU *feats [[buffer(7)]],
                     uint id [[thread_position_in_grid]]) {
    float3 d = normalize(io[0].xyz);
    float h = P.kind == 0 ? terrainHeight(d, P, plates, F, 13, feats) : 0.0;
    io[1] = float4(max(h, P.waterLevel), 0, 0, 0);
}
