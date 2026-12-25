// Render passes. Lighting is evaluated analytically; colour and relief come
// only from vertex data (no textures anywhere).
#include <metal_stdlib>
using namespace metal;

struct DrawPatch {
    float3 centreRel; // patch centre minus camera, in planet radii (from doubles on CPU)
    float3 centreLocal; // patch centre on the unit sphere, planet frame
    int depth;
    float lodDetail;    // selector split threshold; 0 disables geomorphing
    float grazingFloor; // selector foreshortening floor
    float pad;          // cloud patches: live-weather distance (#62)
};

// Geomorph factor matching the quadtree selector: a patch at depth d exists for
// distances in [1, 2) x its split distance; it blends to the parent's shape as
// the ratio approaches 2, so the switch to the parent is invisible.
inline float morphFactor(float3 camRel, float3 up, constant DrawPatch &D) {
    if (D.lodDetail <= 0 || D.depth == 0) return 0;
    float dist = max(length(camRel), 1e-7);
    float facing = abs(dot(up, camRel / dist));
    float fore = D.grazingFloor < 1 ? D.grazingFloor + (1 - D.grazingFloor) * sqrt(facing) : 1;
    float arc = 2.0 / float(1 << D.depth) * 0.9;
    float r = dist / (arc * D.lodDetail * fore);
    return smoothstep(1.4, 1.9, r);
}

struct VOut {
    float4 position [[position]];
    float3 normal;
    float3 color;
    float spec;
    float3 viewDir;
    float3 worldDir;
    float spacing [[flat]]; // patch vertex spacing in planet radii
    float4 style;           // forest, plains, sand, rock weights
    float cloudShadow;      // 1 = full sun, lower under clouds
    float lights;           // night emission from settlements
    float urban;            // built-up share
    float skyglow;          // broad settlement light
    float trunk;            // trunk-road corridor inside cities
    float downtown;         // city centre weight
    float port;             // waterfront weight
    float road;             // distance to a trunk road (road half-widths), interpolated
};

// Per-pixel relief below the vertex grid: octaves of gradient noise from the
// vertex spacing down to the pixel footprint (no aliasing, no textures).
// Returns the slope gradient (planet frame) in xyz and a signed relief value
// in w used as a cavity/ridge cue in albedo. `ridge` folds the noise into
// sharp crests (rock); `stretch` squashes it along one axis (dunes).
inline float4 microRelief(float3 d, float spacing, float footprint, float3 seed,
                          float ridge, float3 stretch, int octaves) {
    float3 g = 0; float r = 0;
    float lambda = spacing * 2.0;
    for (int i = 0; i < octaves; i++) {
        float fade = smoothstep(1.5, 4.0, lambda / max(footprint, 1e-9));
        if (fade <= 0.0) break;
        float3 p = d * stretch / lambda + seed + float(i) * 13.7;
        float4 nd = gnoiseD(p);
        float n0 = nd.x;
        // Ridged fold: |n| turns zero crossings into creases.
        float sgn = n0 >= 0 ? 1.0 : -1.0;
        float3 grad = nd.yzw * stretch;
        grad = mix(grad, -sgn * grad, ridge);
        float val = mix(n0, 0.5 - abs(n0), ridge);
        // Height amplitude ∝ wavelength gives the same slope at every octave.
        g += grad * fade * 0.5;
        r += val * fade * 0.5;
        lambda *= 0.5;
    }
    return float4(g, r);
}

// Scene output (#24): linear HDR radiance at PlanetKit's reference exposure.
// Tone mapping happens once, in the shared post pass (PostShaders/Post.metal).
inline float3 sceneOut(float3 c) {
    return max(c * 0.9, 0.0);
}

// Approximate transmittance through the atmosphere towards the sun.
inline float3 sunTransmittance(float3 up, constant PlanetParams &P) {
    float mu = dot(up, P.sunDir);
    float air = P.atmoDensity / max(mu + 0.15, 0.03);
    float3 beta = float3(0.18, 0.42, 1.0) * 0.25;
    return exp(-beta * air * 0.6);
}

