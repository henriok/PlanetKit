#include <metal_stdlib>
using namespace metal;

// Final render photo (#159): one path per pixel and pass, accumulated.
// Terrain hit by marching the full-detail height field near the sphere,
// sun shadows through terrain and clouds, volumetric clouds, physical air.

struct PhotoUniforms {
    float4x4 camToWorld;   // camera basis (columns: right, up, forward) in world
    float3 camPos;         // world, planet radii (planet at origin)
    float tanHalfFov;
    uint2 size;            // full image
    uint2 tileOrigin;
    uint pass;             // sample index (seed)
    float aspect;
    float exposure;
    float cloudGain;       // multiple-scattering gain (calibration)
};

inline float photoRand(uint2 px, uint pass, uint k) {
    uint h = hash3(int3(int(px.x), int(px.y), int(pass * 7919u + k * 104729u)));
    return float(h & 0xFFFFFFu) / 16777216.0;
}

inline float3x3 photoRot(constant PlanetParams &P) {
    return float3x3(P.planetRot[0].xyz, P.planetRot[1].xyz, P.planetRot[2].xyz);
}

// Terrain radius at world direction (planet frame lookups), coarse octaves
// for the march, and the max relief bound.
inline float photoGround(float3 wd, constant PlanetParams &P, constant Plate *plates, device const FieldCell *F,
                         device const FeatureGPU *feats, int oct) {
    float3 d = transpose(photoRot(P)) * wd;
    float cb, mare;
    float h = worldHeight(d, P, plates, F, oct, feats, cb, mare);
    float lake = P.fieldN > 0 ? sampleField(d, F, P.fieldN).lake : -1e9;
    return 1.0 + max(max(h, P.waterLevel), lake) * P.mountainScale;
}

// Ray–terrain intersection between t0 and t1 (world, planet radii). Marches
// with steps bounded by the height above ground, refines by bisection.
inline bool photoHit(float3 ro, float3 rd, float t0, float t1, float pixAng, constant PlanetParams &P,
                     constant Plate *plates, device const FieldCell *F, device const FeatureGPU *feats,
                     thread float &tHit) {
    int oct = 9;
    float t = t0, prevT = t0, prevD = 1.0;
    for (int i = 0; i < 400 && t < t1; i++) {
        float3 p = ro + rd * t;
        float r = length(p);
        float d = r - photoGround(p / r, P, plates, F, feats, oct);
        if (d < 0.0) {
            float a = prevT, b = t;
            for (int k = 0; k < 10; k++) {
                float m = 0.5 * (a + b);
                float3 q = ro + rd * m;
                float rq = length(q);
                if (rq - photoGround(q / rq, P, plates, F, feats, oct + 3) < 0.0) b = m; else a = m;
            }
            tHit = b;
            return true;
        }
        prevT = t; prevD = d;
        // Step: a fraction of the clearance (slopes up to ~60°), at least a
        // pixel footprint so the march finishes.
        t += max(d * 0.6, max(pixAng * t * 0.5, 2e-6));
    }
    (void)prevD;
    return false;
}

// Sun visibility at a surface point: terrain (short march towards the sun)
// times cloud transmittance through the deck.
inline float photoSunVis(float3 p, float3 l, float pixAng, constant PlanetParams &P, constant Plate *plates,
                         device const FieldCell *F, device const FeatureGPU *feats, PhotoCloud CL) {
    float r0 = length(p);
    float top = 1.0 + max(P.mountainScale, 1e-5) * 1.2;
    float2 ts = photoSphere(p, l, top);
    float tEnd = max(ts.y, 0.0);
    float t = 4e-6;
    for (int i = 0; i < 48 && t < tEnd; i++) {
        float3 q = p + l * t;
        float rq = length(q);
        float d = rq - photoGround(q / rq, P, plates, F, feats, 8);
        if (d < 0.0) return 0.0;
        t += max(d * 0.8, t * 0.08 + 2e-6);
    }
    (void)r0; (void)pixAng;
    // Clouds towards the sun.
    float vis = 1.0;
    if (P.cloudCoverage > 0.01) {
        float2 tc = photoSphere(p, l, CL.top);
        float2 tb = photoSphere(p, l, CL.base);
        float c0 = max(tb.y, 0.0), c1 = tc.y;
        if (c1 > c0) {
            const int N = 10;
            float dt = (c1 - c0) / N, od = 0;
            for (int i = 0; i < N; i++) od += photoCloudDensity(p + l * (c0 + (float(i) + 0.5) * dt), CL, P, F) * dt;
            vis = exp(-od * P.radiusKm);
        }
    }
    return vis;
}

