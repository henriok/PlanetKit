#include <metal_stdlib>
using namespace metal;

// System view (view 1): one star and its planets as small textured spheres.
// Planet colour comes from the baked PlanetSummary maps, so this stays cheap.

struct SysFrame {
    float4x4 viewProj;
    float3 camPos;
    float starRadius;
    float3 starColor;
    float exposure;
};

struct SysBody {
    float4x4 model;        // tilt, spin, scale (radius) and position
    float3 centre;
    float radius;
    float3 atmoColor;
    float atmoDensity;
    float ringInner;       // in planet radii, 0 = none
    float ringOuter;
    int hasEmission;
    float pad;
    float3 ringColor;
    float pad2;
};

struct SphereOut {
    float4 position [[position]];
    float3 world;
    float3 local;          // unit direction in the planet frame
    uint body [[flat]];
};

vertex SphereOut sysSphereVertex(device const packed_float3 *dirs [[buffer(0)]],
                                 constant SysFrame &Fr [[buffer(1)]],
                                 device const SysBody *bodies [[buffer(2)]],
                                 uint vid [[vertex_id]], uint iid [[instance_id]]) {
    SysBody b = bodies[iid];
    float3 d = float3(dirs[vid]);
    float3 w = (b.model * float4(d, 1)).xyz;
    SphereOut o;
    o.position = Fr.viewProj * float4(w, 1);
    o.world = w;
    o.local = d;
    o.body = iid;
    return o;
}

inline float2 equirect(float3 d) {
    float lon = (abs(d.x) + abs(d.z) > 1e-12) ? atan2(d.z, d.x) : 0.0;   // pole: atan2(0,0) is NaN (#34)
    float lat = asin(clamp(d.y, -1.0, 1.0));
    return float2(lon / (2.0 * M_PI_F) + 0.5, 0.5 - lat / M_PI_F);
}

// Fraction of light passing the ring plane on the way from the star
// (planet frame, unit radius), using the baked radial density.
inline float sysRingShadow(float3 pLocal, float3 sunLocal, SysBody b, texture2d_array<float> rings, uint layer) {
    if (b.ringOuter <= 0.0 || abs(sunLocal.y) < 1e-4) return 1.0;
    float t = -pLocal.y / sunLocal.y;
    if (t <= 0.0) return 1.0;
    float r = length((pLocal + sunLocal * t).xz);
    float x = (r - b.ringInner) / max(b.ringOuter - b.ringInner, 1e-4);
    if (x <= 0.0 || x >= 1.0) return 1.0;
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    return 1.0 - 0.85 * rings.sample(s, float2(x, 0.5), layer).r;
}

// Linear HDR output (#24); the shared post pass tone maps once.
inline float3 sysOut(float3 c) {
    return max(c, 0.0);
}

fragment float4 sysSphereFragment(SphereOut in [[stage_in]],
                                  constant SysFrame &Fr [[buffer(1)]],
                                  device const SysBody *bodies [[buffer(2)]],
                                  texture2d_array<float> maps [[texture(0)]],
                                  texture2d_array<float> glows [[texture(1)]],
                                  texture2d_array<float> rings [[texture(2)]]) {
    SysBody b = bodies[in.body];
    float3 n = normalize(in.world - b.centre);
    float3 toStar = normalize(-b.centre);              // star at the origin
    float3 toCam = normalize(Fr.camPos - in.world);
    constexpr sampler s(filter::linear, mip_filter::linear, address::repeat);
    float2 uv = equirect(normalize(in.local));
    float3 albedo = maps.sample(s, uv, in.body).rgb;
    float ndl = dot(n, toStar);
    // Soft terminator; denser air spreads light a little past it.
    float lit = smoothstep(-0.05 - 0.1 * b.atmoDensity, 0.25, ndl) * saturate(ndl + 0.15);
    float3x3 rot = float3x3(b.model[0].xyz, b.model[1].xyz, b.model[2].xyz) / b.radius;
    float3 sunLocal = transpose(rot) * toStar;
    lit *= sysRingShadow(normalize(in.local), sunLocal, b, rings, in.body);
    float3 c = albedo * Fr.starColor * lit * 1.6;
    if (b.hasEmission != 0) c += glows.sample(s, uv, in.body).rgb * 1.4;
    // Atmosphere: brighter rim on the day side, a little on the night side.
    float rim = pow(1.0 - saturate(dot(n, toCam)), 3.0);
    float air = saturate(b.atmoDensity);
    c += b.atmoColor * Fr.starColor * rim * air * (smoothstep(-0.3, 0.4, ndl) * 1.2 + 0.03);
    return float4(sysOut(c * Fr.exposure), 1);
}

// Atmosphere halo: a slightly larger shell, additive, only the limb shows.
fragment float4 sysHaloFragment(SphereOut in [[stage_in]],
                                constant SysFrame &Fr [[buffer(1)]],
                                device const SysBody *bodies [[buffer(2)]]) {
    SysBody b = bodies[in.body];
    // Closest distance of the view ray to the planet centre, in planet radii:
    // the glow falls off outside the limb and ends at the halo shell.
    float3 ray = normalize(in.world - Fr.camPos);
    float3 oc = b.centre - Fr.camPos;
    float imp = length(oc - ray * dot(oc, ray)) / b.radius;
    float3 toStar = normalize(-b.centre);
    float3 limbN = normalize((Fr.camPos + ray * dot(oc, ray)) - b.centre);
    float a = exp(-max(imp - 1.0, 0.0) * 60.0) * (1.0 - smoothstep(1.03, 1.06, imp)) * saturate(b.atmoDensity * 1.5);
    float day = smoothstep(-0.4, 0.5, dot(limbN, toStar));
    float3 c = b.atmoColor * Fr.starColor * a * day * 0.8;
    return float4(sysOut(c * Fr.exposure), 0);
}

