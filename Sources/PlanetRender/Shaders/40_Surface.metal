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
};

// Per-pixel relief below the vertex grid: octaves of gradient noise from the
// vertex spacing down to the pixel footprint (no aliasing, no textures).
// Returns the slope gradient (planet frame) in xyz and a signed relief value
// in w used as a cavity/ridge cue in albedo.
inline float4 microRelief(float3 d, float spacing, float footprint, float3 seed) {
    float3 g = 0; float r = 0;
    float lambda = spacing * 2.0;
    for (int i = 0; i < 6; i++) {
        float fade = smoothstep(1.5, 4.0, lambda / max(footprint, 1e-9));
        if (fade <= 0.0) break;
        float3 p = d / lambda + seed + float(i) * 13.7;
        const float e = 0.08;
        float n0 = gnoise(p);
        float3 dn = float3(gnoise(p + float3(e, 0, 0)), gnoise(p + float3(0, e, 0)), gnoise(p + float3(0, 0, e))) - n0;
        // Height amplitude ∝ wavelength gives the same slope at every octave.
        g += dn / e * fade * 0.5;
        r += n0 * fade * 0.5;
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
    return o;
}

fragment float4 surfaceFragment(VOut in [[stage_in]], constant PlanetParams &P [[buffer(1)]]) {
    float3 n = normalize(in.normal);
    float3 up = normalize(in.worldDir);
    float3 l = P.sunDir;
    float3 vdir = normalize(in.viewDir);
    float3 albedo = in.color;
    if (in.spec < 0.5 && P.kind == 0) {
        // Land: perturb the normal with sub-vertex relief and shade cavities,
        // so terrain reads even under a high sun.
        float rough = in.spec / 0.45;
        float3x3 R = float3x3(P.planetRot[0].xyz, P.planetRot[1].xyz, P.planetRot[2].xyz);
        float3 ld = transpose(R) * up;
        float footprint = length(fwidth(in.viewDir));
        float4 m = microRelief(ld, in.spacing, footprint, P.seedOffset * 3.1);
        float3 gw = R * m.xyz;
        gw -= up * dot(gw, up);
        n = normalize(n - gw * rough * 0.55);
        albedo *= 1.0 + m.w * (0.18 + 0.22 * rough);
    }
    float ndl = max(dot(n, l), 0.0);
    // Soft terminator: the ground still receives a little sky light past the terminator.
    float sky = saturate(dot(up, l) * 0.5 + 0.5) * P.atmoDensity * 0.08;
    float3 trans = P.atmoDensity > 0 ? sunTransmittance(up, P) : float3(1);
    float3 col = albedo * (P.sunColor * trans * ndl + P.atmoColor * sky + 0.004);
    if (in.spec > 0.5) {
        float3 h = normalize(l + vdir);
        float fres = 0.02 + 0.98 * pow(1 - saturate(dot(n, vdir)), 5.0);
        col += P.sunColor * trans * pow(saturate(dot(n, h)), 180.0) * 3.0 * ndl;
        col = mix(col, P.atmoColor * sky * 2.0, fres * 0.6);
    }
    // Aerial perspective from the optical path through the air shell, not
    // camera distance, so orbit views stay crisp and the limb hazes over.
    float thick = 0.012;
    float cosV = saturate(dot(up, vdir));
    float dist = length(in.viewDir);
    float path = min(dist, thick / max(cosV, sqrt(2.0 * thick)));
    float haze = 1.0 - exp(-path / thick * 0.12 * P.atmoDensity);
    float3 hazeCol = P.atmoColor * P.sunColor * saturate(dot(up, l) + 0.15) * 0.35;
    col = mix(col, hazeCol, haze);
    return float4(toneMap(col), 1);
}
