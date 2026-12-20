#include <metal_stdlib>
using namespace metal;

// Stellar-mass black hole: null geodesics of the Schwarzschild metric
// integrated per pixel (exact photon sphere and shadow), a Novikov–Thorne thin
// accretion disk with gravitational and Doppler shift, an optional companion
// star hit along the bent ray (so it is lensed too), and a Roche-lobe /
// mass-transfer stream. Output is linear HDR; PostProcessor tone maps once (#24).

struct BHParams {
    float4x4 invViewProj;
    float3 camPos;
    float Rs;               // Schwarzschild radius in scene units
    float diskInnerRs;      // inner edge in Rs (ISCO ≈ 3 for a = 0)
    float diskOuterRs;
    float3 diskNormal;
    float showDisk;         // 0 or 1
    float exposure;
    float time;
    float spin;
    float showCompanion;
    float companionRadiusRs;
    float companionLuma;
    float companionRoche;
    float companionStream;
    float padAlign0;
    float padAlign1;
    float3 companionPos;
    float padPos;
    float3 companionColor;
    float padCol;
    float3 companionToBH;
    float padBH;
    float3x3 bgRotation;    // world → background frame
    int maxSteps;
    int bgMode;             // 0 procedural, 1 cube map, 2 equirect
    float bgIntensity;
    float padTail;
};

struct BHOut { float4 position [[position]]; float2 ndc; };

vertex BHOut bhVertex(uint vid [[vertex_id]]) {
    float2 p = float2((vid << 1) & 2, vid & 2) * 2.0 - 1.0;
    BHOut o;
    o.position = float4(p, 0, 1);
    o.ndc = p;
    return o;
}

inline float hash31(float3 p) {
    p = fract(p * 0.1031);
    p += dot(p, p.yzx + 33.33);
    return fract((p.x + p.y) * p.z);
}

inline float3 sampleStarfield(float3 dir, float time) {
    float3 d = normalize(dir);
    float band = exp(-8.0 * d.y * d.y) * 0.15;
    float3 col = float3(0.012, 0.014, 0.022) + band * float3(0.25, 0.22, 0.35);
    float3 cell = floor(d * 420.0);
    float h = hash31(cell);
    if (h > 0.992) {
        float bri = pow((h - 0.992) / 0.008, 3.0);
        float tw = 0.7 + 0.3 * sin(time * 1.7 + h * 80.0);
        col += float3(0.9, 0.92, 1.0) * bri * tw * 2.5;
    }
    return col;
}

// Sky radiance along an escaped ray: the host's sky texture (#42) rotated
// into its frame, or the procedural star field when there is none.
// Equirect layout: u = 0.5 + atan2(z, x) / 2π (longitude), v = 0.5 − asin(y) / π.
inline float3 skyRadiance(float3 dir, constant BHParams &P,
                          texturecube<float> cube, texture2d<float> equirect) {
    if (P.bgMode == 0) return sampleStarfield(dir, P.time);
    constexpr sampler s(filter::linear, mip_filter::linear, address::repeat);
    float3 d = normalize(P.bgRotation * dir);
    if (P.bgMode == 1) return cube.sample(s, d).rgb * P.bgIntensity;
    float2 uv = float2(0.5 + atan2(d.z, d.x) / (2.0 * M_PI_F), 0.5 - asin(clamp(d.y, -1.0, 1.0)) / M_PI_F);
    return equirect.sample(s, uv).rgb * P.bgIntensity;
}

// Blackbody hue only (Tanner Helland fit, as StarColor in Swift): brightest channel 1.
inline float3 blackbodyHue(float k) {
    float t = clamp(k, 1000.0, 40000.0) / 100.0;
    float r, g, b;
    if (t <= 66.0) { r = 255.0; g = 99.47 * log(t) - 161.12; }
    else { r = 329.7 * pow(t - 60.0, -0.1332); g = 288.12 * pow(t - 60.0, -0.0755); }
    if (t >= 66.0) b = 255.0; else if (t <= 19.0) b = 0.0; else b = 138.52 * log(t - 10.0) - 305.04;
    float3 c = clamp(float3(r, g, b), 0.0, 255.0) / 255.0;
    return c / max(max(c.r, max(c.g, c.b)), 1e-3);
}

