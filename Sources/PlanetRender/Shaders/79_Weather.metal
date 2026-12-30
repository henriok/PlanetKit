#include <metal_stdlib>
using namespace metal;

// Final render photo (#159): synoptic weather. Real cloud cover from orbit is
// organised by the circulation, not by isotropic noise:
//  - ITCZ: a ragged band of convective clusters near the thermal equator.
//  - Subtropical highs (~20–35°): mostly clear, with open-cell cumulus over sea.
//  - Storm tracks (~40–65°): extratropical cyclones, each a comma — a spiral
//    head around the low and a long cold-front tail trailing equatorwards.
//  - Trade-wind cumulus streets, aligned with the easterlies.
// Rain from the climate field modulates all of it, so wet regions are cloudy.

// Cellular noise: distance to the nearest and second-nearest feature point.
inline float2 photoWorley(float3 p) {
    int3 c = int3(floor(p));
    float d1 = 9.0, d2 = 9.0;
    for (int z = -1; z <= 1; z++) for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
        int3 k = c + int3(x, y, z);
        float3 f = float3(k) + 0.5 + 0.45 * hashVec(k);
        float d = length(p - f);
        if (d < d1) { d2 = d1; d1 = d; } else if (d < d2) d2 = d;
    }
    return float2(d1, d2);
}

// One extratropical cyclone centred at c (unit vector) with radius rad
// (radians). Returns cloud added at d: spiral head plus trailing cold front.
inline float photoCyclone(float3 d, float3 c, float rad, float hemi, float3 seed) {
    float3 east = normalize(cross(float3(0, 1, 0), c) + 1e-5);
    float3 north = cross(c, east);
    float3 rel = d - c * dot(d, c);
    float x = dot(rel, east) / rad, y = dot(rel, north) / rad;
    float r = length(float2(x, y));
    if (r > 3.5) return 0.0;
    float th = atan2(y, x) * hemi;            // counter-clockwise in the north
    // Logarithmic spiral arms wound into the low.
    float arm = sin(th * 1.0 - log(max(r, 0.05)) * 3.2 + fbm(d * 30.0 + seed, 3) * 1.5);
    float head = smoothstep(0.1, 0.8, arm) * exp(-r * r * 0.9);
    // Clear dry slot wrapping in behind the low (west/equatorward side).
    float slot = smoothstep(0.3, 0.0, abs(th + 2.2) - 0.4) * exp(-r * r * 1.5);
    // Cold front: a narrow band from the low curving south-west (equatorward).
    float fy = -y * hemi;                     // distance towards the equator
    float fx = x + 0.35 * fy * fy - 0.4 * fy; // the front bows eastward
    float front = exp(-fx * fx * 22.0) * smoothstep(-0.2, 0.3, fy) * (1.0 - smoothstep(1.8, 3.2, fy));
    // Warm front ahead (east) of the low, broader and shorter.
    float warm = exp(-pow(y * hemi - 0.1 * x, 2.0) * 10.0) * smoothstep(-0.1, 0.4, x) * (1.0 - smoothstep(0.9, 1.8, x));
    // Head core closes over the centre.
    float core = exp(-r * r * 6.0);
    return saturate(max(max(head, core * 0.9), max(front, warm * 0.8)) - slot * 0.9);
}

