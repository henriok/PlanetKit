#include <metal_stdlib>
using namespace metal;

// Spot groups: each is a bipolar pair (leading + following spot) in a belt
// at ±spotLat, rotating with the local (differential) rate. Returns the
// darkening factor (umbra ≈ 0.2, penumbra ≈ 0.65) and, in `fac`, a faculae
// brightening around the group (visible mainly near the limb).
inline float spots(float3 p, constant StarParams &P, thread float &fac) {
    float dark = 1.0;
    fac = 0.0;
    for (int g = 0; g < P.spotCount; g++) {
        float hg = sh(float3(g, P.seed, 3.1));
        float hemi = hg > 0.5 ? 1.0 : -1.0;
        float lat = hemi * (P.spotLat + (sh(float3(g, P.seed, 5.3)) - 0.5) * 0.25);
        float lon0 = 6.2831 * sh(float3(g, P.seed, 9.7));
        // Differential rotation: lower rate at high latitude.
        float s = sin(lat);
        float lon = lon0 + P.rotation * (1.0 - P.differential * s * s);
        float size = (0.025 + 0.05 * sh(float3(g, P.seed, 2.2))) * (0.6 + 0.8 * P.activity);
        for (int k = 0; k < 2; k++) {
            // Leading spot (larger) and following spot, tilted toward the
            // equator (Joy's law).
            float dl = k == 0 ? 0.0 : -2.6 * size;
            float dp = k == 0 ? 0.0 : hemi * 0.5 * size;
            float la = lat + dp, lo = lon + dl;
            float3 c = float3(cos(la) * cos(lo), sin(la), cos(la) * sin(lo));
            float r = k == 0 ? size : size * 0.7;
            float d = acos(clamp(dot(p, c), -1.0, 1.0)) / r;
            // Ragged edge from noise.
            d *= 1.0 + 0.25 * (snoise(p * 40.0 + float(g)) - 0.5);
            float umbra = 1.0 - smoothstep(0.35, 0.45, d);
            float pen = 1.0 - smoothstep(0.85, 1.0, d);
            dark = min(dark, mix(1.0, mix(0.65, 0.2, umbra), pen));
            fac = max(fac, smoothstep(3.0, 1.2, d) * (1.0 - pen));
        }
    }
    return dark;
}

// A prominence: a magnetic loop arching off the limb, glowing in H-alpha
// red. `q` is the screen-plane offset from the star centre (star radii),
// `ang` the loop's position angle on the limb.
inline float prominence(float2 q, float ang, float height, float width, float time, float h) {
    float2 dir = float2(cos(ang), sin(ang));
    float2 perp = float2(-dir.y, dir.x);
    float along = dot(q, perp), out = dot(q, dir) - 1.0;
    if (out < -0.02 || out > height * 1.3) return 0.0;
    // Loop: an arch of half-width `width` and height `height`.
    float x = along / width;
    if (abs(x) > 1.2) return 0.0;
    float arch = height * sqrt(max(1.0 - x * x, 0.0));
    float thick = 0.016 + 0.012 * h;
    float d = abs(out - arch);
    // Threads along the field lines, slowly draining.
    float threads = 0.6 + 0.4 * snoise(float3(x * 9.0, out * 30.0 - time * 0.4, h * 10.0));
    return exp(-d * d / (thick * thick)) * threads * smoothstep(1.2, 0.9, abs(x));
}