// Thin-disk emission at a crossing point. Temperature follows Novikov–Thorne
// (Schwarzschild, zero torque at ISCO): T ∝ r^-3/4 (1 − √(r_in/r))^1/4, peak
// ≈ 1.36 r_in. Observed light is shifted by g = √(1 − 1.5 Rs/r) / (1 − β·n̂),
// where β is the Keplerian orbital velocity (v/c = √(Rs / 2r)) and n̂ points to
// the observer: colour temperature × g, bolometric intensity × g⁴. The
// approaching side brightens and turns blue, the receding side dims and reddens.
inline float3 diskRadiance(float3 p, float3 dir, float3 diskN, float3 diskT, float3 diskB,
                           float r, float Rs, float inner, float outer, float time) {
    if (r <= inner || r > outer) return float3(0);
    float x = r / inner;
    // Profile normalised to 1 at its maximum (x ≈ 1.36).
    float prof = pow(x, -0.75) * pow(max(1.0 - rsqrt(x), 0.0), 0.25) / 0.488;
    float tEmit = 9000.0 * prof;                       // peak colour temperature (display choice)
    float3 radial = (p - diskN * dot(p, diskN)) / r;
    float3 vdir = normalize(cross(diskN, radial));
    float beta = sqrt(Rs / (2.0 * r));
    float g = sqrt(max(1.0 - 1.5 * Rs / r, 0.02)) / max(1.0 - beta * dot(vdir, -dir), 0.05);
    // Orbiting turbulence: streaks advected at the local Keplerian angular
    // velocity, in Rs units so the speed does not depend on the scene scale.
    float ang = atan2(dot(p, diskB), dot(p, diskT));
    float omega = beta / (r / Rs);
    float lanes = 0.78 + 0.22 * sin(ang * 3.0 - omega * time * 4.0 + 6.0 * log(x))
                       * sin(ang * 7.0 + 11.0 * log(x) - omega * time * 4.0);
    float edge = smoothstep(outer, outer * 0.75, r);   // soft outer edge
    float I = pow(prof, 4.0) * pow(g, 4.0) * lanes * edge;
    return blackbodyHue(tEmit * g) * I * 2.2;
}

// Companion in frame: z toward the black hole (origin), x/y equatorial.
inline float companionSDF(float3 p, float3 center, float3 toBH, float R, float roche) {
    float3 axis = normalize(toBH);
    float3 ref = abs(axis.y) < 0.9 ? float3(0, 1, 0) : float3(1, 0, 0);
    float3 u = normalize(cross(ref, axis));
    float3 v = cross(axis, u);
    float3 q = p - center;
    float x = dot(q, u), y = dot(q, v), z = dot(q, axis);
    if (roche < 0.5) {
        return length(q) - R;
    }
    // Teardrop Roche lobe: extended away from BH, pinched toward L1.
    float rz = R * (1.05 + 0.35 * smoothstep(-R, R, z));
    float rxy = R * (0.72 - 0.22 * smoothstep(-R * 1.2, 0.0, z));
    float2 e = float2(x / rxy, y / rxy);
    float ez = z / rz;
    return length(float3(e.x, e.y, ez)) - 1.0;
}

inline bool rayCompanionHit(float3 ro, float3 rd, float3 center, float3 toBH, float R, float roche,
                            float tMax, thread float &tHit, thread float3 &nHit) {
    // Segment test: outside at the start, inside at the end, then bisect.
    if (companionSDF(ro, center, toBH, R, roche) < 0.0) return false;
    if (companionSDF(ro + rd * tMax, center, toBH, R, roche) > 0.0) return false;
    float t0 = 0.0, t1 = tMax;
    for (int i = 0; i < 14; i++) {
        float tm = (t0 + t1) * 0.5;
        if (companionSDF(ro + rd * tm, center, toBH, R, roche) > 0.0) { t0 = tm; } else { t1 = tm; }
    }
    tHit = t1;
    float3 p = ro + rd * t1;
    float e = 1e-3 * R;
    nHit = normalize(float3(
        companionSDF(p + float3(e, 0, 0), center, toBH, R, roche) - companionSDF(p - float3(e, 0, 0), center, toBH, R, roche),
        companionSDF(p + float3(0, e, 0), center, toBH, R, roche) - companionSDF(p - float3(0, e, 0), center, toBH, R, roche),
        companionSDF(p + float3(0, 0, e), center, toBH, R, roche) - companionSDF(p - float3(0, 0, e), center, toBH, R, roche)));
    return true;
}

inline float3 shadeCompanion(float3 n, float3 toBH, float3 col, float luma) {
    float limb = pow(saturate(-dot(normalize(n), normalize(toBH)) * 0.5 + 0.55), 0.55);
    float irr = 0.45 * saturate(dot(n, normalize(toBH)));
    return col * luma * (limb + irr) * 5.5;
}

inline float3 massTransferStream(float3 p, float3 compC, float3 toBH, float R, float Rs,
                                 float3 diskN, float streamOn) {
    if (streamOn < 0.5) return float3(0);
    float3 axis = normalize(toBH);
    float3 p0 = compC + axis * R * 0.95;
    float3 p1 = axis * (length(compC) * 0.35);
    float3 p2 = diskN * dot(p1, diskN) * 0.2;
    float t = saturate(dot(p - p0, axis) / max(dot(compC, -axis), 1e-4));
    float3 curve = mix(p0, p1, t) + p2 * sin(t * 3.14159);
    float d = length(p - curve);
    float tube = exp(-(d * d) / (0.08 * R * Rs));
    float hot = exp(-t * 2.2);
    return float3(1.0, 0.55, 0.2) * tube * hot * 2.2;
}

