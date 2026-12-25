#include <metal_stdlib>
using namespace metal;

// Neutron star (#75): null geodesics of the Schwarzschild metric, as in
// BlackHole.metal, but the ray stops on a hard surface at R ≈ 2.4–3 Rs
// instead of a horizon, so more than half the star is visible. The surface
// glows as a ~10⁶ K blackbody with hot caps at the magnetic poles; two
// beams sweep around the spin axis; a faint magnetosphere glows around it.
// Units: Rs = 1. Output is linear HDR; PostProcessor tone maps once.

struct NSParams {
    float4x4 invViewProj;
    float3 camPos;          // in Rs, star at the origin
    float radius;           // surface radius in Rs
    float3 spinAxis;        // unit
    float time;
    float3 magAxis;         // unit, rotates with the spin
    float exposure;
    float3 surfaceColor;    // blackbody hue of the surface (brightest channel 1)
    float beamWidth;        // half-opening angle (radians)
    float3 capColor;        // hotter polar caps
    float beamGain;
    float3 beamColor;
    float flare;            // magnetar flare 0…1
    float magnetosphere;    // glow strength (magnetars higher)
    int maxSteps;
    float pad0;
    float pad1;
};

struct NSOut { float4 position [[position]]; float2 ndc; };

vertex NSOut nsVertex(uint vid [[vertex_id]]) {
    float2 p = float2((vid << 1) & 2, vid & 2) * 2.0 - 1.0;
    NSOut o;
    o.position = float4(p, 0, 1);
    o.ndc = p;
    return o;
}

inline float nsHash(float3 p) {
    p = fract(p * 0.1031);
    p += dot(p, p.yzx + 33.33);
    return fract((p.x + p.y) * p.z);
}

inline float nsNoise(float3 x) {
    float3 i = floor(x), f = fract(x);
    f = f * f * (3.0 - 2.0 * f);
    return mix(mix(mix(nsHash(i), nsHash(i + float3(1, 0, 0)), f.x), mix(nsHash(i + float3(0, 1, 0)), nsHash(i + float3(1, 1, 0)), f.x), f.y),
               mix(mix(nsHash(i + float3(0, 0, 1)), nsHash(i + float3(1, 0, 1)), f.x), mix(nsHash(i + float3(0, 1, 1)), nsHash(i + float3(1, 1, 1)), f.x), f.y), f.z);
}

inline float3 nsStarfield(float3 d, float time) {
    d = normalize(d);
    float3 col = float3(0.010, 0.012, 0.020) + exp(-8.0 * d.y * d.y) * 0.12 * float3(0.25, 0.22, 0.35);
    float h = nsHash(floor(d * 420.0));
    if (h > 0.992) col += float3(0.9, 0.92, 1.0) * pow((h - 0.992) / 0.008, 3.0) * 2.5 * (0.7 + 0.3 * sin(time * 1.7 + h * 80.0));
    return col;
}

// Surface radiance at unit normal `n` seen along `dir`: the hot crust, the
// polar caps (both magnetic poles) and a faint crustal pattern.
inline float3 nsSurface(float3 n, float3 dir, constant NSParams &P) {
    float mu = saturate(dot(n, -dir));
    // Neutron-star atmospheres limb-darken mildly.
    float limb = 0.55 + 0.45 * pow(mu, 0.5);
    float cMag = abs(dot(n, P.magAxis));
    float cap = smoothstep(0.86, 0.985, cMag);
    float halo = smoothstep(0.55, 0.95, cMag) * 0.35;
    // Crust mottling that turns with the star (pattern in the magnetic frame).
    float3 t = normalize(cross(P.spinAxis, P.magAxis) + float3(1e-4, 0, 0));
    float3 b = cross(P.magAxis, t);
    float3 q = float3(dot(n, t), dot(n, b), dot(n, P.magAxis));
    float mott = 0.85 + 0.3 * nsNoise(q * 7.0 + 3.0);
    float3 c = P.surfaceColor * mott * (1.0 + halo) + P.capColor * cap * 3.5;
    c *= 1.0 + P.flare * 4.0;
    return c * limb * 1.6;
}

