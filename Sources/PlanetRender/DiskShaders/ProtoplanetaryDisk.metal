#include <metal_stdlib>
using namespace metal;

// Protoplanetary disks (#114): a flared dust disk ray-marched as a density
// field. Units: outer radius = 1, star at the origin, disk in the x–z
// plane (y = rotation axis). Light: scattered starlight from the upper
// layers (where the starlight grazes the flared surface), dark midplane,
// gaps from a radial density profile. Jets: two thin cones along ±y.

#define PPD_MAX_GAPS 8

struct PPDParams {
    float4x4 invViewProj;
    float3 camPos;
    float inner;                // inner radius (outer = 1)
    float3 dustColor;
    float aspect;               // H/R at the outer edge
    float3 starColor;
    float flaring;
    float4 gaps[PPD_MAX_GAPS];  // radius, half-width, depth, unused
    int gapCount;
    float jets;
    float time;
    float flicker;              // brightness factor now
    float exposure;
    float starSize;
    float seed;
    int steps;
};

struct PPDOut { float4 position [[position]]; float2 ndc; };

vertex PPDOut ppdVertex(uint vid [[vertex_id]]) {
    float2 p = float2((vid << 1) & 2, vid & 2) * 2.0 - 1.0;
    PPDOut o; o.position = float4(p, 0, 1); o.ndc = p;
    return o;
}

inline float pHash(float3 p) {
    p = fract(p * 0.1031); p += dot(p, p.yzx + 33.33);
    return fract((p.x + p.y) * p.z);
}

inline float pNoise(float3 x) {
    float3 i = floor(x), f = fract(x);
    f = f * f * (3.0 - 2.0 * f);
    return mix(mix(mix(pHash(i), pHash(i + float3(1, 0, 0)), f.x), mix(pHash(i + float3(0, 1, 0)), pHash(i + float3(1, 1, 0)), f.x), f.y),
               mix(mix(pHash(i + float3(0, 0, 1)), pHash(i + float3(1, 0, 1)), f.x), mix(pHash(i + float3(0, 1, 1)), pHash(i + float3(1, 1, 1)), f.x), f.y), f.z);
}

inline float ppdHeight(float r, constant PPDParams &P) {
    return P.aspect * pow(max(r, 1e-3), 1.0 + P.flaring);
}

inline float ppdSurface(float r, constant PPDParams &P) {
    if (r < P.inner) return 0.0;
    float s = P.inner / r * min(1.0, (r - P.inner) / P.inner + 0.2);
    if (r > 1.0) s *= exp(-pow((r - 1.0) / 0.1, 2.0));
    for (int i = 0; i < P.gapCount; i++) {
        float x = (r - P.gaps[i].x) / P.gaps[i].y;
        s *= 1.0 - P.gaps[i].z * exp(-x * x * 2.0);
    }
    return s;
}

inline float ppdDensity(float3 p, constant PPDParams &P) {
    float r = length(p.xz);
    float h = ppdHeight(r, P);
    float z = p.y / h;
    float s = ppdSurface(r, P);
    // Mild azimuthal clumping and spiral hints.
    float ang = atan2(p.z, p.x);
    float n = 0.85 + 0.3 * pNoise(float3(r * 30.0, ang * 3.0 - r * 6.0, P.seed));
    return s / h * exp(-0.5 * z * z) * n;
}

