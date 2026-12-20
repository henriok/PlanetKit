#include <metal_stdlib>
using namespace metal;

// Cinematic star (StarRenderStyle.cinematic): deliberately not physical.
// A churning, domain-warped plasma surface with white-hot filaments and
// dark cool pockets, a limb that burns brighter instead of darkening, a
// flame-like corona of rays licking outward, and bright erupting loops.
// The star's temperature only sets the hue; brightness is pushed into HDR
// so the shared bloom makes it glare.

// Surface radiance for a photosphere point `p` (star frame), `mu` = cos of
// the view angle. `absorb`/`glow` come from the prominence loops.
inline float3 cinematicDisc(float3 p, float mu, constant StarParams &P, float absorb, float glow) {
    float a = P.rotation;
    float3 pr = float3(p.x * cos(a) + p.z * sin(a), p.y, -p.x * sin(a) + p.z * cos(a));
    float t = P.time;
    float heat = plasma(pr, t, P.seed);
    // Fine boiling cells on top, sharper on convective stars.
    float cells = granulation(pr, P.granScale * 1.6, t * 2.5);
    heat = saturate(heat * (0.75 + 0.5 * (cells - 0.86) / 0.22 * P.convective + 0.25 * (1.0 - P.convective)));
    // Active regions: spot belts become dark, writhing scars with hot rims.
    float fac = 0.0;
    float dark = spots(p, P, fac);
    heat = mix(heat * 0.15, heat, dark);
    heat = saturate(heat + fac * 0.35 + (1.0 - dark) * (dark > 0.25 ? 0.5 : 0.0));
    // Pulsing hot spots: slow throbs across the surface.
    float throb = snoise(pr * 4.0 + float3(0, t * 0.25, P.seed));
    heat = saturate(heat + 0.25 * smoothstep(0.6, 0.9, throb) * (0.6 + 0.4 * sin(t * 1.7 + throb * 9.0)));
    float3 c = heatRamp(heat, P.color) * (0.55 + 0.3 * P.activity);
    // Variable stars scale P.color's brightness (hue max = 1 when steady).
    c *= max(P.color.x, max(P.color.y, P.color.z));
    // Limb brightening (anti-physical): the rim burns.
    float rim = pow(1.0 - mu, 4.0);
    c += fireHue(P.color) * mix(float3(1.0, 0.6, 0.35), float3(0.7, 0.8, 1.0), saturate((P.color.z - P.color.x) * 4.0)) * rim * 0.9;
    // Flares are explosive.
    if (P.flare > 0.0) {
        float d = acos(clamp(dot(p, P.flarePos), -1.0, 1.0));
        c += float3(1.0, 0.9, 0.75) * P.flare * 8.0 * exp(-d * d / 0.004);
    }
    // Loops in front of the disc: glowing, not dark.
    c = mix(c, c * 0.5, absorb * 0.4);
    c += fireHue(P.color) * float3(1.0, 0.5, 0.2) * glow * 1.5;
    return c;
}

// Everything outside the limb: a burning chromosphere, a flame corona of
// moving rays, and the loops. `q` is the screen-plane offset (star radii).
inline float3 cinematicHalo(float2 q, float rimR, constant StarParams &P, float glow) {
    float h = max(rimR - 1.0, 0.0);
    float ang = atan2(q.y, q.x);
    float t = P.time;
    float3 hue = fireHue(P.color);
    float hotStar = saturate((P.color.z - P.color.x) * 4.0);
    float3 flame = hue * mix(float3(1.0, 0.55, 0.3), float3(0.6, 0.75, 1.0), hotStar);
    float3 c = float3(0);
    // Burning edge: a thick, turbulent fire rim.
    float edgeNoise = fbm(float3(ang * 5.0, t * 0.6, P.seed));
    float edge = exp(-h / (0.015 + 0.035 * edgeNoise));
    c += mix(flame, hue, 0.5) * edge * 1.2;
    // Flames: rays licking outward, sheared and flickering.
    float2 fp = float2(ang * 9.0, log(1.0 + h) * 6.0 - t * 0.9);
    float rays = ridged(float3(fp.x, fp.y, t * 0.15 + P.seed));
    float tongues = pow(saturate(rays * 1.15), 4.0);
    float fall = exp(-h / (0.06 + 0.12 * P.activity));
    c += flame * tongues * fall * 1.1;
    // Large slow coronal rays plus a faint wide glow.
    float big = 0.5 + 0.5 * snoise(float3(ang * 3.0, t * 0.08, P.seed + 4.0));
    c += flame * pow(1.0 + h, -6.0) * (0.1 + 0.35 * big * big) * 0.5;
    c += hue * pow(1.0 + h, -3.0) * 0.015;
    // Loops: bright plasma arcs (orange, or blue-white on hot stars).
    c += mix(float3(1.0, 0.4, 0.12), float3(0.55, 0.7, 1.0), hotStar) * glow * 2.2;
    c *= max(P.color.x, max(P.color.y, P.color.z));
    return c;
}