// Cloud fraction 0…1 and a convective-ness hint (towers) at direction d.
// Threshold range on the structure field, calibrated with the zonal
// profile printed by `PHOTO_WEATHER_MAP=1`.
#define U_THR_HI 0.62
#define U_THR_LO 0.12
inline float2 photoWeather(float3 d, constant PlanetParams &P, device const FieldCell *F) {
    float3 s = P.seedOffset;
    float cov = P.cloudCoverage;
    // Warp latitude a little so belts meander like real ones.
    float lat = asin(clamp(d.y, -1.0, 1.0)) + fbm(d * 3.0 + s + 2.0, 4) * 0.06;
    float alat = abs(lat), hemi = sign(lat + 1e-4);
    float rain = P.fieldN > 0 ? sampleField(d, F, P.fieldN).rain : 0.5;
    float ocean = 1.0;
    // ITCZ: convective clusters near the equator.
    float itczBand = exp(-pow((lat - 0.06 * sin(safeLon(d.z, d.x) * 2.0)) / 0.09, 2.0));
    float2 wc = photoWorley(d * 28.0 + s);
    float clusters = smoothstep(0.55, 0.15, wc.x) * (0.6 + 0.4 * fbm(d * 60.0 + s, 4));
    float itcz = itczBand * clusters;
    // Trade cumulus streets (5–25°): stretched along the easterlies.
    float3 dq = float3(d.x, d.y * 6.0, d.z);
    float streets = smoothstep(0.62, 0.8, fbm(dq * 90.0 + s + 5.0, 4) * 0.5 + 0.5);
    float trades = smoothstep(0.06, 0.12, alat) * (1.0 - smoothstep(0.3, 0.45, alat)) * streets * 0.55;
    // Subtropical open/closed cells over the oceans (stratocumulus decks).
    float2 oc = photoWorley(d * 70.0 + s + 11.0);
    float cells = smoothstep(0.02, 0.18, oc.y - oc.x);
    float strato = smoothstep(0.3, 0.42, alat) * (1.0 - smoothstep(0.55, 0.65, alat)) * cells * 0.6 * ocean;
    // Storm track cyclones: a lattice of lows along 40–65° per hemisphere.
    float cyc = 0.0;
    for (int i = 0; i < 10; i++) {
        float3 h = hashVec(int3(i, 91, int(s.x * 13.0)));
        float h2 = hashVec(int3(i, 37, int(s.y * 11.0))).x;
        float clat = (i % 2 == 0 ? 1.0 : -1.0) * (0.75 + 0.25 * h.x);
        float clon = float(i / 2) * 1.2566 + h.y * 0.5 + P.weatherDays * 0.08;
        float3 c = float3(cos(clat) * cos(clon), sin(clat), cos(clat) * sin(clon));
        cyc = max(cyc, photoCyclone(d, c, 0.16 + 0.07 * h.z, sign(clat), s + float(i)) * (0.75 + 0.25 * h2));
    }
    // Polar and storm-track background stratus.
    float track = smoothstep(0.6, 0.8, alat) * smoothstep(0.45, 0.7, fbm(d * 8.0 + s + 3.0, 5) * 0.5 + 0.5) * 0.7;
    // Structure: features push up, a broad warped field fills between them.
    float broad = fbm(d * 5.0 + 0.5 * float3(fbm(d * 3.0 + s, 3), fbm(d * 3.0 + s + 4.0, 3), 0) + s + 3.0, 6) * 0.5 + 0.5;
    float feat = max(max(itcz, cyc), max(max(trades, strato), track));
    float S = broad * 0.55 + feat * 0.55;
    // Wet climate thickens cloud, dry climate (deserts) erodes it.
    S += (saturate(rain * 1.4) - 0.5) * 0.12;
    // Fine edge break-up so no boundary is smooth.
    S += (fbm(d * 180.0 + s + 9.0, 5)) * 0.08;
    // Zonal cloud fraction of Earth (ISCCP/MODIS), scaled by coverage
    // (0.55 ≈ Earth); the threshold is set so that fraction is covered.
    float T = mix(0.62, 0.45, smoothstep(0.05, 0.35, alat));
    T = mix(T, 0.6, smoothstep(0.4, 0.75, alat));
    T = mix(T, 0.8, smoothstep(0.8, 1.05, alat));
    T = mix(T, 0.6, smoothstep(1.15, 1.45, alat));
    T = saturate(T * cov / 0.55);
    float thr = mix(U_THR_HI, U_THR_LO, T);
    // Optical thickness grows with how far the structure clears the
    // threshold: most cloud by area is thin, the cores are thick.
    float f = smoothstep(thr - 0.05, thr + 0.07, S) * mix(0.12, 1.0, smoothstep(thr, thr + 0.35, S));
    float towers = max(itcz, trades * 0.5) * (1.0 - smoothstep(0.3, 0.5, alat));
    (void)hemi;
    return float2(f, towers);
}

// Diagnostics: the weather field as an equirectangular map (x: cloud, y: towers).
kernel void photoWeatherMap(constant PlanetParams &P [[buffer(0)]],
                            device const FieldCell *F [[buffer(6)]],
                            device float2 *out [[buffer(4)]],
                            constant uint2 &size [[buffer(3)]],
                            uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= size.x || gid.y >= size.y) return;
    float lon = (float(gid.x) + 0.5) / float(size.x) * 2.0 * M_PI_F - M_PI_F;
    float lat = M_PI_F * 0.5 - (float(gid.y) + 0.5) / float(size.y) * M_PI_F;
    float3 d = float3(cos(lat) * cos(lon), sin(lat), cos(lat) * sin(lon));
    out[gid.y * size.x + gid.x] = photoWeather(d, P, F);
}