// Rings: a flat annulus per ringed body, lit by the star, shadowed by the planet.
struct RingOut {
    float4 position [[position]];
    float3 world;
    float x;
    uint body [[flat]];
};

vertex RingOut sysRingVertex(device const float2 *verts [[buffer(0)]],
                             constant SysFrame &Fr [[buffer(1)]],
                             device const SysBody *bodies [[buffer(2)]],
                             uint vid [[vertex_id]], uint iid [[instance_id]]) {
    SysBody b = bodies[iid];
    float x = verts[vid].x, t = verts[vid].y;
    float r = mix(b.ringInner, b.ringOuter, x);
    float3 local = float3(cos(t) * r, 0, sin(t) * r);
    float3 w = (b.model * float4(local, 1)).xyz;
    RingOut o;
    o.position = b.ringOuter > 0 ? Fr.viewProj * float4(w, 1) : float4(0, 0, -2, 1);
    o.world = w;
    o.x = x;
    o.body = iid;
    return o;
}

fragment float4 sysRingFragment(RingOut in [[stage_in]],
                                constant SysFrame &Fr [[buffer(1)]],
                                device const SysBody *bodies [[buffer(2)]],
                                texture2d_array<float> rings [[texture(2)]]) {
    SysBody b = bodies[in.body];
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float dens = rings.sample(s, float2(in.x, 0.5), in.body).r;
    // Planet shadow: is the point behind the planet as seen from the star?
    float3 p = (in.world - b.centre) / b.radius;
    float3 toStar = normalize(-b.centre);
    float along = dot(p, toStar);
    float perp = length(p - toStar * along);
    float shadow = along < 0 ? mix(0.05, 1.0, smoothstep(0.97, 1.02, perp)) : 1.0;
    float3 c = b.ringColor * Fr.starColor * dens * shadow * 0.9;
    return float4(sysOut(c * Fr.exposure), dens * 0.85);
}

// Star: a bright disc with limb darkening and a soft corona billboard.
struct StarOut {
    float4 position [[position]];
    float2 q;
};

vertex StarOut sysStarVertex(constant SysFrame &Fr [[buffer(1)]],
                             constant float4x4 &billboard [[buffer(3)]],
                             uint vid [[vertex_id]]) {
    float2 c[4] = { float2(-1, -1), float2(1, -1), float2(-1, 1), float2(1, 1) };
    float k = kSysStarQuad;   // halo extent in star radii (StarLook.swift)
    float3 w = (billboard * float4(c[vid] * Fr.starRadius * k, 0, 1)).xyz;
    StarOut o;
    o.position = Fr.viewProj * float4(w, 1);
    o.q = c[vid] * k;
    return o;
}

fragment float4 sysStarFragment(StarOut in [[stage_in]], constant SysFrame &Fr [[buffer(1)]]) {
    float r = length(in.q);
    // Displayed colour = StarColor.display (shared with the close-ups);
    // Fr.starColor stays the physical light colour for the planets.
    float3 tint = starTint(Fr.starColor);
    float m = max(max(tint.x, tint.y), tint.z);
    float3 hue = pow(tint / max(m, 1e-4), float3(kSysStarTintBoost));
    float lvl = clamp(kSysStarDiscGain * m, 0.0, 1.0);
    float3 c;
    if (r < 1.0) {
        // Display colour, flat to the edge (no dark limb: at this scale a
        // star should read as a glowing ball, not a shaded sphere); a faint
        // brightening towards the centre. Brightness (variable stars)
        // scales it. Pre-inverted through ACES so the hue survives.
        float mu = sqrt(1.0 - r * r);
        c = acesInverse(hue * lvl * (kSysStarLimbBase + kSysStarLimbWeight * mu)) / max(Fr.exposure, 1e-4);
    } else {
        // The halo starts at the disc's own edge colour and fades out, so
        // there is no seam or dark ring between disc and glow.
        float3 edge = acesInverse(hue * lvl * kSysStarLimbBase) / max(Fr.exposure, 1e-4);
        c = edge * exp(-(r - 1.0) * kSysStarEdgeFalloff)
          + starGlow(tint) * exp(-(r - 1.0) * kSysStarGlowFalloff) * kSysStarGlowGain / r;
    }
    return float4(sysOut(c), 0);
}

// Orbits: thin line strips, faded.
struct LineOut { float4 position [[position]]; float4 color; };

vertex LineOut sysOrbitVertex(device const packed_float3 *pts [[buffer(0)]],
                              constant SysFrame &Fr [[buffer(1)]],
                              constant float4 &color [[buffer(3)]],
                              uint vid [[vertex_id]]) {
    LineOut o;
    o.position = Fr.viewProj * float4(float3(pts[vid]), 1);
    o.color = color;
    return o;
}

fragment float4 sysOrbitFragment(LineOut in [[stage_in]]) { return in.color; }