vertex VOut surfaceVertex(device const SurfaceVertex *verts [[buffer(0)]],
                          constant PlanetParams &P [[buffer(1)]],
                          constant DrawPatch &D [[buffer(2)]],
                          uint vid [[vertex_id]]) {
    SurfaceVertex v = verts[vid];
    // Patch centre is rotated and made camera-relative on the CPU in doubles;
    // only the small local offset is rotated here, keeping float precision.
    float3 camRel = (P.planetRot * float4(float3(v.position), 0)).xyz + D.centreRel;
    float3 morph = (P.planetRot * float4(float3(v.morph), 0)).xyz;
    float3 upW = normalize(camRel + P.cameraRel);
    camRel += morph * morphFactor(camRel, upW, D);
    VOut o;
    o.position = P.viewProj * float4(camRel, 1);
    o.normal = (P.planetRot * float4(float3(v.normal), 0)).xyz;
    o.color = float3(v.color.xyz);
    o.spec = v.color.w;
    o.viewDir = -camRel;
    o.worldDir = normalize(camRel + P.cameraRel);
    o.spacing = 2.0 / float(1 << max(D.depth, 0)) * 0.9 / 32.0;
    o.style = float4(v.style);
    o.cloudShadow = v.shadow;
    o.lights = v.lights;
    o.urban = v.urban;
    o.skyglow = v.skyglow;
    o.trunk = v.trunk;
    o.downtown = v.downtown;
    o.port = v.port;
    o.road = v.road;
    return o;
}


// Gnomonic cube-face coordinates of a unit direction: a flat 2-D frame in
// which city grids are laid out, so streets lie in the ground plane
// everywhere on the sphere (a 3-D lattice cut by the sphere gave stripes).
inline float2 faceCoords(float3 d) {
    float3 a = abs(d);
    if (a.x >= a.y && a.x >= a.z) return float2(d.z, d.y) / a.x;
    if (a.y >= a.z) return float2(d.x, d.z) / a.y;
    return float2(d.x, d.y) / a.z;
}

// City character at a point, from the global field: downtown weight, built-up
// share, a trunk road nearby, and the setting (desert, forest, mountain,
// coast, cold) that changes roofs, greenery and street layout.
struct CityContext {
    float core;      // downtown 0...1 (CBD, old town)
    float urban;     // built-up share 0...1
    float trunk;     // closeness to a trunk road 0...1
    float arid;      // desert setting 0...1: flat pale roofs, little green
    float green;     // forest/wet setting 0...1: tree cover, gardens
    float steep;     // hill setting 0...1: irregular streets, terraces
    float coast;     // waterfront 0...1: port and warehouse districts
    float cold;      // snowy setting 0...1: steep dark roofs
};

inline CityContext cityContext(float3 ld, float urban, float trunk, float down, float port, float slope,
                               device const FieldCell *F, int n) {
    CityContext c;
    FieldSample s = sampleField(ld, F, n);
    c.core = down;
    c.urban = urban;
    c.trunk = trunk;
    c.arid = smoothstep(0.3, 0.12, s.rain) * smoothstep(5.0, 15.0, s.temperature);
    c.green = smoothstep(0.35, 0.7, s.rain) * smoothstep(0.0, 10.0, s.temperature);
    c.steep = smoothstep(0.02, 0.08, slope);
    // Waterfront: docks and warehouses near a coastal city's centre.
    c.coast = port;
    c.cold = smoothstep(4.0, -4.0, s.temperature);
    return c;
}
// Street-level detail (#100): city fabric and the exact road search. The
// renderer builds a second surface pipeline with this off for patches whose
// pixels are all wider than ~0.8 km, where both contribute exactly nothing;
// compiling them out there frees registers for the rest of the shader.
constant bool kStreetDetailFC [[function_constant(0)]];
constant bool kStreetDetail = is_function_constant_defined(kStreetDetailFC) ? kStreetDetailFC : true;
// Low surface detail (#100, #90 quality ladder): far patches also drop the
// per-pixel road line and per-pixel city lights. Roads then show only as
// the per-vertex light strings at night, cities as a smooth glow.
constant bool kLowDetailFC [[function_constant(1)]];
constant bool kLowDetail = is_function_constant_defined(kLowDetailFC) ? kLowDetailFC : false;

// Zones from the city context alone (downtown, industry, suburb). Industry
// gathers along trunk roads and at ports, away from the centre; suburbs
// where the built-up share thins out. `g` is km in the face plane.
inline float3 cityZones(float2 g, float core, float urban, float trunk, float coast, float3 sd) {
    float down = smoothstep(0.25, 0.7, core);
    float indNoise = smoothstep(0.15, 0.45, gnoise(float3(g / 3.0, sd.x + 3.0)) * 0.6 + trunk * 0.3 + coast * 0.45);
    float industrial = indNoise * (1.0 - down) * smoothstep(0.12, 0.35, urban);
    float suburb = (1.0 - smoothstep(0.2, 0.55, urban)) * (1.0 - industrial) * (1.0 - down);
    return float3(down, industrial, suburb);
}

