#include <metal_stdlib>
using namespace metal;

// Asteroid belts (#46) and the habitable zone in the system view.
// Uses SysFrame from System.metal (files are concatenated in name order).

// Same compression as SystemLayout.orbitRadius(au:).
inline float sysDisplayRadius(float au) { return 4.0 + 9.0 * log2(1.0 + 2.0 * au); }

struct BeltParticle {
    float a, e, inc, node, peri, m0, size, kind;   // AU, radians; kind = composition
};

struct BeltFrame {
    float years;
    float starMass;
    float pointScale;   // pixels per unit size
    float brightness;
};

struct BeltOut {
    float4 position [[position]];
    float pointSize [[point_size]];
    float3 color;
};

vertex BeltOut sysBeltVertex(device const BeltParticle *parts [[buffer(0)]],
                             constant SysFrame &Fr [[buffer(1)]],
                             constant BeltFrame &B [[buffer(3)]],
                             uint vid [[vertex_id]]) {
    BeltParticle p = parts[vid];
    // Kepler III and Kepler's equation, as Orbit.positionAU.
    float period = sqrt(p.a * p.a * p.a / max(B.starMass, 1e-3));
    float M = fmod(p.m0 + 2.0 * M_PI_F * fmod(B.years / period, 1.0), 2.0 * M_PI_F);
    float E = p.e < 0.8 ? M : M_PI_F;
    for (int k = 0; k < 6; k++) E -= (E - p.e * sin(E) - M) / (1.0 - p.e * cos(E));
    float u0 = p.a * (cos(E) - p.e), v0 = p.a * sqrt(1.0 - p.e * p.e) * sin(E);
    float u = u0 * cos(p.peri) - v0 * sin(p.peri), v = u0 * sin(p.peri) + v0 * cos(p.peri);
    float X = u * cos(p.node) - v * cos(p.inc) * sin(p.node);
    float Y = u * sin(p.node) + v * cos(p.inc) * cos(p.node);
    float Z = v * sin(p.inc);
    float3 au = float3(X, Z, -Y);
    float d = length(au);
    float3 w = d > 0 ? au / d * sysDisplayRadius(d) : au;
    BeltOut o;
    o.position = Fr.viewProj * float4(w, 1);
    o.pointSize = clamp(1.0 + p.size * B.pointScale, 1.0, 4.0);
    // Rocky: dark grey-brown; icy: neutral to reddish; dusty: warm scattering.
    float3 base = p.kind < 0.5 ? float3(0.55, 0.50, 0.44)
                : p.kind < 1.5 ? mix(float3(0.75, 0.78, 0.82), float3(0.85, 0.60, 0.45), fract(p.m0 * 7.3))
                               : float3(0.95, 0.72, 0.55);
    // Phase brightening towards the side facing the camera's view of the star.
    float3 toStar = -normalize(w), toCam = normalize(Fr.camPos - w);
    float phase = 0.55 + 0.45 * dot(toStar, toCam);
    o.color = base * Fr.starColor * phase * B.brightness * (0.6 + 0.8 * p.size);
    return o;
}

// Comets (#115): CPU-built points in display space, two float4 per point
// (position + size, colour + brightness). Same round additive sprite.
vertex BeltOut sysCometVertex(device const float4 *pts [[buffer(0)]],
                              constant SysFrame &Fr [[buffer(1)]],
                              uint vid [[vertex_id]]) {
    float4 a = pts[vid * 2], c = pts[vid * 2 + 1];
    BeltOut o;
    o.position = Fr.viewProj * float4(a.xyz, 1);
    o.pointSize = clamp(a.w * 2.0, 1.0, 14.0);
    o.color = c.rgb * c.w * mix(float3(1.0), Fr.starColor, 0.3);
    return o;
}

fragment float4 sysBeltFragment(BeltOut in [[stage_in]], float2 pc [[point_coord]],
                                constant SysFrame &Fr [[buffer(1)]]) {
    float r = length(pc - 0.5) * 2.0;
    float a = saturate(1.0 - r * r);
    return float4(max(in.color * a * Fr.exposure, 0.0), 0);
}

// Flat annuli in the ecliptic plane: a belt's dust band (mode 0) or the
// habitable zone (mode 1). Radii in AU; the mesh spans [r0, r1].
struct BandParams {
    float r0, r1;            // mesh extent, AU
    float l0, l1, l2, l3;    // dust: inner, outer, -, -; HZ: opt. inner, cons. inner, cons. outer, opt. outer
    float intensity;
    int mode;
    float3 tint;
    float pad;
};

struct BandOut {
    float4 position [[position]];
    float au;
    float3 world;
};

vertex BandOut sysBandVertex(device const float2 *verts [[buffer(0)]],
                             constant SysFrame &Fr [[buffer(1)]],
                             constant BandParams &P [[buffer(3)]],
                             uint vid [[vertex_id]]) {
    float x = verts[vid].x, t = verts[vid].y;
    float au = mix(P.r0, P.r1, x);
    float r = sysDisplayRadius(au);
    float3 w = float3(cos(t) * r, 0, sin(t) * r);
    BandOut o;
    o.position = Fr.viewProj * float4(w, 1);
    o.au = au;
    o.world = w;
    return o;
}

fragment float4 sysBandFragment(BandOut in [[stage_in]],
                                constant SysFrame &Fr [[buffer(1)]],
                                constant BandParams &P [[buffer(3)]]) {
    float a = in.au;
    // Seen edge-on a flat band would vanish; seen face-on it should stay faint.
    float3 toCam = normalize(Fr.camPos - in.world);
    float faceOn = abs(toCam.y);
    float3 c;
    if (P.mode == 0) {
        float w = max(P.l1 - P.l0, 1e-3);
        float edge = smoothstep(P.l0, P.l0 + w * 0.15, a) * (1.0 - smoothstep(P.l1 - w * 0.15, P.l1, a));
        // Grazing view looks through more dust (optical depth ~ 1/|cos|).
        float depth = min(1.0 / max(faceOn, 0.08), 6.0);
        c = P.tint * Fr.starColor * edge * P.intensity * depth;
    } else {
        // Soft optimistic margins, a fuller conservative core, crisp edge lines
        // at the conservative limits. Hue runs warm (too hot) → green → cool.
        float opt = smoothstep(P.l0, P.l1, a) * (1.0 - smoothstep(P.l2, P.l3, a));
        float core = smoothstep(P.l1 * 0.98, P.l1 * 1.02, a) * (1.0 - smoothstep(P.l2 * 0.98, P.l2 * 1.02, a));
        float u = saturate((a - P.l0) / max(P.l3 - P.l0, 1e-4));
        float3 hue = u < 0.5 ? mix(float3(1.0, 0.55, 0.20), float3(0.25, 0.95, 0.45), u * 2.0)
                             : mix(float3(0.25, 0.95, 0.45), float3(0.25, 0.55, 1.0), u * 2.0 - 1.0);
        // Edge lines: width relative to the zone, independent of zoom (fwidth).
        float fw = max(fwidth(a), 1e-5);
        float line = exp(-pow((a - P.l1) / (fw * 1.5), 2.0)) + exp(-pow((a - P.l2) / (fw * 1.5), 2.0));
        float fill = 0.25 * opt + 0.75 * core;
        // Desaturated a little so the zone reads as a hint, not a ring.
        hue = mix(float3(0.6), hue, 0.7);
        c = hue * (fill * (0.25 + 0.75 * faceOn) + line * 0.6) * P.intensity;
    }
    return float4(max(c * Fr.exposure, 0.0), 0);
}
