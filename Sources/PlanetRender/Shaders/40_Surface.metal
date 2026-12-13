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
    float pad;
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
        const float e = 0.08;
        float n0 = gnoise(p);
        float3 dn = float3(gnoise(p + float3(e, 0, 0)), gnoise(p + float3(0, e, 0)), gnoise(p + float3(0, 0, e))) - n0;
        // Ridged fold: |n| turns zero crossings into creases.
        float sgn = n0 >= 0 ? 1.0 : -1.0;
        float3 grad = dn / e * stretch;
        grad = mix(grad, -sgn * grad, ridge);
        float val = mix(n0, 0.5 - abs(n0), ridge);
        // Height amplitude ∝ wavelength gives the same slope at every octave.
        g += grad * fade * 0.5;
        r += val * fade * 0.5;
        lambda *= 0.5;
    }
    return float4(g, r);
}

inline float3 toneMap(float3 c) {
    // ACES fitted curve for filmic, non-cartoonish highlights.
    c *= 0.9;
    return saturate((c * (2.51 * c + 0.03)) / (c * (2.43 * c + 0.59) + 0.14));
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
    return o;
}


// City fabric: a cellular pattern of blocks separated by streets, at two
// scales (districts ~2 km, blocks ~250 m), each block a different roof tone
// (concrete, tar, tile, parks). Grid orientation changes per district, as
// real cities grow in pieces. Faded by pixel footprint so it never shimmers.
// Returns albedo multiplier in rgb, street mask in w.
inline float4 cityFabric(float3 ld, float footprint, float radiusKm, float3 sd, thread float &visOut) {
    float3 acc = float3(1.0); float street = 0.0; visOut = 0.0;
    for (int s = 0; s < 2; s++) {
        float km = s == 0 ? 2.0 : 0.25;
        float scale = radiusKm / km;            // cells per planet radius
        float cellPx = 1.0 / max(footprint * scale, 1e-6);
        float vis = smoothstep(2.0, 8.0, cellPx);
        if (vis <= 0.0) continue;
        float3 q = ld * scale + sd * float(s + 1);
        // Rotate the lattice per district for varied street directions.
        int3 dc = int3(floor(ld * radiusKm / 6.0 + sd));
        float ang = (hashVec(dc).x + 1.0) * 1.5708;
        float ca = cos(ang), sa = sin(ang);
        q = float3(q.x * ca - q.z * sa, q.y, q.x * sa + q.z * ca);
        float3 cell = floor(q), f = fract(q);
        float3 h = hashVec(int3(cell) + int3(s * 131, 7, 3));
        // Streets: distance to the nearest cell face (two dominant axes).
        float e = min(min(f.x, 1.0 - f.x), min(f.z, 1.0 - f.z));
        float width = s == 0 ? 0.06 : 0.12;
        float st = 1.0 - smoothstep(width * 0.6, width, e);
        float3 tone;
        if (h.x > 0.75) tone = float3(0.55, 0.85, 0.50);       // park, greener
        else if (h.x > 0.35) tone = float3(1.25, 1.2, 1.15);   // concrete
        else if (h.x > 0.0) tone = float3(0.75, 0.72, 0.70);   // tar roofs
        else tone = float3(1.15, 0.85, 0.70);                   // tile
        tone *= 0.85 + 0.3 * (h.y * 0.5 + 0.5);
        acc *= mix(float3(1.0), tone, vis * (s == 0 ? 0.6 : 0.8));
        street = max(street, st * vis);
        visOut = max(visOut, vis);
    }
    return float4(acc, street);
}

fragment float4 surfaceFragment(VOut in [[stage_in]], constant PlanetParams &P [[buffer(1)]]) {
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
    float streetLight = 1.0;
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
        if (in.urban > 0.01) {
            float fv;
            float4 cf = cityFabric(ld, footprint, P.radiusKm, sd, fv);
            float u = smoothstep(0.0, 0.6, in.urban);
            // Close up, city light sits on the streets; blocks stay dim.
            streetLight = mix(1.0, 0.2 + 2.2 * cf.w, fv * u);
            float3 city = albedo * cf.rgb;
            city = mix(city, float3(0.09, 0.09, 0.095), cf.w * 0.8);   // asphalt streets
            albedo = mix(albedo, city, u);
            g *= 1.0 - u; cav *= 1.0 - u;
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
        float3 h = normalize(l + vdir);
        float fres = 0.02 + 0.98 * pow(1 - saturate(dot(n, vdir)), 5.0);
        col += P.sunColor * trans * pow(saturate(dot(n, h)), 180.0) * 3.0 * ndl;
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
    } else if (in.lights > 0.001) {
        col += lc * in.lights * night * 0.9 * streetLight;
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
    return float4(toneMap(col), 1);
}