// Emission from the beams and magnetosphere at point `p` (in Rs), along a
// path element `ds`, for light travelling along `dir`. Beams are narrow
// cones along ±magAxis starting just above the poles; they are brightest
// when looked into (relativistic beaming), so a viewer inside the cone sees
// the pulse, others see the faint sideways glow of the cone.
inline float3 nsVolume(float3 p, float3 dir, float ds, constant NSParams &P) {
    float r = length(p);
    if (r < P.radius) return float3(0);
    float3 u = p / r;
    float c = dot(u, P.magAxis);
    float ang = acos(clamp(abs(c), 0.0, 1.0));
    float w = P.beamWidth;
    float cone = exp(-ang * ang / (2.0 * w * w));
    // Fades along the beam and starts a little above the surface.
    float along = smoothstep(P.radius * 1.05, P.radius * 1.6, r) * exp(-(r - P.radius) / 45.0);
    // Looking into the beam: the ray direction (towards the camera) is the
    // reverse of `dir`; light along the beam axis away from the star.
    float3 axisOut = P.magAxis * sign(c);
    float into = pow(saturate(dot(-dir, axisOut)), 40.0);
    float3 beam = P.beamColor * cone * along * (0.004 + 0.08 * into) * P.beamGain;
    // Magnetosphere: dipole-like glow, brightest near the star, along field
    // loops (sin²θ shape) and stronger in a flare.
    float s2 = 1.0 - c * c;
    float loop = exp(-pow(r / max(s2 * P.radius * 3.2, P.radius * 0.6) - 1.0, 2.0) * 6.0);
    float glow = P.magnetosphere * (loop * 0.6 + exp(-(r - P.radius) / 1.2) * 0.4) * (1.0 + 3.0 * P.flare)
               * exp(-(r - P.radius) / 12.0);
    float3 mcol = mix(P.beamColor, float3(0.75, 0.85, 1.0), 0.5);
    return (beam + mcol * glow) * ds;
}

fragment float4 nsFragment(NSOut in [[stage_in]], constant NSParams &P [[buffer(0)]]) {
    float4 w = P.invViewProj * float4(in.ndc, 0.5, 1.0);
    float3 dir = normalize(w.xyz / w.w - P.camPos);
    float3 pos = P.camPos;
    float R = P.radius;
    float3 acc = float3(0);
    // x'' = −(3/2)·h²·x / r⁵ with Rs = 1 (see BlackHole.metal).
    float h2 = length_squared(cross(pos, dir));
    float step = 0.1;
    const int maxSteps = clamp(P.maxSteps, 16, 500);
    for (int i = 0; i < maxSteps; i++) {
        float r = length(pos);
        float3 a0 = -1.5 * h2 * pos / (r * r * r * r * r);
        float3 vHalf = dir + a0 * (0.5 * step);
        float3 next = pos + vHalf * step;
        float rN = length(next);
        float3 a1 = -1.5 * h2 * next / (rN * rN * rN * rN * rN);
        float3 dirN = normalize(vHalf + a1 * (0.5 * step));
        float3 seg = next - pos;
        float segLen = length(seg);
        acc += nsVolume(pos + seg * 0.5, seg / max(segLen, 1e-6), segLen, P);
        if (rN < R) {
            // Surface hit: bisect the segment for the crossing.
            float t0 = 0.0, t1 = 1.0;
            for (int k = 0; k < 10; k++) {
                float tm = (t0 + t1) * 0.5;
                if (length(pos + seg * tm) > R) t0 = tm; else t1 = tm;
            }
            float3 hit = pos + seg * t1;
            acc += nsSurface(normalize(hit), seg / max(segLen, 1e-6), P);
            return float4(acc * P.exposure, 1.0);
        }
        pos = next;
        dir = dirN;
        // Fine steps near the star, coarse far out.
        step = clamp(0.04 * rN, 0.03, 6.0);
        if (rN > 400.0 && dot(dir, pos) > 0.0) break;
    }
    acc += nsStarfield(dir, P.time);
    return float4(max(acc, 0.0) * P.exposure, 1.0);
}
