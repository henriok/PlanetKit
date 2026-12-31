// Global-layer field: per-cell values on the gnomonic cube grid (PlanetGen.CubeGrid),
// read with bilinear interpolation. A structured buffer, not a texture: vertices
// sample it once when a patch is generated.
#include <metal_stdlib>
using namespace metal;

struct FieldCell {
    float4 a;   // x: erosion height delta, y: temperature °C, z: rain 0...1, w: river 0...1
    float4 b;   // x: downstream cell, y: river there, z: lake level, w: cell height (eroded)
    float4 c;   // x: rural density 0...1, y: urban 0...1, z: road mask (8 neighbour bits), w: unused
    float4 d;   // city whose centre lies in this cell: xyz exact centre direction, w size (negative = coastal), 0 = none
};

struct FieldSample {
    float dh, temperature, rain, river;
    float3 biome;
    float cellHeight;
    float lake;       // lake surface height, very negative where none
    float rural, urban;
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
    FieldSample s = { 0, 15, 0.5, 0, float3(0.2, 0.3, 0.1), 0, -1e9, 0, 0 };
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
    float4 C = mix(mix(c00.c, c10.c, tx), mix(c01.c, c11.c, tx), ty);
    s.rural = C.x; s.urban = C.y;
    // Lake level: nearest-cell (not interpolated, -1e9 would smear), so the
    // shoreline comes from the vertex height crossing the level.
    int nx = clamp(int(floor(x + 0.5)), 0, n - 1), ny = clamp(int(floor(y + 0.5)), 0, n - 1);
    s.lake = F[(f * n + ny) * n + nx].b.z;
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

// Continuous climate materials: ecotones mix canopy, grass, mineral soil and
// snow rather than averaging a few discontinuous biome classifications.
inline float4 biomeMixture(float t, float r, float km, float veg, bool water) {
    float4 desert = float4(0.42, 0.33, 0.21, 0);
    float4 mineral = float4(0.28, 0.25, 0.22, 0);
    float4 soil = mix(desert, mineral, smoothstep(0.08, 0.24, r));
    if (!water) return soil;
    float growth = smoothstep(0.02, 0.15, veg) * smoothstep(-9.0, 4.0, t);
    float wet = smoothstep(0.08, 0.24, r);
    float forest = smoothstep(0.25, 0.50, r);
    float tropical = smoothstep(16.0, 26.0, t);
    float4 grass = mix(float4(0.22, 0.22, 0.17, 0.35),
                       float4(0.17, 0.22, 0.08, 0.7), smoothstep(-3.0, 10.0, t));
    grass = mix(grass, float4(0.28, 0.26, 0.11, 0.7), tropical);
    float4 canopy = mix(float4(0.09, 0.17, 0.10, 1),
                        float4(0.12, 0.25, 0.09, 1), smoothstep(2.0, 12.0, t));
    canopy = mix(canopy, float4(0.18, 0.28, 0.08, 1), tropical);
    float4 rainforest = mix(float4(0.06, 0.20, 0.08, 1),
                            float4(0.05, 0.18, 0.05, 1), tropical);
    canopy = mix(canopy, rainforest, smoothstep(0.55, 0.80, r));
    float4 col = mix(soil, mix(grass, canopy, forest), wet * growth);
    float alpine = smoothstep(2.7, 4.2, km) * (1.0 - smoothstep(-1.0, 6.0, t));
    col = mix(col, float4(0.30, 0.28, 0.26, 0), alpine);
    float snow = 1.0 - smoothstep(-15.0, -6.0, t);
    return mix(col, float4(0.90, 0.92, 0.95, 0), snow);
}

// Diagnostic sweep of climate space for continuity and reflectance tests.
kernel void surfaceMaterialProbe(device float4 *out [[buffer(0)]], uint i [[thread_position_in_grid]]) {
    if (i >= 257) return;
    float r = float(i) / 256.0;
    out[i] = biomeMixture(18.0, r, 0.5, 1.0, true);
    out[257 + i] = biomeMixture(-20.0 + float(i) * 0.25, 0.5, 1.0, 1.0, true);
    out[514 + i] = biomeMixture(18.0, r, 0.5, 0.0, false);
}

// Biome at a vertex: warped field lookup, vertex-height lapse rate, noisy
// climate, and four jittered classifications averaged for soft but fractal edges.
inline float4 vertexBiome(float3 dir, float h, constant PlanetParams &P, device const FieldCell *F,
                          thread FieldSample &fs, bool continuous = false) {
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
        acc += continuous ? biomeMixture(t + nt * 3.0, saturate(fs.rain + nr * 0.06), km, P.vegetation, water)
                          : biomeAlbedo(t + nt * 3.0, saturate(fs.rain + nr * 0.06), km, P.vegetation, water);
    }
    return acc * 0.25;
}

// Centre direction of a global cell index (inverse of the cell layout).
inline float3 fieldCellDir(int cell, int n) {
    int i = cell % n, j = (cell / n) % n, f = cell / (n * n);
    float3 m, u, v; faceFrame(f, m, u, v);
    float a = (float(i) + 0.5) / float(n) * 2 - 1, b = (float(j) + 0.5) / float(n) * 2 - 1;
    return normalize(m + u * a + v * b);
}

