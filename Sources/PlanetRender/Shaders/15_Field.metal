// Global-layer field: per-cell values on the gnomonic cube grid (PlanetGen.CubeGrid),
// read with bilinear interpolation. A structured buffer, not a texture: vertices
// sample it once when a patch is generated.
#include <metal_stdlib>
using namespace metal;

struct FieldCell {
    float4 a;   // x: erosion height delta, y: temperature °C, z: rain 0...1, w: river 0...1
    float4 b;   // rgb: biome albedo (linear, debug), w: cell height (eroded)
};

struct FieldSample {
    float dh, temperature, rain, river;
    float3 biome;
    float cellHeight;
};

// Face frames: must match CubeGrid.axes in Swift.
inline void fieldFace(float3 d, thread int &f, thread float &a, thread float &b) {
    float3 ad = abs(d);
    float3 m, u, v;
    if (ad.x >= ad.y && ad.x >= ad.z) {
        if (d.x > 0) { f = 0; m = float3(1,0,0); u = float3(0,0,-1); v = float3(0,1,0); }
        else         { f = 1; m = float3(-1,0,0); u = float3(0,0,1); v = float3(0,1,0); }
    } else if (ad.y >= ad.z) {
        if (d.y > 0) { f = 2; m = float3(0,1,0); u = float3(1,0,0); v = float3(0,0,-1); }
        else         { f = 3; m = float3(0,-1,0); u = float3(1,0,0); v = float3(0,0,1); }
    } else {
        if (d.z > 0) { f = 4; m = float3(0,0,1); u = float3(1,0,0); v = float3(0,1,0); }
        else         { f = 5; m = float3(0,0,-1); u = float3(-1,0,0); v = float3(0,1,0); }
    }
    float3 p = d / dot(d, m);
    a = dot(p, u); b = dot(p, v);
}

inline void faceFrame(int f, thread float3 &m, thread float3 &u, thread float3 &v) {
    switch (f) {
        case 0: m = float3(1,0,0);  u = float3(0,0,-1); v = float3(0,1,0); break;
        case 1: m = float3(-1,0,0); u = float3(0,0,1);  v = float3(0,1,0); break;
        case 2: m = float3(0,1,0);  u = float3(1,0,0);  v = float3(0,0,-1); break;
        case 3: m = float3(0,-1,0); u = float3(1,0,0);  v = float3(0,0,1); break;
        case 4: m = float3(0,0,1);  u = float3(1,0,0);  v = float3(0,1,0); break;
        default: m = float3(0,0,-1); u = float3(-1,0,0); v = float3(0,1,0); break;
    }
}

// Cell (i, j) of face f; indices off the face wrap onto the neighbouring face,
// so interpolation is continuous across cube edges.
inline FieldCell fieldCell(device const FieldCell *F, int n, int f, int i, int j) {
    if (i < 0 || j < 0 || i >= n || j >= n) {
        float3 m, u, v; faceFrame(f, m, u, v);
        float a = (float(i) + 0.5) / float(n) * 2 - 1, b = (float(j) + 0.5) / float(n) * 2 - 1;
        float aa, bb; fieldFace(normalize(m + u * a + v * b), f, aa, bb);
        i = clamp(int((aa + 1) * 0.5 * float(n)), 0, n - 1);
        j = clamp(int((bb + 1) * 0.5 * float(n)), 0, n - 1);
    }
    return F[(f * n + j) * n + i];
}

