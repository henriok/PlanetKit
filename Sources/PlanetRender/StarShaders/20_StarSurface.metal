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
// Closest approach of a ray to a segment a→b: (distance, ray t, segment s).
inline float3 raySegment(float3 ro, float3 rd, float3 a, float3 b) {
    float3 ab = b - a, w = ro - a;
    float d = dot(rd, ab), e = dot(ab, ab), f = dot(ab, w), g = dot(rd, w);
    float den = e - d * d;
    float s = den > 1e-7 ? clamp((f - d * g) / den, 0.0, 1.0) : 0.0;
    float t = d * s - g;
    return float3(length(w + rd * t - ab * s), t, s);
}

// Point on prominence loop `i` at s ∈ [0, 1] (foot to foot), in the star's
// world frame. Loops are anchored on the surface and turn with the local
// (differential) rotation, like the spots. Active-region loops sit in the
// spot belts; quiescent ones in the polar crown at higher latitude.
inline float3 promPoint(int i, int strand, float s, constant StarParams &P) {
    float h0 = sh(float3(i, P.seed, 17.0)), h1 = sh(float3(i, P.seed, 21.0));
    float h2 = sh(float3(i, P.seed, 23.0)), h3 = sh(float3(i, P.seed, 29.0));
    bool quiet = h3 > 0.65;
    float hemi = h0 > 0.5 ? 1.0 : -1.0;
    float lat = hemi * (quiet ? 0.85 + 0.2 * h1 : P.spotLat + (h2 - 0.5) * 0.2);
    float sl = sin(lat);
    float lon = 6.2831 * sh(float3(i, P.seed, 31.0)) + P.rotation * (1.0 - P.differential * sl * sl);
    // Footpoint separation and height (star radii); quiescent ones are long and tall.
    float span = quiet ? 0.18 + 0.12 * h2 : 0.06 + 0.07 * h1;
    float height = (quiet ? 0.10 + 0.08 * h1 : 0.04 + 0.09 * h2) * (1.0 + 0.06 * sin(P.time * 0.3 + 6.2831 * h3));
    // Tilt of the footpoint axis against the east–west line (Joy-like), and a twist.
    float tilt = hemi * (0.3 + 0.5 * h3);
    float u = (s - 0.5) * 2.0;
    float3 east = float3(-sin(lon), 0, cos(lon));
    float3 north = float3(-sl * cos(lon), cos(lat), -sl * sin(lon));
    float3 up = float3(cos(lat) * cos(lon), sl, cos(lat) * sin(lon));
    float3 axis = east * cos(tilt) + north * sin(tilt);
    float3 side = cross(up, axis);
    // Strands: neighbouring field lines, slightly offset and of different height.
    float so = float(strand) - 1.0;
    float arch = sqrt(max(1.0 - u * u, 0.0));
    float bulge = (0.25 * sin(3.1416 * s) + 0.08 * so) * span;
    float3 base = up + axis * (u * span) + side * (bulge * arch);
    return normalize(base) * (1.0 + height * (1.0 + 0.12 * so) * arch);
}

// Prominences along the ray up to `tMax` (the photosphere or companion hit).
// Returns emission; `absorb` gets the opacity of loops seen against the disc
// (filaments: dark there, bright above the limb).
inline float promLoops(float3 ro, float3 rd, float tMax, constant StarParams &P, thread float &absorb) {
    float glow = 0.0;
    absorb = 0.0;
    for (int i = 0; i < P.promCount; i++) {
        // Cheap bounding sphere around the loop before testing its segments.
        float3 mid = promPoint(i, 1, 0.5, P), foot = promPoint(i, 1, 0.0, P);
        float rad = length(mid - foot) + 0.03;
        float3 oc = ro - mid;
        float tb = -dot(oc, rd);
        if (length(oc + rd * tb) > rad || tb + rad < 0.0 || tb - rad > tMax) continue;
        for (int k = 0; k < 3; k++) {
            float3 a = promPoint(i, k, 0.0, P);
            for (int j = 1; j <= 10; j++) {
                float s1 = float(j) / 10.0;
                float3 b = promPoint(i, k, s1, P);
                float3 r = raySegment(ro, rd, a, b);
                a = b;
                if (r.y <= 0.0 || r.y > tMax) continue;
                float s = s1 - 0.1 * (1.0 - r.z);
                // Thicker at the top, threads draining towards the feet.
                float thick = 0.006 + 0.008 * sin(3.1416 * s);
                float drain = 0.55 + 0.45 * snoise(float3(s * 14.0 + P.time * 0.5 * (s - 0.5), float(i * 3 + k), P.seed));
                float v = exp(-r.x * r.x / (thick * thick)) * drain * (k == 1 ? 1.0 : 0.6);
                glow += v;
                absorb = max(absorb, saturate(v * 1.6));
            }
        }
    }
    return glow;
}