// Surface radiance at a hit: Lambert land (albedo / π), water with Fresnel
// sky reflection and a GGX sun glint, sky light from above, night lights.
// The real-time palette is display-referred: tuned to read well under the
// real-time lighting. A photo needs surface reflectance. Measured against
// DSCOVR/EPIC discs: open ocean leaves ~0.03–0.06 (the blue comes from the air
// above it, not the water), and land seen from orbit is a muted olive-brown —
// canopy greens are narrow-band and far less saturated than the palette.
// PHOTO_CAL lets the calibration be tuned against reference photos.
inline float3 photoReflectance(float3 a, bool water, constant PlanetParams &P) {
    float y = dot(a, float3(0.2126, 0.7152, 0.0722));
    if (water) return max(mix(float3(y), a, 0.3) * 0.5, 0.0);
    // Ice and snow keep their brightness; everything else loses saturation.
    float snow = smoothstep(0.55, 0.75, y);
    float3 land = mix(float3(y), a, 0.4) * 0.85;
    land *= float3(1.12, 0.96, 0.84);          // soil and litter show through canopy
    return mix(land, a * 0.95, snow);
}

inline float3 photoSurface(float3 p, float3 rd, float pixAng, float3 l, constant PlanetParams &P,
                           constant Plate *plates, device const FieldCell *F, device const GiantStormGPU *storms,
                           device const FeatureGPU *feats, PhotoAir A, PhotoCloud CL, float3 sunE) {
    float3x3 R = photoRot(P);
    float3 up = normalize(p);
    float3 d = transpose(R) * up;
    float spacing = max(pixAng * length(p - P.cameraRel), 2e-7);
    WorldSample w = worldSample(d, spacing, P, plates, F, storms, feats);
    w.albedo = photoReflectance(w.albedo, w.water > 0.5, P);
    float3 n = R * w.normal;
    float3 v = -rd;
    float3 ts = photoTransSun(p, l, A);
    float vis = photoSunVis(p, l, pixAng, P, plates, F, feats, CL);
    float3 sun = sunE * ts * vis;
    // Sky light: from the zenith transmittance, with cloud cover dimming it.
    float3 skyE = sunE * (1.0 - photoTransSun(up * 1.0001, up, A)) * saturate(dot(up, l) + 0.25) * 0.35;
    float3 col;
    if (w.water > 0.5) {
        // Wind-roughened water: slope variance from the Cox–Munk wind (~7 m/s).
        float3 h = normalize(l + v);
        float nh = saturate(dot(n, h)), nv = saturate(dot(n, v)), nl = saturate(dot(n, l));
        float a2 = 0.02;
        float D = a2 / (M_PI_F * pow(nh * nh * (a2 - 1.0) + 1.0, 2.0));
        float F0 = 0.02, Fv = F0 + (1.0 - F0) * pow(1.0 - nv, 5.0);
        float G = nl * nv / max(mix(nl, 1.0, 0.1) * mix(nv, 1.0, 0.1), 1e-4);
        float spec = D * Fv * G / max(4.0 * nl * nv, 1e-4);
        // Body colour from below the surface (albedo already holds the water column).
        col = w.albedo / M_PI_F * (sun * nl + skyE) * (1.0 - Fv) + sun * spec * nl;
        col += skyE * Fv * 1.5;   // reflected sky
    } else {
        float nl = saturate(dot(n, l));
        col = w.albedo / M_PI_F * (sun * nl + skyE * (0.6 + 0.4 * dot(n, up)));
    }
    // Night lights (emitted), unaffected by the sun.
    float night = 1.0 - smoothstep(-0.1, 0.05, dot(up, l));
    if (w.lights > 0.0) col += cityLightColor(P) * w.lights * night * 0.06 * P.population;
    else if (w.lights < 0.0) col += float3(1.0, 0.4, 0.1) * -w.lights * 0.05;
    return col;
}

