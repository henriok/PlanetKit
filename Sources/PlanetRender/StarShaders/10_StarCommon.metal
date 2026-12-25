#include <metal_stdlib>
using namespace metal;

// Close-up star (#47): a ray-cast photosphere with limb darkening,
// granulation, sunspots (umbra + penumbra), faculae and differential
// rotation, plus prominences, chromosphere and corona outside the limb.
// Procedural only (no textures). Output is linear HDR (PostProcessor).

struct StarParams {
    float4x4 invViewProj;
    float3 camPos;          // star radii, star at the origin
    float time;             // seconds (granulation, flares)
    float3 color;           // blackbody hue of the photosphere
    float rotation;         // equatorial rotation angle (radians)
    float activity;
    float differential;     // k in Ω(φ) = Ω_eq (1 − k sin²φ)
    float granScale;        // cell size relative to solar
    float convective;       // 0 or 1
    float spotLat;          // mean spot belt latitude (radians)
    int spotCount;
    int promCount;
    float flare;            // 0…1 flare brightness now
    float3 flarePos;        // unit vector on the surface
    float seed;
    float coronaGain;
    float detail;           // 0 far (smooth disc) … 1 close
    float compRadius;       // eclipsing companion radius (primary radii), 0 = none
    float cinematic;        // style: 0 realistic, 1 cinematic, 2 system-view look
    float3 compPos;         // companion centre (primary radii)
    float3 compColor;       // companion radiance (already scaled)
    float exposure;         // presentation exposure scale (system style keeps its colour)
    float oblate;           // equatorial / polar radius (#112), 1 = round
    float omega2;           // Ω² Rp³ / GM of the Roche model, 0 = none
    float gdMean;           // disc-mean gravity darkening
    float windDensity;      // wind optical depth (#112), 0 = none
    float windExtent;       // visible wind / dust extent, star radii
    float windSpeed;        // flow speed of the wind streaks
    float dust;             // dust envelope or pinwheel strength
    float pinwheel;         // 1 = WR 104 dust spiral
    float pinwheelPeriod;   // display seconds per turn
    float lumpy;            // uneven supergiant limb, 0 … 1
    float outburst;         // LBV outburst brightness now, 0 … 1
};

// Fast rotator (#112): von Zeipel gravity darkening T/T_pole at latitude
// `lat`, mirroring `StarSurface.gravityDarkening(latitude:)`.
inline float gravityDark(float lat, constant StarParams &P) {
    if (P.omega2 <= 0.0) return 1.0;
    float re = P.oblate, c = cos(lat), s = sin(lat);
    float r = 1.0 / sqrt(c * c / (re * re) + s * s);
    float gr = -1.0 / (r * r) + P.omega2 * r * c * c;
    float gt = P.omega2 * r * s * c;
    return pow(sqrt(gr * gr + gt * gt), 0.25);
}

// Colour and brightness of a gravity-darkened point: hotter poles read
// brighter and bluer, the cooler equator dimmer and warmer.
inline float3 gravityShade(float lat, constant StarParams &P) {
    float rel = gravityDark(lat, P) / P.gdMean;
    return pow(rel, 2.8) * pow(float3(rel), float3(-0.6, 0.0, 0.9));
}

struct StarOut { float4 position [[position]]; float2 ndc; };

vertex StarOut starSurfaceVertex(uint vid [[vertex_id]]) {
    float2 p = float2((vid << 1) & 2, vid & 2) * 2.0 - 1.0;
    StarOut o;
    o.position = float4(p, 0, 1);
    o.ndc = p;
    return o;
}

