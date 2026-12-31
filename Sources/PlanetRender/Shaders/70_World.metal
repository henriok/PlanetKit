#include <metal_stdlib>
using namespace metal;

// Final render (#158): the world at full detail, evaluated per sample rather
// than per patch vertex. Same functions as the real-time patches, so both
// show one world, but with every octave the sample spacing resolves (no
// patch-depth cap) and slope, curvature and normals from finite differences
// at that spacing.

struct WorldSample {
    float height;      // terrain height (units of P.mountainScale)
    float3 albedo;     // linear, day colour
    float3 normal;     // planet frame, from the height field
    float water;       // 1 = sea, lake or river surface
    float4 style;      // forest, plains, sand, rock weights (snow = none)
    float lights;      // night emission (settlements, lava; negative = lava)
    float urban;       // built-up share
};

// Octaves for a sample spacing (radians): the base detail starts at
// frequency 60 and doubles (×2.07) per octave; stop when a wavelength drops
// below two samples. Up to 18 (≈ 2 m on Earth); float precision of the unit
// direction (~6e-8) limits the finest usable octaves.
inline int worldOctaves(float spacing) {
    float f = 60.0; int o = 0;
    while (o < 18 && 1.0 / f > spacing * 2.0) { f *= 2.07; o++; }
    return max(o, 2);
}

inline float worldHeight(float3 d, constant PlanetParams &P, constant Plate *plates, device const FieldCell *F,
                         int oct, device const FeatureGPU *feats, thread float &cb, thread float &mare) {
    return P.kind == 0 ? terrainHeightPairB(d, P, plates, F, oct, oct, cb, mare, feats).x : 0.0;
}

inline WorldSample worldSample(float3 d, float spacing, constant PlanetParams &P, constant Plate *plates,
                               device const FieldCell *F, device const GiantStormGPU *storms,
                               device const FeatureGPU *feats) {
    WorldSample w;
    int oct = worldOctaves(spacing);
    float cb = 0, mare = 0, tmp0, tmp1;
    float h = worldHeight(d, P, plates, F, oct, feats, cb, mare);
    // Tangent frame and neighbours one sample away for slope and curvature.
    float3 t1 = normalize(cross(d, abs(d.y) < 0.9 ? float3(0, 1, 0) : float3(1, 0, 0)));
    float3 t2 = cross(d, t1);
    float e = spacing;
    float hx0 = worldHeight(normalize(d - t1 * e), P, plates, F, oct, feats, tmp0, tmp1);
    float hx1 = worldHeight(normalize(d + t1 * e), P, plates, F, oct, feats, tmp0, tmp1);
    float hy0 = worldHeight(normalize(d - t2 * e), P, plates, F, oct, feats, tmp0, tmp1);
    float hy1 = worldHeight(normalize(d + t2 * e), P, plates, F, oct, feats, tmp0, tmp1);
    float amp = P.mountainScale;
    float lakeLevel = (P.kind == 0 && P.fieldN > 0) ? sampleField(d, F, P.fieldN).lake : -1e9;
    // Water surfaces are flat at their level, like the patch positions.
    auto surf = [&](float hh) { return max(max(hh, P.waterLevel), lakeLevel) * amp; };
    float3 gx = t1 * (2.0 * e) + d * (surf(hx1) - surf(hx0));
    float3 gy = t2 * (2.0 * e) + d * (surf(hy1) - surf(hy0));
    float3 n = normalize(cross(gx, gy));
    if (dot(n, d) < 0) n = -n;
    float slope = 1.0 - dot(n, d);
    bool inLake = h < lakeLevel && h >= P.waterLevel;
    float river = 0.0; int cls = 1; float4 sea = 0.0;
    float3 col = P.kind == 0 ? surfaceColor(d, h, slope * 12.0, P, F, river, cls, sea, feats, true)
                             : giantColor(d, P, storms, 9);
    float4 styleW = float4(0);
    if (P.kind == 0 && !(h < P.waterLevel) && !inLake && river < 0.5) {
        float lap = 0.25 * (hx0 + hx1 + hy0 + hy1) - h;
        float curv = clamp(lap * amp / max(e, 1e-7) * 4.0, -1.0, 1.0);
        // Final surface detail must follow continuous material fractions,
        // not reintroduce the hard class boundaries removed from albedo.
        if (P.fieldN > 0 && P.atmoDensity > 0.05 && P.surfaceStyle == 0 && cls != 3) {
            FieldSample materialField;
            float4 material = vertexBiome(d, h, P, F, materialField, true);
            float exposed = saturate(slope * 12.0 * 2.5 - 0.6);
            float forest = smoothstep(0.65, 0.95, material.w) * (1.0 - exposed);
            float plains = smoothstep(0.05, 0.45, material.w) * (1.0 - forest) * (1.0 - exposed);
            float mineral = max(1.0 - forest - plains, 0.0);
            float sand = (1.0 - smoothstep(0.10, 0.30, materialField.rain)) * (1.0 - exposed) * mineral;
            styleW = float4(forest, plains, sand, mineral - sand);
            float3 forestCol = col, plainsCol = col, sandCol = col, rockCol = col;
            biomeStyle(forestCol, 0, d, h, curv, P, spacing);
            biomeStyle(plainsCol, 1, d, h, curv, P, spacing);
            biomeStyle(sandCol, 2, d, h, curv, P, spacing);
            biomeStyle(rockCol, 4, d, h, curv, P, spacing);
            col = forestCol * styleW.x + plainsCol * styleW.y + sandCol * styleW.z + rockCol * styleW.w;
        } else {
            styleW = biomeStyle(col, cls, d, h, curv, P, spacing);
        }
    }
    if (inLake) {
        float dKm = (lakeLevel - h) * amp * P.radiusKm;
        float3 lw; float lb;
        col = waterOver(P, dKm, mix(col, float3(0.55, 0.50, 0.38), 0.5), lw, lb);
    }
    if (P.kind == 0 && P.craterDensity > 0.001 && !(h < P.waterLevel) && !inLake) col = craterAlbedo(col, d, P, cb, mare);
    bool water = h < P.waterLevel || inLake || river > 0.5;
    CivSample cv = civilisation(d, col, water, P, F);
    w.height = h;
    w.albedo = cv.col;
    w.normal = water ? d : n;
    w.water = water ? 1.0 : 0.0;
    w.style = styleW * (1.0 - cv.urban);
    w.lights = cv.lights;
    w.urban = cv.urban;
    return w;
}