fragment float4 bhFragment(BHOut in [[stage_in]], constant BHParams &P [[buffer(0)]],
                           texturecube<float> skyCube [[texture(0)]],
                           texture2d<float> skyEquirect [[texture(1)]]) {
    float4 w = P.invViewProj * float4(in.ndc, 0.5, 1.0);
    // Direction from the camera through the pixel (the unprojected point is
    // a world position, not a direction).
    float3 rd0 = normalize(w.xyz / w.w - P.camPos);
    float3 ro = P.camPos;
    float Rs = max(P.Rs, 1e-6);
    float inner = P.diskInnerRs * Rs;
    float outer = P.diskOuterRs * Rs;
    float3 diskN = normalize(P.diskNormal);
    float3 ref = abs(diskN.y) < 0.9 ? float3(0, 1, 0) : float3(1, 0, 0);
    float3 diskT = normalize(cross(ref, diskN));
    float3 diskB = cross(diskN, diskT);

    float compR = P.companionRadiusRs * Rs;
    float3 compC = P.companionPos;
    float3 compToBH = P.companionToBH;
    bool hasComp = P.showCompanion > 0.5 && compR > 1e-6;

    float3 pos = ro;
    float3 dir = rd0;
    float step = 0.08 * Rs;
    float marched = 0.0;
    // Front-to-back compositing: radiance gathered so far and the share of
    // light from further along the ray that still gets through.
    float3 acc = float3(0);
    float trans = 1.0;
    const float tMax = 800.0 * Rs;
    const int maxSteps = clamp(P.maxSteps, 16, 400);
    // Bounding sphere of the companion (the Roche teardrop stays inside 1.6 R).
    float compBound = compR * 1.6;
    // Null geodesics in Schwarzschild can be integrated in flat 3D space with
    // x'' = −(3/2)·Rs·h²·x / r⁵, where h = |x × x'| is conserved. This is
    // exact (not a weak-field fit): it reproduces the photon sphere at 1.5 Rs,
    // the shadow at b = (3√3/2)·Rs ≈ 2.6 Rs and the 2·Rs/b far-field bend.
    float h2 = length_squared(cross(pos, dir));
    // Optical depth of one disk crossing (thin but optically thick disk).
    const float diskOpacity = 0.92;

    for (int i = 0; i < maxSteps && marched < tMax && trans > 0.003; i++) {
        float r = length(pos);
        if (r < Rs) {
            // Captured by the horizon: nothing more along this ray.
            return float4(acc * P.exposure, 1.0);
        }

        if (hasComp && P.companionStream > 0.5) {
            acc += trans * massTransferStream(pos, compC, compToBH, compR, Rs, diskN, P.companionStream) * step * 0.04;
        }

        // Leapfrog step of the geodesic (velocity Verlet).
        float3 a0 = -1.5 * Rs * h2 * pos / (r * r * r * r * r);
        float3 vHalf = dir + a0 * (0.5 * step);
        float3 next = pos + vHalf * step;
        float rN = length(next);
        float3 a1 = -1.5 * Rs * h2 * next / (rN * rN * rN * rN * rN);
        float3 dirN = vHalf + a1 * (0.5 * step);
        float3 seg = next - pos;
        float segLen = length(seg);
        float3 segDir = seg / max(segLen, 1e-6);

        float tHit = 0.0;
        float3 nHit = float3(0, 1, 0);
        if (hasComp && rayCompanionHit(pos, segDir, compC, compToBH, compR, P.companionRoche, segLen, tHit, nHit)) {
            acc += trans * shadeCompanion(nHit, compToBH, P.companionColor, P.companionLuma);
            return float4(acc * P.exposure, 1.0);
        }

        // Disk crossing: the segment changes side of the disk plane.
        float s0 = dot(pos, diskN), s1 = dot(next, diskN);
        if (P.showDisk > 0.5 && s0 * s1 < 0.0) {
            float f = s0 / (s0 - s1);
            float3 pH = mix(pos, next, f);
            float rp = length(pH - diskN * dot(pH, diskN));
            if (rp > inner && rp < outer) {
                float3 dcol = diskRadiance(pH, segDir, diskN, diskT, diskB, rp, Rs, inner, outer, P.time);
                acc += trans * dcol;
                trans *= 1.0 - diskOpacity * smoothstep(outer, outer * 0.8, rp);
            }
        }

        pos = next;
        dir = dirN;
        marched += segLen;
        // Fine steps near the hole, where the bending is strong; coarse far
        // out. Near the companion the step stops at its bounding sphere so
        // the surface test cannot jump over it.
        step = clamp(0.05 * rN * rN / (rN + 4.0 * Rs), 0.02 * Rs, 8.0 * Rs);
        if (hasComp) {
            float dc = length(pos - compC) - compBound;
            step = min(step, max(dc, 0.25 * compR));
        }
        if (rN > 300.0 * Rs && dot(dir, pos) > 0.0) break;
    }

    acc += trans * skyRadiance(normalize(dir), P, skyCube, skyEquirect);
    return float4(max(acc, 0.0) * P.exposure, 1.0);
}