// Widest street grid (arterials, km). A pixel wider than half of it shows
// no fabric at all (`cityFabric` fades each grid in from 2 px per block).
constant float kMaxArterialKm = 1.4;

// Sun-glint gain over the physical Cox–Munk radiance (#64).
constant float kGlintGain = 6.0;

// City fabric: blocks separated by streets at two scales (arterials and
// local streets), each block a roof tone. Character from `CityContext`:
//  - downtown: tight blocks, pale concrete and glass, almost no green, one
//    consistent grid (a planned centre);
//  - inner city: mid-size blocks, mixed roofs, small parks;
//  - suburbs: big lots, mostly gardens and trees around small roofs;
//  - industry: huge blocks of sheds and yards along trunk roads and ports;
//  - trunk roads: wide dark avenues through the fabric;
//  - setting: desert (flat pale roofs, sand lots), forest (tree cover),
//    hills (warped streets), cold (dark steep roofs).
// Grids lie in the ground plane, anti-aliased and faded by pixel footprint.
// Returns albedo multiplier in rgb, street mask in w.
inline float4 cityFabric(float3 ld, CityContext cx, float footprint, float radiusKm, float3 sd, thread float &visOut,
                         thread float3 &zones) {
    float3 acc = float3(1.0); float street = 0.0; visOut = 0.0;
    float2 g = faceCoords(ld) * radiusKm;              // km in the face plane
    // District (~5 km): own street angle. Downtown keeps one city-wide grid;
    // hills warp the grid so streets bend with the terrain.
    int2 di = int2(floor(g / 5.0 + sd.xy * 7.0));
    float3 dh = hashVec(int3(di, 17));
    float down = smoothstep(0.25, 0.7, cx.core);
    float cityAng = hashVec(int3(int2(floor(g / 40.0)), 5)).x * 1.5708;
    float ang = mix(dh.x * 1.5708, cityAng, down);
    float2 warp = 0.0;
    if (cx.steep > 0.01)
        warp = float2(gnoise(float3(g * 0.8, sd.z)), gnoise(float3(g * 0.8 + 11.0, sd.z))) * cx.steep * 0.4;
    float ca = cos(ang), sa = sin(ang);
    float2 p = float2(g.x * ca - g.y * sa, g.x * sa + g.y * ca) + warp;
    zones = cityZones(g, cx.core, cx.urban, cx.trunk, cx.coast, sd);
    float industrial = zones.y, suburb = zones.z;
    // Block sizes: downtown 110 m, inner 220 m, suburb 300 m, industry 550 m.
    float blockKm = mix(mix(mix(0.22, 0.30, suburb), 0.55, industrial), 0.11, down);
    float arterialKm = mix(kMaxArterialKm, 0.9, down);
    // Green share per block: forest towns are leafy, deserts bare.
    float green = mix(mix(0.22, 0.65, suburb), 0.04, down) * (1.0 - industrial * 0.8);
    green = saturate(green * mix(1.0, 1.6, cx.green) * mix(1.0, 0.15, cx.arid));
    for (int s = 0; s < 2; s++) {
        float km = s == 0 ? arterialKm : blockKm;
        float cellPx = km / max(footprint * radiusKm, 1e-6);
        float vis = smoothstep(2.0, 8.0, cellPx);
        if (vis <= 0.0) continue;
        float2 q = p / km + sd.zx * float(s + 3);
        float2 cell = floor(q), f = fract(q);
        float3 h = hashVec(int3(int2(cell), s * 131 + 7));
        float u = h.x * 0.5 + 0.5, v = h.y * 0.5 + 0.5, w = h.z * 0.5 + 0.5;
        // Streets: distance to the nearest block edge, anti-aliased by pixel
        // size. Arterials are wider in industry and on trunk corridors.
        float e = min(min(f.x, 1.0 - f.x), min(f.y, 1.0 - f.y));
        float width = s == 0 ? mix(0.035, 0.07, max(cx.trunk, industrial)) : mix(0.1, 0.06, suburb);
        float px = 0.7 / cellPx;
        float st = 1.0 - smoothstep(width - px, width + px, e);
        float3 tone;
        if (s == 0) {
            // Arterial cells only modulate districts broadly.
            tone = float3(0.92 + 0.16 * u);
        } else if (u < green) {
            // Parks, gardens and street trees: darker green in leafy settings.
            tone = mix(float3(0.55, 0.85, 0.5), float3(0.38, 0.62, 0.34), cx.green * v);
        } else if (industrial > 0.5) {
            // Sheds (pale metal, some dark) and yards / container stacks.
            tone = v > 0.65 ? float3(1.3, 1.3, 1.32) : v > 0.3 ? float3(0.6, 0.62, 0.66)
                 : (cx.coast > 0.3 ? float3(0.9, 0.55, 0.4) * (0.8 + 0.4 * w) : float3(1.05, 1.0, 0.92));
        } else if (down > 0.5) {
            // Towers and plazas: pale concrete, glass, a few dark roofs.
            tone = v > 0.55 ? float3(1.35, 1.35, 1.38) : v > 0.25 ? float3(0.95, 1.0, 1.08) : float3(0.7, 0.7, 0.72);
        } else {
            // Houses and flats. Desert: flat pale render; cold: dark steep
            // roofs; otherwise a mix of tile, tar and concrete.
            float3 tile = float3(1.15, 0.78, 0.62), tar = float3(0.72, 0.7, 0.68), conc = float3(1.2, 1.17, 1.12);
            tone = v > 0.6 ? conc : v > 0.3 ? tar : tile;
            tone = mix(tone, v > 0.4 ? float3(1.45, 1.36, 1.2) : float3(1.3, 1.15, 0.95), cx.arid);
            tone = mix(tone, v > 0.5 ? float3(0.5, 0.48, 0.48) : float3(0.62, 0.42, 0.36), cx.cold * 0.8);
            // Suburban lots: small roofs in a garden, so the block averages greener.
            tone = mix(tone, mix(float3(0.6, 0.82, 0.52), float3(1.2, 1.1, 0.9), cx.arid), suburb * 0.5);
        }
        tone *= 0.88 + 0.24 * w;
        acc *= mix(float3(1.0), tone, vis * (s == 0 ? 0.5 : 0.85));
        street = max(street, st * vis * (s == 0 ? 1.0 : mix(1.0, 0.6, suburb)));
        visOut = max(visOut, vis);
    }
    return float4(acc, street);
}