inline FieldSample sampleField(float3 d, device const FieldCell *F, int n) {
    FieldSample s = { 0, 15, 0.5, 0, float3(0.2, 0.3, 0.1), 0 };
    if (n <= 0) return s;
    int f; float a, b;
    fieldFace(d, f, a, b);
    // Continuous cell coordinates; cell centres at integer + 0.5.
    float x = (a + 1) * 0.5 * float(n) - 0.5;
    float y = (b + 1) * 0.5 * float(n) - 0.5;
    int x0 = int(floor(x)), y0 = int(floor(y));
    float tx = x - float(x0), ty = y - float(y0);
    FieldCell c00 = fieldCell(F, n, f, x0, y0), c10 = fieldCell(F, n, f, x0 + 1, y0);
    FieldCell c01 = fieldCell(F, n, f, x0, y0 + 1), c11 = fieldCell(F, n, f, x0 + 1, y0 + 1);
    float4 A = mix(mix(c00.a, c10.a, tx), mix(c01.a, c11.a, tx), ty);
    float4 B = mix(mix(c00.b, c10.b, tx), mix(c01.b, c11.b, tx), ty);
    s.dh = A.x; s.temperature = A.y; s.rain = A.z; s.river = A.w;
    s.biome = B.rgb; s.cellHeight = B.w;
    return s;
}

// Biome albedo (linear) and vegetated fraction; order and values mirror
// PlanetGen.Biome. Classified per vertex from the smooth temperature and rain
// fields, so borders follow noise and terrain instead of the coarse grid.
inline float4 biomeAlbedo(float t, float r, float km, float veg, bool water) {
    if (!water) return r < 0.15 ? float4(0.42, 0.33, 0.21, 0) : float4(0.28, 0.25, 0.22, 0);
    if (t < -10) return float4(0.90, 0.92, 0.95, 0);                 // ice sheet
    if (veg < 0.05) return t < 0 ? float4(0.90, 0.92, 0.95, 0)
                         : (r < 0.15 ? float4(0.42, 0.33, 0.21, 0) : float4(0.28, 0.25, 0.22, 0));
    if (km > 3.5 && t < 2) return float4(0.30, 0.28, 0.26, 0);       // alpine
    if (t < -2) return float4(0.22, 0.22, 0.17, 0.35);               // tundra
    if (t < 5) return r < 0.15 ? float4(0.22, 0.22, 0.17, 0.35) : float4(0.09, 0.17, 0.10, 1);
    if (t < 20) {
        if (r < 0.12) return float4(0.42, 0.33, 0.21, 0);            // desert
        if (r < 0.28) return float4(0.17, 0.22, 0.08, 0.7);          // grassland
        if (r < 0.38) return float4(0.26, 0.25, 0.13, 0.5);          // shrubland
        return r > 0.7 ? float4(0.06, 0.20, 0.08, 1) : float4(0.12, 0.25, 0.09, 1);
    }
    if (r < 0.15) return float4(0.42, 0.33, 0.21, 0);
    if (r < 0.4) return float4(0.28, 0.26, 0.11, 0.7);               // savanna
    return r > 0.65 ? float4(0.05, 0.18, 0.05, 1) : float4(0.18, 0.28, 0.08, 1);
}

// Biome at a vertex: warped field lookup, vertex-height lapse rate, noisy
// climate, and four jittered classifications averaged for soft but fractal edges.
inline float4 vertexBiome(float3 dir, float h, constant PlanetParams &P, device const FieldCell *F,
                          thread FieldSample &fs) {
    float3 s = P.seedOffset;
    float cell = 2.0 / float(max(P.fieldN, 1));
    float3 warp = float3(fbm(dir * 25.0 + s + 1.3, 5), fbm(dir * 25.0 + s + 8.1, 5), fbm(dir * 25.0 + s + 4.7, 5));
    fs = sampleField(normalize(dir + warp * cell * 2.5), F, P.fieldN);
    float kmPerUnit = P.mountainScale * P.radiusKm;
    float hCell = fs.cellHeight;
    float t = fs.temperature - (h - hCell) * kmPerUnit * 6.5;
    bool water = P.waterLevel > -1.0;
    float km = max(h - (water ? P.waterLevel : 0.0), 0.0) * kmPerUnit;
    float4 acc = 0;
    for (int k = 0; k < 4; k++) {
        float nt = fbm(dir * 60.0 + s + float(k) * 3.7, 4);
        float nr = fbm(dir * 60.0 + s + float(k) * 5.3 + 20.0, 4);
        acc += biomeAlbedo(t + nt * 3.0, saturate(fs.rain + nr * 0.06), km, P.vegetation, water);
    }
    return acc * 0.25;
}