// Distance (radians) from d to the nearest river segment, and that river's strength.
// Segments join each cell centre to its downstream centre, bent by noise so
// channels meander. Searches the 3x3 cells around d.
inline float2 riverDistance(float3 d, device const FieldCell *F, int n, float3 seed) {
    if (n <= 0) return float2(1e9, 0);
    int f; float a, b;
    fieldFace(d, f, a, b);
    int ci = int(floor((a + 1) * 0.5 * float(n))), cj = int(floor((b + 1) * 0.5 * float(n)));
    float cellRad = 2.0 / float(n);
    // Meander: displace the lookup point sideways at a few scales.
    float3 w = d + cellRad * 0.35 * float3(gnoise(d * float(n) * 1.3 + seed), gnoise(d * float(n) * 1.3 + seed + 4.1),
                                            gnoise(d * float(n) * 1.3 + seed + 8.3));
    w = normalize(w);
    float best = 1e9, strength = 0;
    for (int dj = -1; dj <= 1; dj++)
    for (int di = -1; di <= 1; di++) {
        FieldCell c = fieldCell(F, n, f, ci + di, cj + dj);
        if (c.a.w <= 0.0) continue;
        // Recover this cell's index from the neighbour lookup by its direction.
        float3 m, u, v; faceFrame(f, m, u, v);
        float aa = (float(ci + di) + 0.5) / float(n) * 2 - 1, bb = (float(cj + dj) + 0.5) / float(n) * 2 - 1;
        float3 p0 = normalize(m + u * aa + v * bb);
        // River mouth (downstream is ocean): extend 1.5 cells along the flow
        // direction so the channel reaches the fractal coastline.
        float3 p1;
        if (c.b.x < 0.0) continue;
        p1 = fieldCellDir(int(c.b.x), n);
        if (c.b.y <= 0.0) p1 = normalize(p0 + (p1 - p0) * 2.5);
        // Point–segment distance on the tangent plane (small angles).
        float3 e = p1 - p0, q = w - p0;
        float t = saturate(dot(q, e) / max(dot(e, e), 1e-12));
        float dist = length(q - e * t);
        // Width grows downstream: blend strength along the segment.
        // Thin threads for small tributaries, wide main stems (exaggerated
        // for legibility: illustrative, not to scale).
        float s = mix(c.a.w, max(c.b.y, c.a.w), t);
        float halfWidth = cellRad * (0.010 + 0.12 * s * s);
        float rel = dist / halfWidth;
        if (rel < best) { best = rel; strength = s; }
    }
    return float2(best, strength);
}

// Distance (radians) from d to the nearest road, as a multiple of the road
// half width. Roads join cell centres to neighbouring cells flagged in the
// cell's road mask (bit k = neighbour k in CubeGrid order: E, W, N, S, NE,
// NW, SE, SW), with a slight wobble so they follow terrain rather than rulers.
inline float roadDistance(float3 d, device const FieldCell *F, int n, float3 seed) {
    if (n <= 0) return 1e9;
    int f; float a, b;
    fieldFace(d, f, a, b);
    int ci = int(floor((a + 1) * 0.5 * float(n))), cj = int(floor((b + 1) * 0.5 * float(n)));
    float cellRad = 2.0 / float(n);
    float3 w = normalize(d + cellRad * 0.12 * float3(gnoise(d * float(n) * 2.1 + seed + 1.7),
                                                     gnoise(d * float(n) * 2.1 + seed + 5.2),
                                                     gnoise(d * float(n) * 2.1 + seed + 9.4)));
    const int2 offs[8] = { int2(1,0), int2(-1,0), int2(0,1), int2(0,-1), int2(1,1), int2(-1,1), int2(1,-1), int2(-1,-1) };
    float3 m, u, v; faceFrame(f, m, u, v);
    float best = 1e9;
    for (int dj = -1; dj <= 1; dj++)
    for (int di = -1; di <= 1; di++) {
        FieldCell c = fieldCell(F, n, f, ci + di, cj + dj);
        uint mask = uint(c.c.z + 0.5);
        if (mask == 0) continue;
        float aa = (float(ci + di) + 0.5) / float(n) * 2 - 1, bb = (float(cj + dj) + 0.5) / float(n) * 2 - 1;
        float3 p0 = normalize(m + u * aa + v * bb);
        for (int k = 0; k < 8; k++) {
            if ((mask & (1u << k)) == 0) continue;
            // Neighbour centre one cell away in face coordinates (exact within a
            // face; near edges the projection bends slightly, which is invisible).
            float a1 = aa + float(offs[k].x) * 2.0 / float(n), b1 = bb + float(offs[k].y) * 2.0 / float(n);
            float3 p1 = normalize(m + u * a1 + v * b1);
            float3 e = p1 - p0, q = w - p0;
            float t = saturate(dot(q, e) / max(dot(e, e), 1e-12));
            best = min(best, length(q - e * t));
        }
    }
    return best / (cellRad * 0.012);
}

// Nearest city centre within the surrounding 3x3 cells: distance in km in x,
// city size in y (0 if none), 1 if coastal in z.
inline float3 cityCentre(float3 d, device const FieldCell *F, int n, float radiusKm) {
    float3 best = float3(1e9, 0, 0);
    if (n <= 0) return best;
    int f; float a, b;
    fieldFace(d, f, a, b);
    int ci = int(floor((a + 1) * 0.5 * float(n))), cj = int(floor((b + 1) * 0.5 * float(n)));
    for (int dj = -1; dj <= 1; dj++)
    for (int di = -1; di <= 1; di++) {
        float4 cd = fieldCell(F, n, f, ci + di, cj + dj).d;
        if (cd.w == 0) continue;
        float km = acos(saturate(dot(d, cd.xyz))) * radiusKm;
        if (km < best.x) best = float3(km, abs(cd.w), cd.w < 0 ? 1.0 : 0.0);
    }
    return best;
}