// Cinematic style, defined in 25_StarCinematic.metal.
inline float3 cinematicDisc(float3 p, float mu, constant StarParams &P, float absorb, float glow);
inline float3 cinematicHalo(float2 q, float rimR, float3 foot, constant StarParams &P, float glow);

fragment float4 starSurfaceFragment(StarOut in [[stage_in]], constant StarParams &P [[buffer(0)]]) {
    float4 w = P.invViewProj * float4(in.ndc, 0.5, 1.0);
    float3 rd = normalize(w.xyz / w.w - P.camPos);
    float3 ro = P.camPos;
    // Ray–spheroid (#112): equatorial radius 1, polar 1 / oblate. Scaling y
    // by `oblate` maps it to the unit sphere; t is the same in both spaces.
    float3 sc = float3(1.0, P.oblate, 1.0);
    float3 ros = ro * sc, rds = rd * sc;
    float qa = dot(rds, rds);
    float b = dot(ros, rds) / qa, c = (dot(ros, ros) - 1.0) / qa;
    float disc = b * b - c;
    float dCam = length(ro);
    // Screen-plane coordinates around the star for limb features: project
    // the ray's closest approach onto the plane facing the camera.
    float tc = -b;
    float3 closest = ro + rd * tc;
    float rimR = length(ros + rds * tc);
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
            // Cinematic: a dark, smouldering silhouette against the plasma.
            if (P.cinematic == 1.0) compCol = mix(starEmber(P.compColor), starGlow(P.compColor), 0.55) * (0.35 + 0.95 * pow(cmu, 0.5))
                                             + fireHue(P.color) * irr * 0.15;
        }
    }
    float tPrim = (disc > 0.0 && tc > 0.0) ? tc - sqrt(disc) : 1e30;
    // System style: exactly the System view's star (shared `systemStar`),
    // seen with this camera. The companion is a flat disc of its own colour
    // that covers the primary.
    if (P.cinematic == 2.0) {
        if (tComp < tPrim) {
            float3 n = normalize(ro + rd * tComp - P.compPos);
            float rc = sqrt(saturate(1.0 - pow(dot(n, -rd), 2.0)));
            return float4(systemStar(rc, P.compColor, P.exposure), 1.0);
        }
        float3 s = systemStar(rimR, P.color, P.exposure);
        // The companion's own halo, so it reads as a star beside the primary.
        if (P.compRadius > 0.0) {
            float3 oc = P.compPos - ro;
            float tcc = dot(oc, rd);
            if (tcc > 0.0) {
                float rr = length(ro + rd * tcc - P.compPos) / P.compRadius;
                if (rr >= 1.0) s += systemStar(rr, P.compColor, P.exposure) * (rimR < 1.0 ? 0.0 : 1.0);
            }
        }
        return float4(s, 1.0);
    }
    // Prominence loops in front of whatever the ray hits (#47).
    float promAbsorb = 0.0;
    float promGlow = P.promCount > 0 ? promLoops(ro, rd, min(tComp, tPrim), P, promAbsorb) : 0.0;
    // Chromosphere/prominence colour: H-alpha red blended with the star's
    // glow colour, so the rim belongs to the same star as the disc.
    float3 hAlpha = mix(float3(1.0, 0.22, 0.14), fireHue(P.color), 0.55);
    if (tComp < tPrim) return float4(compCol + hAlpha * promGlow * 3.0, 1.0);
    if (disc > 0.0 && tc > 0.0) {
        float3 hit = ro + rd * (tc - sqrt(disc));
        float3 p = normalize(hit * sc);                       // pattern point on the unit sphere
        float mu = saturate(dot(normalize(hit * sc * sc), -rd)); // true spheroid normal
        float3 gshade = gravityShade(atan2(hit.y, length(hit.xz)), P);
        // Limb darkening (Eddington-like, plus a stronger blue loss).
        float3 limb = float3(0.42, 0.36, 0.28) + float3(0.58, 0.64, 0.72) * pow(mu, float3(0.6, 0.7, 0.85));
        float3 base = P.color * limb * 0.9;
        float detail = P.detail;
        if (P.convective > 0.5 && detail > 0.0) {
            // Rotate the pattern with the star (equatorial rate).
            float a = P.rotation;
            float3 pr = float3(p.x * cos(a) + p.z * sin(a), p.y, -p.x * sin(a) + p.z * cos(a));
            float g = granulation(pr, P.granScale, P.time);
            // Giants (#112): few, huge cells with far stronger contrast than
            // solar granulation (Betelgeuse's surface is blotchy).
            g = 0.97 + (g - 0.97) * (1.0 + 0.6 * log2(max(P.granScale, 1.0)));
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
        // Seen against the disc a prominence is a filament: cooler gas that
        // absorbs the light below it, dark with a faint red edge.
        base = mix(base, base * 0.22 + hAlpha * 0.05, promAbsorb * 0.9);
        col = base * gshade;
        if (P.cinematic == 1.0) col = cinematicDisc(p, mu, P, promAbsorb, promGlow) * gshade;
    } else {
        // Outside the limb: chromosphere rim, prominences, corona.
        float h = rimR - 1.0;
        // Supergiant (#112): an uneven, lumpy limb from a few huge cells.
        if (P.lumpy > 0.0) {
            float ang = atan2(q.y, q.x);
            float bump = P.lumpy * 0.09 * fbm(float3(cos(ang) * 2.5, sin(ang) * 2.5, P.seed + P.time * 0.01));
            if (h < bump) {
                float f = 1.0 - h / max(bump, 1e-4);
                return float4(P.color * (0.18 + 0.25 * f) * (1.0 + 1.5 * P.outburst), 1.0);
            }
        }
        if (h > 0.0) {
            // Chromosphere: a thin rim (H-alpha-tinted), ~0.01 R.
            col += hAlpha * exp(-h / 0.012) * 1.6 * (0.4 + P.activity);
            // Corona: streamers along the equator, plumes at the poles.
            float ang = atan2(q.y, q.x);
            float streamers = 0.55 + 0.45 * pow(abs(cos(ang)), 3.0) + 0.25 * snoise(float3(ang * 6.0, P.seed, 0.0));
            float corona = pow(1.0 + h, -5.0) * streamers;
            col += mix(P.color, float3(1.0), 0.4) * corona * P.coronaGain * 0.06;
        }
        // Prominences above the limb glow in H-alpha (in front of the corona).
        col += hAlpha * promGlow * 3.0;
        if (P.cinematic == 1.0) col = cinematicHalo(q, rimR, normalize(closest), P, promGlow);
    }
    // Winds (#112): an optically thick wind veils the disc (Wolf-Rayet stars
    // show a soft glow, no sharp edge) and glows round it; dust outside.
    if (P.windDensity > 0.0) {
        float3 hue = mix(P.color, float3(0.75, 0.85, 1.0), 0.35);
        bool onDisc = disc > 0.0 && tc > 0.0;
        if (onDisc) {
            float veil = 1.0 - exp(-P.windDensity * (1.0 + 0.6 * rimR * rimR));
            col = mix(col, hue * 0.9 * (0.85 + 0.15 * (1.0 - rimR * rimR)), veil);
        } else {
            col += windGlow(rimR, q, P);
        }
    }
    if (!(disc > 0.0 && tc > 0.0)) col += dustGlow(rimR, q, P) + pinwheelGlow(q, P);
    col *= 1.0 + 1.5 * P.outburst;
    return float4(col, 1.0);
}