// One sample per pixel of a tile, added to the accumulation buffer (linear
// radiance, sun irradiance = 1). Order along the ray: air down to the cloud
// deck, clouds (volumetric, sunlit with powder and forward scattering), air
// below, then the ground or space.
kernel void photoPass(constant PlanetParams &P [[buffer(0)]],
                      constant Plate *plates [[buffer(1)]],
                      device const FieldCell *F [[buffer(6)]],
                      device const GiantStormGPU *storms [[buffer(5)]],
                      device const FeatureGPU *feats [[buffer(7)]],
                      constant PhotoUniforms &U [[buffer(3)]],
                      device float4 *accum [[buffer(4)]],
                      uint2 gid [[thread_position_in_grid]]) {
    uint2 px = U.tileOrigin + gid;
    if (px.x >= U.size.x || px.y >= U.size.y) return;
    float2 j = float2(photoRand(px, U.pass, 0), photoRand(px, U.pass, 1));
    float2 ndc = (float2(px) + j) / float2(U.size) * 2.0 - 1.0;
    ndc.y = -ndc.y;
    float3 rdC = normalize(float3(ndc.x * U.tanHalfFov * U.aspect, ndc.y * U.tanHalfFov, 1.0));
    float3 rd = normalize((U.camToWorld * float4(rdC, 0)).xyz);
    float3 ro = U.camPos;
    float pixAng = 2.0 * U.tanHalfFov / float(U.size.y);
    float3 l = P.sunDir;
    float3 sunE = float3(1.0);
    PhotoAir A = photoAir(P);
    PhotoCloud CL = photoCloudLayer(P);
    float jit = photoRand(px, U.pass, 2);
    float3 col = 0, T = 1.0;
    float2 tA = photoSphere(ro, rd, A.top);
    float tTerrainTop = 1.0 + max(P.mountainScale, 1e-5) * 1.2;
    float2 tG = photoSphere(ro, rd, tTerrainTop);
    float2 tCore = photoSphere(ro, rd, 1.0 + min(P.waterLevel, 0.0) * P.mountainScale - 0.002);
    float tHit = 1e30;
    bool hit = false;
    if (tG.y > max(tG.x, 0.0)) {
        float t1 = tCore.y > tCore.x && tCore.x > 0 ? tCore.x : tG.y;
        hit = photoHit(ro, rd, max(tG.x, 0.0), t1, pixAng, P, plates, F, feats, tHit);
    }
    float tEnd = hit ? tHit : tA.y;
    if (P.atmoDensity > 0.001 && tA.y > max(tA.x, 0.0)) {
        float a0 = max(tA.x, 0.0);
        // Cloud deck interval along the ray, inside [a0, tEnd].
        float2 cT = photoSphere(ro, rd, CL.top), cB = photoSphere(ro, rd, CL.base);
        float c0 = max(cT.x, a0), c1 = min(cT.y, tEnd);
        if (cB.y > cB.x && cB.x > c0) c1 = min(c1, cB.x);   // stop at the deck base on the way down
        bool clouds = P.cloudCoverage > 0.01 && c1 > c0;
        float3 tr;
        float seg0 = clouds ? c0 : tEnd;
        col += photoAirLight(ro, rd, a0, seg0, l, A, jit, tr) * sunE;
        T *= tr;
        if (clouds) {
            const int N = 64;
            float dt = (c1 - c0) / N;
            float cosT = dot(rd, l);
            float phase = mix(photoPhaseM(cosT, 0.8), photoPhaseM(cosT, -0.3), 0.3);
            for (int i = 0; i < N && max(T.x, max(T.y, T.z)) > 0.01; i++) {
                float3 p = ro + rd * (c0 + (float(i) + jit) * dt);
                float sig = photoCloudDensity(p, CL, P, F) * P.radiusKm;   // per radius
                if (sig <= 0.0) continue;
                // Light from the sun through the cloud above this point.
                float2 ls = photoSphere(p, l, CL.top);
                float od = 0; const int M = 6; float ldt = max(ls.y, 0.0) / M;
                for (int k = 0; k < M; k++) od += photoCloudDensity(p + l * (float(k) + 0.5) * ldt, CL, P, F) * ldt;
                od *= P.radiusKm;
                // Single scattering (dual-lobe phase) plus a multiple-scattering
                // term: in a thick cloud (single-scattering albedo ~0.999) light
                // diffuses through many bounces, keeping sunlit tops bright white
                // (reflectance ~0.7–0.8) and only bases dark. Octave form after
                // Wrenninge: each order sees less extinction and a flatter phase.
                float3 ts = photoTransSun(p, l, A);
                float ms = 0, ai = 1, bi = 1;
                for (int o = 0; o < 4; o++) {
                    float ph = mix(phase, 1.0 / (4.0 * M_PI_F), 1.0 - ai);
                    ms += ai * exp(-od * bi) * ph;
                    ai *= 0.6; bi *= 0.35;
                }
                float powder = 1.0 - exp(-sig * dt * 2.0);
                float3 Ls = sunE * ts * ms * mix(1.0, powder * 2.0, 0.25) * U.cloudGain;
                float3 ambient = sunE * ts * 0.03 * saturate(dot(normalize(p), l) + 0.3);
                float a = exp(-sig * dt);
                col += T * (Ls + ambient) * P.cloudColor * (1.0 - a);
                T *= a;
            }
            float3 tr2;
            float b0 = c1, b1 = tEnd;
            if (b1 > b0) { col += T * photoAirLight(ro, rd, b0, b1, l, A, jit, tr2) * sunE; T *= tr2; }
        }
    }
    if (hit && max(T.x, max(T.y, T.z)) > 0.001) {
        float3 p = ro + rd * tHit;
        col += T * photoSurface(p, rd, pixAng, l, P, plates, F, storms, feats, A, CL, sunE);
    } else if (!hit) {
        // Sun disc (limb-darkened) behind the air; stars are added on the CPU.
        float c = dot(rd, l);
        if (c > cos(max(P.sunAngularRadius, 0.0047))) col += T * P.sunColor * 2000.0;
    }
    uint i = px.y * U.size.x + px.x;
    accum[i] += float4(col, 1.0);
}