// Trunk roads per pixel: exact distance to the road network (roadDistance,
// in units of 0.012 field cells), drawn with a real width (~25 m carriageway
// plus verges) once the pixel resolves it, and as a thin anti-aliased line
// of at least ~1 px from afar (faded by coverage, so it never shimmers).
// Only pixels whose interpolated vertex distance is near a road search.
// Returns x = road coverage 0...1, y = bridge (road over a river) 0...1.
inline float2 roadCover(float3 ld, float vertexDist, float footprint, float spacing, device const FieldCell *F, int n,
                        float radiusKm, float3 sd) {
    if (n <= 0) return 0.0;
    float unitKm = 2.0 / float(n) * 0.012 * radiusKm;       // km per distance unit
    float halfKm = 0.018;                                    // half width incl. shoulders
    float pxKm = max(footprint * radiusKm, 1e-6);
    float halfU = max(halfKm, pxKm * 0.5) / unitKm;          // at least half a pixel wide
    float aa = pxKm / unitKm * 0.7;
    // Gate: the interpolated vertex distance is off by at most about one
    // vertex spacing, so only pixels that could be on the road search.
    float gate = halfU + aa + spacing * radiusKm / unitKm * 1.5 + 0.5;
    if (vertexDist > gate) return 0.0;
    // Distance LOD (#100): from afar (pixels wider than ~0.6 km) the
    // interpolated vertex distance draws the network as soft lines, as before
    // 0.16, and skips the exact search; it fades to the exact road below that.
    float exactW = kStreetDetail ? 1.0 - smoothstep(0.3, 0.6, pxKm) : 0.0;
    float d = exactW > 0.0 ? mix(vertexDist, roadDistance(ld, F, n, sd), exactW) : vertexDist;
    float cov = 1.0 - smoothstep(halfU - aa, halfU + aa, d);
    // Sub-pixel roads fade with width / pixel, but keep a faint floor so the
    // network still reads as thin lines from afar (cuts, verges, traffic).
    cov *= saturate(halfKm * 2.0 / pxKm * 1.5 + 0.4);
    float bridge = 0.0;
    if (kStreetDetail && cov > 0.01) {
        FieldSample s = sampleField(ld, F, n);
        bridge = smoothstep(0.35, 0.6, s.river);
    }
    return float2(cov, bridge);
}