// Equirectangular bake of the full-detail world, one band of rows per
// dispatch (`rowOffset`) so long bakes stay in short command buffers.
// Outputs: albedo (linear RGB, A = water), normal (planet frame, xyz) and
// height (R32F, units of mountainScale).
kernel void worldMaps(constant PlanetParams &P [[buffer(0)]],
                      constant Plate *plates [[buffer(1)]],
                      device const FieldCell *F [[buffer(6)]],
                      device const GiantStormGPU *storms [[buffer(5)]],
                      device const FeatureGPU *feats [[buffer(7)]],
                      constant uint3 &size [[buffer(3)]],            // width, height, row offset
                      texture2d<half, access::write> albedoOut [[texture(0)]],
                      texture2d<half, access::write> normalOut [[texture(1)]],
                      texture2d<float, access::write> heightOut [[texture(2)]],
                      uint2 gid [[thread_position_in_grid]]) {
    uint y = gid.y + size.z;
    if (gid.x >= size.x || y >= size.y) return;
    float lon = (float(gid.x) + 0.5) / float(size.x) * 2.0 * M_PI_F - M_PI_F;
    float lat = M_PI_2_F - (float(y) + 0.5) / float(size.y) * M_PI_F;
    float3 d = float3(cos(lat) * cos(lon), sin(lat), cos(lat) * sin(lon));
    // Sample spacing: the map's latitude step (longitude shrinks with cos lat,
    // but texels near the poles are not meant to add detail there).
    float spacing = M_PI_F / float(size.y);
    WorldSample w = worldSample(d, spacing, P, plates, F, storms, feats);
    uint2 px = uint2(gid.x, y);
    albedoOut.write(half4(half3(w.albedo), half(w.water)), px);
    normalOut.write(half4(half3(w.normal), half(w.urban)), px);
    heightOut.write(float4(w.height, w.lights, 0, 0), px);
}