fragment float4 ppdFragment(PPDOut in [[stage_in]], constant PPDParams &P [[buffer(0)]]) {
    float4 w = P.invViewProj * float4(in.ndc, 0.5, 1.0);
    float3 rd = normalize(w.xyz / w.w - P.camPos);
    float3 ro = P.camPos;
    float3 acc = float3(0);
    float trans = 1.0;
    // Bounding slab: |y| < 3 H(1.3) and r < 1.3.
    float hMax = 3.0 * ppdHeight(1.3, P);
    float b = dot(ro, rd), disc = b * b - (dot(ro, ro) - 1.7);
    if (disc > 0.0) {
        float t0 = max(-b - sqrt(disc), 0.0), t1 = -b + sqrt(disc);
        if (abs(rd.y) > 1e-4) {
            float ta = (-hMax - ro.y) / rd.y, tb = (hMax - ro.y) / rd.y;
            t0 = max(t0, min(ta, tb)); t1 = min(t1, max(ta, tb));
        }
        int n = clamp(P.steps, 32, 400);
        float dt = (t1 - t0) / float(n);
        float t = t0 + dt * pHash(float3(in.ndc * 777.0, 1.0));
        for (int i = 0; i < n && t < t1 && trans > 0.01; i++, t += dt) {
            float3 p = ro + rd * t;
            // Same values as ppdDensity, computed once per step (#141). The
            // clumping noise is at most 1.15, so samples whose bound is below
            // the cut are skipped before the noise, with identical results.
            float r = length(p.xz);
            float sr = ppdSurface(r, P);
            if (sr <= 0.0) continue;
            float h = ppdHeight(r, P);
            float zz = abs(p.y) / h;
            float vert = exp(-0.5 * zz * zz);
            float base = sr / h * vert * 5.0;
            if (base * 1.15 < 1e-4) continue;
            float ang = atan2(p.z, p.x);
            float d = base * (0.85 + 0.3 * pNoise(float3(r * 30.0, ang * 3.0 - r * 6.0, P.seed)));
            if (d < 1e-4) continue;
            // Starlight reaches the gas above ~2 H along a grazing ray;
            // optical depth from the star ∝ surface density × exp(−z²/2).
            float tauStar = sr * 6.0 * vert / max(r, 0.05);
            // Shown with the r² scaling of scattered-light images, so rings far
            // out stay visible next to the bright inner disk.
            float lit = exp(-tauStar * 0.6) * P.flicker / (r * 2.0 + 0.1);
            // Forward-scattering phase (dust): brighter towards the star.
            float3 toStar = normalize(-p);
            float g = 0.55, mu = dot(-rd, -toStar);
            float phase = (1.0 - g * g) / pow(1.0 + g * g - 2.0 * g * mu, 1.5) * 0.25;
            float3 emit = P.dustColor * P.starColor * lit * phase;
            // Thermal glow of the warm inner disk.
            emit += float3(1.0, 0.35, 0.1) * exp(-r / 0.04) * 0.15;
            float a = 1.0 - exp(-d * dt);
            acc += trans * emit * a * 3.0;
            trans *= 1.0 - a;
        }
    }
    // Star: a small bright point, hidden when the disk is in front.
    float along = dot(-ro, rd);
    if (along > 0.0) {
        float miss = length(-ro - rd * along) / along;
        float core = exp(-pow(miss / (P.starSize * 0.006), 2.0)) * 25.0 + exp(-miss / (P.starSize * 0.03)) * 0.25;
        acc += trans * P.starColor * core * P.flicker;
    }
    // Jets: narrow cones along ±y with knots moving outwards.
    if (P.jets > 0.5) {
        for (int s = -1; s <= 1; s += 2) {
            float3 axis = float3(0, float(s), 0);
            float tj = max(dot(-ro, rd) , 0.0);
            // Sample a few points along the view ray near the axis.
            for (int k = 0; k < 24; k++) {
                float3 p = ro + rd * (tj + (float(k) - 12.0) * 0.06);
                float y = dot(p, axis);
                if (y < 0.03 || y > 1.2) continue;
                float rad = length(p - axis * y);
                float width = 0.008 + 0.03 * y;
                float knots = 0.6 + 0.4 * sin(y * 30.0 - P.time * 2.0);
                acc += float3(1.0, 0.35, 0.45) * exp(-pow(rad / width, 2.0)) * knots * exp(-y * 2.0) * 0.05;
            }
        }
    }
    float3 sky = float3(0.004, 0.005, 0.009);
    float hs = pHash(floor(rd * 500.0));
    if (hs > 0.994) sky += float3(0.9) * pow((hs - 0.994) / 0.006, 3.0);
    acc += trans * sky;
    return float4(acc * P.exposure, 1.0);
}