inline float sh(float3 p) {
    p = fract(p * 0.3183099 + 0.1);
    p *= 17.0;
    return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

inline float snoise(float3 x) {
    float3 i = floor(x), f = fract(x);
    f = f * f * (3.0 - 2.0 * f);
    return mix(mix(mix(sh(i), sh(i + float3(1, 0, 0)), f.x), mix(sh(i + float3(0, 1, 0)), sh(i + float3(1, 1, 0)), f.x), f.y),
               mix(mix(sh(i + float3(0, 0, 1)), sh(i + float3(1, 0, 1)), f.x), mix(sh(i + float3(0, 1, 1)), sh(i + float3(1, 1, 1)), f.x), f.y), f.z);
}

inline float fbm(float3 p) {
    float s = 0.0, a = 0.5;
    for (int i = 0; i < 4; i++) { s += a * snoise(p); p = p * 2.03 + 1.7; a *= 0.5; }
    return s;
}

// Granulation: Voronoi-like convection cells. Bright cell centres (hot
// rising gas), dark narrow lanes (cool sinking gas). Returns about 0.85…1.1.
inline float granulation(float3 p, float scale, float time) {
    float3 q = p * (60.0 / scale);
    float3 i = floor(q), f = fract(q);
    float d1 = 8.0, d2 = 8.0;
    for (int z = -1; z <= 1; z++)
    for (int y = -1; y <= 1; y++)
    for (int x = -1; x <= 1; x++) {
        float3 g = float3(x, y, z);
        float3 h = float3(sh(i + g), sh(i + g + 7.1), sh(i + g + 13.7));
        // Cells evolve on ~10 min solar time scales; here a few seconds.
        float3 o = 0.5 + 0.4 * sin(time * 0.35 + 6.2831 * h);
        float d = length(g + o - f);
        if (d < d1) { d2 = d1; d1 = d; } else if (d < d2) { d2 = d; }
    }
    float lane = smoothstep(0.0, 0.22, d2 - d1);
    return 0.86 + 0.22 * lane * (1.0 - 0.35 * d1);
}

// ---- Cinematic style (not physical): turbulent, glowing plasma ----

// Ridged turbulence: sharp bright crests where the noise folds.
inline float ridged(float3 p) {
    float s = 0.0, a = 0.5;
    for (int i = 0; i < 5; i++) {
        float n = 1.0 - abs(snoise(p) * 2.0 - 1.0);
        s += a * n * n;
        p = p * 2.1 + 3.7; a *= 0.5;
    }
    return s;
}

// Domain-warped plasma, 0…~1: churning cells, bright filaments and dark
// cool pockets, flowing over time.
inline float plasma(float3 p, float time, float seed) {
    float3 q = p * 3.0 + seed;
    float3 w = float3(fbm(q + float3(0, 0, time * 0.06)),
                      fbm(q + float3(5.2, 1.3, -time * 0.05)),
                      fbm(q + float3(2.8, 7.1, time * 0.04)));
    float3 r = q + 2.2 * w;
    float n = fbm(r * 1.7 + time * 0.03);
    float fil = ridged(r * 2.6 - time * 0.04);
    return saturate(0.35 * n + 0.75 * fil * fil);
}

// Cinematic palette, all derived from the star's display tint (the same
// colour the system view shows) so the views read as one star:
// fireHue = saturated glow, ember = deep lows, white-hot = the tint itself
// lifted towards white. Brightness-free (normalised); callers scale it.
inline float3 fireHue(float3 hue) {
    return starGlow(hue) / max(max(hue.x, hue.y), max(hue.z, 1e-4));
}
inline float3 heatRamp(float t, float3 hue) {
    float m = max(max(hue.x, hue.y), max(hue.z, 1e-4));
    float3 tint = hue / m, glow = fireHue(hue), ember = starEmber(hue) / m;
    float3 c = mix(ember * 0.02, ember * 0.3, smoothstep(0.05, 0.35, t));
    c = mix(c, mix(glow, tint, 0.6) * 0.85, smoothstep(0.3, 0.6, t));
    c = mix(c, tint * 1.25, smoothstep(0.5, 0.8, t));
    c = mix(c, mix(tint, float3(1.0), 0.5) * 1.6, smoothstep(0.85, 1.0, t));
    // Deep blue reads dark: keep hot stars as bright as warm ones.
    float luma = dot(tint, float3(0.2126, 0.7152, 0.0722));
    return c * clamp(0.8 / max(luma, 1e-3), 1.0, 2.2);
}