// Night lights per pixel (cities and trunk roads; farms and villages stay
// per vertex). From orbit: the built-up share sets the glow, downtowns
// burn brightest, industry and ports are big even patches, suburbs a dim
// dotted haze, and a fine light-pool texture (faded by pixel footprint, so
// nothing shimmers) breaks the blobs up with dark parks and gaps. Close up,
// light gathers on the resolved streets (`fabVis`, `street`).
inline float cityLights(float3 ld, float urban, float trunk, float3 zones, float fabVis, float street,
                        float footprint, float radiusKm, float3 sd) {
    float u = smoothstep(0.02, 0.5, urban);
    if (u <= 0.0) return 0.0;
    float2 g = faceCoords(ld) * radiusKm;
    // Light-pool texture at ~0.6 km and ~2.5 km: neighbourhoods brighter or
    // darker (parks, rail yards, water), only where the pixel resolves them.
    float px = footprint * radiusKm;
    float t = 0.0, wsum = 0.0;
    for (int o = 0; o < 2; o++) {
        float km = o == 0 ? 2.5 : 0.6;
        float vis = smoothstep(1.0, 3.0, km / max(px, 1e-6));
        if (vis <= 0.0) continue;   // unresolved from afar: skip the noise (#100)
        t += vis * gnoise(float3(g / km, sd.y + float(o) * 7.3)) * (o == 0 ? 1.0 : 0.7);
        wsum += vis;
    }
    float pools = saturate(0.75 + t * 0.9);
    float down = zones.x, ind = zones.y, sub = zones.z;
    float level = urban * (0.4 + 0.8 * urban);           // denser = brighter
    level *= mix(1.0, 1.6, down) * mix(1.0, 0.85, ind) * mix(1.0, 0.45, sub);
    level *= mix(1.0, pools, mix(0.6, 0.3, down));
    // Close up: light on the streets, blocks nearly dark (lit windows, yards);
    // industry stays more evenly lit (floodlit yards). Overall dimmer up
    // close: from orbit one pixel averages a whole lit district.
    level *= mix(1.0, mix(0.04 + 1.2 * street, 0.2 + 0.6 * street, ind) * 0.6, fabVis);
    // Trunk roads through the city: a lit avenue.
    float road = trunk * 0.25 * fabVis;
    return level * u + road * u;
}

