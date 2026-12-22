#include <metal_stdlib>
using namespace metal;

// System view (view 1) summaries: the same procedural functions as the planet
// view, evaluated once on an equirectangular grid so a distant planet can be
// drawn as a small textured sphere.

// Colour map with clouds composited (what the planet looks like from afar)
// and a separate emission map for bodies that glow on their own.
kernel void summaryMaps(constant PlanetParams &P [[buffer(0)]],
                        constant Plate *plates [[buffer(1)]],
                        device const FieldCell *F [[buffer(6)]],
                        device uchar4 *colorOut [[buffer(2)]],
                        device uchar4 *emitOut [[buffer(4)]],
                        constant uint2 &size [[buffer(3)]],
                        device const GiantStormGPU *storms [[buffer(5)]],
                        device const FeatureGPU *feats [[buffer(7)]],
                        uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= size.x || gid.y >= size.y) return;
    float lon = (float(gid.x) + 0.5) / float(size.x) * 2.0 * M_PI_F - M_PI_F;
    float lat = M_PI_2_F - (float(gid.y) + 0.5) / float(size.y) * M_PI_F;
    float3 d = float3(cos(lat) * cos(lon), sin(lat), cos(lat) * sin(lon));
    float3 s = P.seedOffset;
    float cb = 0, mare = 0;
    float h = P.kind == 0 ? terrainHeightPairB(d, P, plates, F, 6, 6, cb, mare, feats).x : 0.0;
    float wtr; int cls; float4 sea;
    float3 c = P.kind == 0 ? surfaceColor(d, h, 0.0, P, F, wtr, cls, sea, feats) : giantColor(d, P, storms);
    float lake = (P.kind == 0 && P.fieldN > 0) ? sampleField(d, F, P.fieldN).lake : -1e9;
    bool dry = !(h < P.waterLevel) && !(h < lake);
    if (P.kind == 0 && P.craterDensity > 0.001 && dry) c = craterAlbedo(c, d, P, cb, mare);

    float3 glow = 0;
    if (P.kind != 0 || P.proto == 2) glow = giantEmission(d, P);
    if (P.proto == 1) {
        // Magma ocean, as in patchVertices at low detail: molten seas and
        // glowing cracks between dark crust rafts.
        float3 warp;
        float3 mo = magmaOcean(d, h, s, warp);
        float melt = mo.x;
        float cracks = mo.y * magmaCrackGate(mo.z);
        float magma = saturate(max(max(melt, cracks * 0.85), saturate(cb) * 0.8));
        float3 crust = P.rockColor * (0.7 + 0.5 * (fbm(d * 40.0 + s, 4) * 0.5 + 0.5));
        c = mix(crust, P.rockColor * float3(1.6, 0.9, 0.7), saturate(melt + cracks * 0.5));
        glow = float3(1.0, 0.35, 0.08) * magma * 1.2;
    }
    if (P.kind == 0 && P.volcanism > 0.001 && P.proto == 0) {
        float4 vc = volcanoes(d, s, P.volcanism);
        glow += float3(1.0, 0.3, 0.05) * vc.w * 0.8;
    }
    // Clouds and haze over everything, as seen from orbit.
    if (P.kind == 0 && P.cloudCoverage > 0.01) {
        float cl = cloudDensity(d, P, 6);
        c = mix(c, P.cloudColor * 0.9, saturate(cl));
        glow *= 1.0 - 0.6 * saturate(cl);
    }
    if (P.haze > 0.001) c = mix(c, P.atmoColor * 0.8, saturate(P.haze * 0.6));
    uint i = gid.y * size.x + gid.x;
    colorOut[i] = uchar4(uchar3(pow(saturate(c), 1.0 / 2.2) * 255.0), 255);
    emitOut[i] = uchar4(uchar3(pow(saturate(glow), 1.0 / 2.2) * 255.0), 255);
}

// Melt share 0…1 of a solid protoplanet (F:N) at given directions, as the
// summary emission map computes it (6 octaves, fresh impacts glow): the
// global layer's melt field (#105). Settled bodies get 0.
kernel void meltAt(constant PlanetParams &P [[buffer(0)]],
                   constant Plate *plates [[buffer(1)]],
                   device const FieldCell *F [[buffer(6)]],
                   device const float4 *dirs [[buffer(2)]],
                   device float *out [[buffer(3)]],
                   device const FeatureGPU *feats [[buffer(7)]],
                   uint id [[thread_position_in_grid]]) {
    if (P.proto != 1 || P.kind != 0) { out[id] = 0.0; return; }
    float3 d = normalize(dirs[id].xyz);
    float cb = 0, mare = 0;
    float h = terrainHeightPairB(d, P, plates, F, 6, 6, cb, mare, feats).x;
    float3 warp;
    float3 mo = magmaOcean(d, h, P.seedOffset, warp);
    out[id] = saturate(max(max(mo.x, mo.y * magmaCrackGate(mo.z) * 0.85), saturate(cb) * 0.8));
}

// Radial ring density 0…1 from inner to outer edge.
kernel void ringProfile(constant PlanetParams &P [[buffer(0)]],
                        device float *out [[buffer(2)]],
                        constant uint &count [[buffer(3)]],
                        uint gid [[thread_position_in_grid]]) {
    if (gid >= count) return;
    float x = (float(gid) + 0.5) / float(count);
    if (P.proto == 1) {
        // Debris ring: average the clumps around the ring.
        float r = mix(P.ringInner, P.ringOuter, x), acc = 0;
        for (int k = 0; k < 16; k++) {
            float t = float(k) / 16.0 * 2.0 * M_PI_F;
            acc += debrisDensity(x, float2(cos(t), sin(t)) * r, P);
        }
        out[gid] = acc / 16.0;
    } else {
        out[gid] = ringDensity(x, P);
    }
}