fragment float4 starSurfaceFragment(StarOut in [[stage_in]], constant StarParams &P [[buffer(0)]]) {
    float4 w = P.invViewProj * float4(in.ndc, 0.5, 1.0);
    float3 rd = normalize(w.xyz / w.w - P.camPos);
    float3 ro = P.camPos;
    // Ray–sphere (radius 1).
    float b = dot(ro, rd), c = dot(ro, ro) - 1.0;
    float disc = b * b - c;
    float dCam = length(ro);
    // Screen-plane coordinates around the star for limb features: project
    // the ray's closest approach onto the plane facing the camera.
    float tc = -b;
    float3 closest = ro + rd * tc;
    float rimR = length(closest);
    float3 vz = -ro / dCam;
    float3 vx = normalize(cross(abs(vz.y) < 0.9 ? float3(0, 1, 0) : float3(1, 0, 0), vz));
    float3 vy = cross(vz, vx);
    float2 q = float2(dot(closest, vx), dot(closest, vy));

    float3 col = float3(0);
    // Eclipsing companion (#51): a limb-darkened sphere, nearer hit wins.
    float tComp = 1e30;
    float3 compCol = float3(0);
    if (P.compRadius > 0.0) {
        float3 oc = ro - P.compPos;
        float cb = dot(oc, rd), cc = dot(oc, oc) - P.compRadius * P.compRadius;
        float cd = cb * cb - cc;
        if (cd > 0.0 && -cb - sqrt(cd) > 0.0) {
            tComp = -cb - sqrt(cd);
            float3 n = normalize(oc + rd * tComp);
            float cmu = saturate(dot(n, -rd));
            // Lit hemisphere towards the primary (reflection effect), cooler limb.
            float irr = saturate(dot(n, normalize(-P.compPos))) * 0.25;
            compCol = P.compColor * (0.35 + 0.65 * pow(cmu, 0.7)) + P.color * irr * 0.2;
        }
    }
    float tPrim = (disc > 0.0 && tc > 0.0) ? tc - sqrt(disc) : 1e30;
    if (tComp < tPrim) return float4(compCol, 1.0);
    if (disc > 0.0 && tc > 0.0) {
        float3 p = normalize(ro + rd * (tc - sqrt(disc)));
        float mu = saturate(dot(p, -rd));
        // Limb darkening (Eddington-like, plus a stronger blue loss).
        float3 limb = float3(0.42, 0.36, 0.28) + float3(0.58, 0.64, 0.72) * pow(mu, float3(0.6, 0.7, 0.85));
        float3 base = P.color * limb * 0.9;
        float detail = P.detail;
        if (P.convective > 0.5 && detail > 0.0) {
            // Rotate the pattern with the star (equatorial rate).
            float a = P.rotation;
            float3 pr = float3(p.x * cos(a) + p.z * sin(a), p.y, -p.x * sin(a) + p.z * cos(a));
            float g = granulation(pr, P.granScale, P.time);
            // Supergranulation / large-scale brightness noise.
            g *= 0.96 + 0.08 * fbm(pr * 6.0 + P.seed);
            base *= mix(1.0, g, detail * (0.4 + 0.6 * mu));
            float fac = 0.0;
            float dark = spots(p, P, fac);
            base *= mix(1.0, dark, saturate(detail * 2.0));
            // Faculae: bright near the limb (where mu is small).
            base *= 1.0 + 0.35 * fac * (1.0 - mu) * detail;
        } else if (detail > 0.0) {
            // Radiative star: smooth, faint large-scale mottling only.
            base *= 0.98 + 0.04 * fbm(p * 4.0 + P.seed);
        }
        // Flare: a short, intense brightening near an active region.
        if (P.flare > 0.0) {
            float d = acos(clamp(dot(p, P.flarePos), -1.0, 1.0));
            base += float3(1.0, 0.95, 0.9) * P.flare * 6.0 * exp(-d * d / 0.0015);
        }
        col = base;
    } else {
        // Outside the limb: chromosphere rim, prominences, corona.
        float h = rimR - 1.0;
        if (h > 0.0) {
            // Chromosphere: a thin red rim (H-alpha), ~0.01 R.
            col += float3(1.0, 0.18, 0.12) * exp(-h / 0.012) * 1.6 * (0.4 + P.activity);
            // Corona: streamers along the equator, plumes at the poles.
            float ang = atan2(q.y, q.x);
            float streamers = 0.55 + 0.45 * pow(abs(cos(ang)), 3.0) + 0.25 * snoise(float3(ang * 6.0, P.seed, 0.0));
            float corona = pow(1.0 + h, -5.0) * streamers;
            col += float3(0.9, 0.92, 1.0) * corona * P.coronaGain * 0.06;
            // Prominences (in front of the corona), only for convective stars.
            for (int i = 0; i < P.promCount; i++) {
                float hi = sh(float3(i, P.seed, 17.0));
                float pa = 6.2831 * hi + P.rotation * 0.15;
                float ht = 0.04 + 0.1 * sh(float3(i, P.seed, 21.0));
                float wd = 0.05 + 0.08 * sh(float3(i, P.seed, 23.0));
                col += float3(1.0, 0.22, 0.14) * prominence(q, pa, ht, wd, P.time, hi) * 3.0;
            }
        }
    }
    return float4(col, 1.0);
}