fragment float4 surfaceFragment(VOut in [[stage_in]], constant PlanetParams &P [[buffer(1)]],
                                device const FieldCell *F [[buffer(2)]]) {
    float3 n = normalize(in.normal);
    float3 up = normalize(in.worldDir);
    float3 l = P.sunDir;
    float3 vdir = normalize(in.viewDir);
    float3 albedo = in.color;
    if (in.spec > 0.5 && in.style.w > 0.002 && P.kind == 0) {
        // Shallow sea, view-dependent: looking straight down the seabed shows
        // through; at a slant the light path through water grows (refracted
        // ray, Snell with n = 1.33), so the seabed fades into water colour.
        float cosV = saturate(dot(up, vdir));
        float cosR = sqrt(1.0 - (1.0 - cosV * cosV) / 1.77);
        float w = saturate(in.style.w / 0.85);
        // Extra path relative to nadir, doubled: light reach is already exaggerated
        // so shelves read from orbit, and the slant fade must keep up with it.
        float f = pow(max(w, 1e-4), (1.0 / max(cosR, 0.05) - 1.0) * 2.0);
        // Only where all of the triangle is sea: land vertices use style for relief weights.
        float k = smoothstep(0.95, 1.0, in.spec);
        albedo = mix(albedo, in.style.rgb + (albedo - in.style.rgb) * f, k);
    }
    float fabVis = 0.0, fabStreet = 0.0, roadCov = 0.0;
    float3 zones = 0.0;   // downtown, industry, suburb (from cityFabric)
    float3 ldN = transpose(float3x3(P.planetRot[0].xyz, P.planetRot[1].xyz, P.planetRot[2].xyz)) * up;
    float footN = length(fwidth(in.viewDir));
    if (in.spec < 0.5 && P.kind == 0) {
        // Land: perturb the normal with sub-vertex relief and shade cavities,
        // so terrain reads even under a high sun. Character per surface class:
        // forest = lumpy canopy, plains = gentle swells, sand = wind-aligned
        // dunes, snow = soft drifts, rock = sharp ridged crags.
        float rough = in.spec / 0.45;
        float4 w = saturate(in.style);
        float snow = saturate(1.0 - w.x - w.y - w.z - w.w);
        float3x3 R = float3x3(P.planetRot[0].xyz, P.planetRot[1].xyz, P.planetRot[2].xyz);
        float3 ld = transpose(R) * up;
        float footprint = length(fwidth(in.viewDir));
        float3 sd = P.seedOffset * 3.1;
        float3 g = 0; float cav = 0;
        {
            // One relief evaluation with class-blended shape parameters:
            // ridge folding for rock and dune crests, latitude stretch for dunes.
            float ridge = saturate(w.w + w.z * 0.7);
            float3 stretch = float3(1, 1.0 + 3.0 * w.z, 1);
            float4 m = microRelief(ld, in.spacing, footprint, sd, ridge, stretch, 6);
            float k = w.x * 0.55 * (0.5 + rough) + w.y * 0.14 + snow * 0.1 + w.z * 0.25 + w.w * 0.8;
            float a = w.x * (0.18 + 0.22 * rough) + w.y * 0.05 + snow * 0.025 + w.z * 0.07 + w.w * 0.35;
            g = m.xyz * k; cav = m.w * a;
        }
        // Built-up ground: flat, crisp city fabric instead of canopy relief.
        // From afar (pixel wider than half the widest block, #100) the fabric
        // is invisible, so skip its context lookup and grids altogether.
        if (in.urban > 0.01) {
            float u = smoothstep(0.0, 0.6, in.urban);
            if (kStreetDetail && footprint * P.radiusKm < kMaxArterialKm * 0.5) {
                float fv;
                CityContext cx = cityContext(ld, in.urban, in.trunk, in.downtown, in.port, 1.0 - dot(n, up), F, P.fieldN);
                float4 cf = cityFabric(ld, cx, footprint, P.radiusKm, sd, fv, zones);
                fabVis = fv * u; fabStreet = cf.w;
                // Blocks carry their own colour once resolved (neutral base, so
                // parks read green and roofs keep their tone); from afar the
                // vertex colour (built-up grey) stays.
                float3 base = mix(albedo, float3(0.27, 0.26, 0.24), fv * 0.75);
                float3 city = base * cf.rgb;
                city = mix(city, float3(0.09, 0.09, 0.095), cf.w * 0.8);   // asphalt streets
                albedo = mix(albedo, city, u);
            } else if (!kLowDetail) {
                zones = cityZones(faceCoords(ld) * P.radiusKm, in.downtown, in.urban, in.trunk, in.port, sd);
            }
            g *= 1.0 - u; cav *= 1.0 - u;
        }
        // Trunk roads: dark asphalt with pale verges outside cities; flat
        // (no relief under the carriageway); bridges a lighter concrete deck.
        if (!kLowDetail && P.population > 0.001) {
            float2 rc = roadCover(ld, in.road, footprint, in.spacing, F, P.fieldN, P.radiusKm, sd);
            roadCov = rc.x;
            if (rc.x > 0.0) {
                float3 asphalt = mix(float3(0.10, 0.10, 0.105), float3(0.42, 0.41, 0.38), rc.y);
                // From afar a road reads as a pale line over forest (cut + verges).
                float3 far = float3(0.30, 0.28, 0.25);
                float near = smoothstep(1.5, 4.0, 0.036 / max(footprint * P.radiusKm, 1e-6));
                albedo = mix(albedo, mix(far, asphalt, near), rc.x * 0.85);
                g *= 1.0 - rc.x; cav *= 1.0 - rc.x;
            }
        }
        float3 gw = R * g;
        gw -= up * dot(gw, up);
        n = normalize(n - gw);
        albedo *= 1.0 + cav;
    }
    float ndl = max(dot(n, l), 0.0);
    // Soft terminator: the ground still receives a little sky light past the terminator.
    float sky = saturate(dot(up, l) * 0.5 + 0.5) * P.atmoDensity * 0.08;
    float3 trans = P.atmoDensity > 0 ? sunTransmittance(up, P) : float3(1);
    // Clouds block direct sun (and its glint); sky light still reaches.
    trans *= in.cloudShadow;
    // Ring shadow: per pixel, so the ringlet pattern stays sharp on the disc.
    trans *= ringShadow(up, P);
    float3 col = albedo * (P.sunColor * trans * ndl + P.atmoColor * sky + 0.004);
    if (P.kind != 0) {
        // Giants: no solid limb. Limb darkening from the cloud deck's haze,
        // a soft terminator from deep scattering, and internal heat glow.
        float mu = saturate(dot(n, vdir));
        float wrap = saturate((dot(n, l) + 0.08) / 1.08);
        col = albedo * (P.sunColor * trans * wrap * mix(0.55, 1.0, sqrt(mu)) + 0.004);
        float3 em = giantEmission(normalize((transpose(float3x3(P.planetRot[0].xyz, P.planetRot[1].xyz, P.planetRot[2].xyz))) * up), P);
        col += em * mix(0.6, 1.0, mu) * (P.giantClass == 5 ? 1.0 - smoothstep(-0.1, 0.3, dot(up, l)) * 0.7 : 1.0);
    }
    if (in.spec > 0.5) {
        // Sun glint (#64): Cox–Munk wave slopes. Wind roughens the sea, so the
        // glint is tight and bright over calm water (doldrums, horse latitudes)
        // and broad and dimmer under the trades and westerlies. Slope variance
        // σ² = 0.003 + 0.00512 W (W in m/s, Cox & Munk 1954); radiance
        // F p / (4 cosθv cos⁴β) of the sun, with Fresnel at the facet. The
        // renderer's diffuse term has no 1/π, hence π; `kGlintGain` lifts the
        // HDR glint to read as in photographs from orbit.
        float3 h = normalize(l + vdir);
        float nh = saturate(dot(n, h));
        float cosV = max(dot(n, vdir), 0.05);
        float lat = abs(ldN.y);
        float wind = 3.0 + 4.0 * exp(-pow((lat - 0.30) / 0.14, 2.0))     // trades ~17°
                   - 1.5 * exp(-pow((lat - 0.50) / 0.07, 2.0))           // horse latitudes ~30°
                   + 7.0 * exp(-pow((lat - 0.78) / 0.16, 2.0));          // westerlies ~50°
        wind *= 0.65 + 0.7 * saturate(gnoise(ldN * 3.0 + P.seedOffset * 2.7) * 0.5 + 0.5);
        wind = mix(1.0, wind, saturate(P.atmoDensity));
        float s2 = 0.003 + 0.00512 * wind;
        float c2 = max(nh * nh, 1e-4);
        float tan2 = (1.0 - c2) / c2;
        float pSlope = exp(-tan2 / s2) / (3.14159 * s2);
        float fv = 0.02 + 0.98 * pow(1.0 - saturate(dot(vdir, h)), 5.0);
        float glint = fv * pSlope / (4.0 * cosV * c2 * c2) * 3.14159 * kGlintGain;
        col += P.sunColor * trans * glint * smoothstep(0.0, 0.08, dot(n, l));
        float fres = 0.02 + 0.98 * pow(1 - saturate(dot(n, vdir)), 5.0);
        col = mix(col, P.atmoColor * sky * 2.0, fres * 0.6);
    }
    // Night lights: settlements glow where the sun has set, fading in through
    // twilight. The cloud shell, drawn above, dims them where it is thick.
    float night = 1.0 - smoothstep(-0.12, 0.05, dot(up, l));
    float3 lc = cityLightColor(P);
    float3 magmaEm = 0.0;
    if (P.proto == 1) {
        // Magma ocean: emitted on day and night side alike (the day side is
        // simply washed out more by sunlight). Hottest melt yellow-orange,
        // cooler cracks deep red; dimmed slightly through the hot envelope.
        float e = in.lights;
        float3 hot = mix(float3(0.45, 0.04, 0.005), float3(1.0, 0.32, 0.05), saturate(e));
        hot = mix(hot, float3(1.0, 0.62, 0.22), saturate(e * 2.0 - 1.6));
        magmaEm = hot * e * 1.1 * mix(1.0, 0.7, saturate(P.atmoDensity * 0.25));
        col += magmaEm;
        lc = float3(1.0, 0.38, 0.12);
        night = 1.0;  // the envelope glows from below everywhere
    } else if (in.lights < -0.001) {
        // Active lava (Io): glows on both sides, brightest at night.
        float e = -in.lights;
        col += mix(float3(0.6, 0.08, 0.01), float3(1.0, 0.45, 0.1), e) * e * mix(0.35, 1.2, night);
    } else if (P.kind == 0 && P.population > 0.001 && in.spec < 0.5 && night > 0.001) {
        // Settlements: vertex farms and villages plus per-pixel cities. City
        // edges get the sprawl octaves finer than the vertex grid per pixel
        // (the coarse ones are already in the vertex value), faded by the
        // pixel footprint, so edges stay crisp from orbit without shimmer.
        float pop = 0.4 + 0.6 * P.population;
        float urbanPx = in.urban;
        if (!kLowDetail && in.urban > 0.002 && in.urban < 0.998 && P.fieldN > 0) {
            float cellRad = 2.0 / float(P.fieldN);
            float3 q = ldN / cellRad * 1.8 + P.seedOffset + 21.0;
            float fine = 0.0, amp = 0.5, lambda = cellRad / 1.8;
            for (int i = 0; i < 9; i++) {
                if (lambda < in.spacing * 2.0) {
                    float fade = smoothstep(1.0, 3.0, lambda / max(footN, 1e-9));
                    if (fade <= 0.0) break;
                    fine += amp * gnoise(q) * fade;
                }
                q = q * 2.03 + 17.1; amp *= 0.5; lambda *= 0.4926;
            }
            // Slope of smoothstep(0.15, 0.6, x) at the edge, times the sprawl weight.
            urbanPx = saturate(in.urban + fine * 0.25 * 3.3 * (1.0 - abs(in.urban * 2.0 - 1.0)));
        }
        // Low detail: the built-up share alone, as cityLights gives it without
        // zones and light pools.
        float city = kLowDetail
            ? smoothstep(0.02, 0.5, urbanPx) * urbanPx * (0.4 + 0.8 * urbanPx) * mix(1.0, 1.6, smoothstep(0.25, 0.7, in.downtown))
            : cityLights(ldN, urbanPx, in.trunk, zones, fabVis, fabStreet, footN, P.radiusKm, P.seedOffset * 3.1);
        col += lc * (max(in.lights, 0.0) + city * pop) * night * 0.9;
    }
    // Water mirrors the lit shore and city rivers: a soft reflection of the
    // glow, stronger at a slant (Fresnel), broken up by ripples.
    if (in.spec > 0.5 && in.skyglow > 0.001) {
        float fres = 0.02 + 0.98 * pow(1 - saturate(dot(n, vdir)), 5.0);
        float ripple = 0.6 + 0.8 * saturate(gnoise(transpose(float3x3(P.planetRot[0].xyz, P.planetRot[1].xyz,
                                    P.planetRot[2].xyz)) * up * P.radiusKm * 2.0) + 0.3);
        col += lc * in.skyglow * night * (0.08 + 0.9 * fres) * ripple * 0.6;
    }
    // Aerial perspective from the optical path through the air shell, not
    // camera distance, so orbit views stay crisp and the limb hazes over.
    float thick = 0.012;
    float cosV = saturate(dot(up, vdir));
    float dist = length(in.viewDir);
    float path = min(dist, thick / max(cosV, sqrt(2.0 * thick)));
    float haze = 1.0 - exp(-path / thick * 0.12 * P.atmoDensity);
    // Thick aerosol haze (Titan) veils the ground in its own tint.
    float hazeK = P.haze * P.haze;
    haze = saturate(haze + hazeK * 0.6 * (1.0 - haze) * (0.6 + 0.4 * saturate(path / thick)));
    // Steam / rock-vapour envelope of a magma world: thick, but its haze is
    // pierced by the glow below rather than lit grey by the sun.
    if (P.proto == 1) haze *= 0.5;
    float3 hazeCol = P.atmoColor * P.sunColor * saturate(dot(up, l) + 0.15) * 0.35;
    hazeCol = mix(hazeCol, P.cloudColor * P.sunColor * saturate(dot(up, l) + 0.1) * 0.45, saturate(hazeK * 1.5));
    // Light pollution: the air over cities glows, most where the view runs
    // through a long, low path (city glow on the horizon in low flight, a
    // soft halo around lights from orbit).
    hazeCol += lc * in.skyglow * night * (P.proto == 1 ? 0.12 : 0.35) * P.atmoDensity;
    col = mix(col, hazeCol, haze);
    // Magma glow is far brighter than the steam it shines through: most of it
    // survives the haze, so the cracks stay sharp under the envelope.
    col += magmaEm * haze * 0.7;
    col += lc * in.skyglow * night * 0.04 * min(P.atmoDensity, 2.0);
    return float4(sceneOut(col), 1);
}
