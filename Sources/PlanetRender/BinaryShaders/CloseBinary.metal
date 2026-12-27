#include <metal_stdlib>
using namespace metal;

// Close binary (#113): both stars are surfaces of the Roche potential,
// ray-marched directly. Frame: separation 1, primary at the origin,
// secondary at +x, orbit in the x–y plane. Gravity darkening (T⁴ ∝ g),
// limb darkening and granulation-free blackbody colour; a ballistic stream
// from L1 and an optional disk round the gainer. Linear HDR out.

struct CBParams {
    float4x4 invViewProj;
    float3 camPos;          // co-rotating frame
    float q;                // mass ratio M2/M1
    float omega1;           // surface potentials
    float omega2;
    float l1;               // x of L1
    float xMin;             // x of L3, L2 (bounds)
    float xMax;
    float g1;               // polar gravity of each star (darkening reference)
    float g2;
    float exposure;
    float3 color1;          // blackbody hue × relative surface brightness
    float time;
    float3 color2;
    float diskOuter;        // 0 = no disk
    float diskInner;
    int streamCount;
    float streamWidth;
    float crossRadius2;     // squared bound on distance from the x axis (#123)
    float orbitAngle;       // co-rotating → inertial: rotate by +angle about z
    float3 hotSpot;         // stream impact on the disk rim (w unused)
    float stepScale;        // ray-march density (#132)
    float4 streamBox;       // xy bounds of the stream incl. its glow (#147)
};

struct CBStreamPoint { float4 p; };   // xyz, w = 0 at L1 … 1 at the end
struct CBOut { float4 position [[position]]; float2 ndc; };

vertex CBOut cbVertex(uint vid [[vertex_id]]) {
    float2 p = float2((vid << 1) & 2, vid & 2) * 2.0 - 1.0;
    CBOut o; o.position = float4(p, 0, 1); o.ndc = p;
    return o;
}

inline float cbPotential(float3 p, float q) {
    float r1 = max(length(p), 1e-5), r2 = max(length(p - float3(1, 0, 0)), 1e-5);
    return 1.0 / r1 + q * (1.0 / r2 - p.x) + 0.5 * (1.0 + q) * (p.x * p.x + p.y * p.y);
}

inline float3 cbGradient(float3 p, float q) {
    float3 d2 = p - float3(1, 0, 0);
    float r1 = max(length(p), 1e-5), r2 = max(length(d2), 1e-5);
    float3 g = -p / (r1 * r1 * r1) - q * d2 / (r2 * r2 * r2);
    g.x += -q + (1.0 + q) * p.x;
    g.y += (1.0 + q) * p.y;
    return g;
}

// Signed "inside" measure: > 0 inside a star.
inline float cbInside(float3 p, constant CBParams &P) {
    if (p.x < P.xMin || p.x > P.xMax || p.y * p.y + p.z * p.z > P.crossRadius2) return -1.0;
    return cbPotential(p, P.q) - (p.x < P.l1 ? P.omega1 : P.omega2);
}

inline float cbHash(float3 p) {
    p = fract(p * 0.1031); p += dot(p, p.yzx + 33.33);
    return fract((p.x + p.y) * p.z);
}

inline float3 cbStarfield(float3 d, float time) {
    d = normalize(d);
    float3 col = float3(0.010, 0.012, 0.020);
    float h = cbHash(floor(d * 420.0));
    if (h > 0.992) col += float3(0.9, 0.92, 1.0) * pow((h - 0.992) / 0.008, 3.0) * 2.0;
    return col;
}

inline float3 cbStream(float3 p, constant CBStreamPoint *S, int n, float width) {
    float best = 1e30, along = 0.0;
    for (int i = 0; i < n - 1; i++) {
        float3 a = S[i].p.xyz, b = S[i + 1].p.xyz, ab = b - a;
        float h = saturate(dot(p - a, ab) / max(dot(ab, ab), 1e-9));
        float d2 = length_squared(p - a - ab * h);
        if (d2 < best) { best = d2; along = mix(S[i].p.w, S[i + 1].p.w, h); }
    }
    float w = width * (1.0 + 1.2 * along);
    return mix(float3(1.0, 0.6, 0.35), float3(0.85, 0.9, 1.0), along) * exp(-best / (w * w)) * (0.6 + 1.4 * along);
}

// Ray interval inside an axis-aligned box; empty (x > y) on a miss.
inline float2 cbBox(float3 ro, float3 rd, float3 lo, float3 hi) {
    float3 inv = 1.0 / rd;
    float3 a = (lo - ro) * inv, b = (hi - ro) * inv;
    float3 mn = min(a, b), mx = max(a, b);
    float t0 = max(max(mn.x, mn.y), mn.z), t1 = min(min(mx.x, mx.y), mx.z);
    return t0 <= t1 ? float2(t0, t1) : float2(1e30, -1e30);
}

fragment float4 cbFragment(CBOut in [[stage_in]], constant CBParams &P [[buffer(0)]],
                           constant CBStreamPoint *stream [[buffer(1)]]) {
    float4 w = P.invViewProj * float4(in.ndc, 0.5, 1.0);
    float3 rd = normalize(w.xyz / w.w - P.camPos);
    float3 ro = P.camPos;
    // Bounding sphere round the system.
    float3 c = float3((P.xMin + P.xMax) * 0.5, 0, 0);
    float rad = max(P.xMax - P.xMin, 2.0 * P.diskOuter + 1.0) * 0.6;
    float3 oc = ro - c;
    float b = dot(oc, rd), disc = b * b - (dot(oc, oc) - rad * rad);
    float3 acc = float3(0);
    float trans = 1.0;
    if (disc > 0.0) {
        float t = max(-b - sqrt(disc), 0.0), tEnd = -b + sqrt(disc);
        // March only where something can be (#147): the union of the boxes
        // round the stars, the disk rim and the stream. Rays that miss
        // the stars no longer walk the whole bounding sphere.
        float cr = sqrt(P.crossRadius2);
        float2 span = cbBox(ro, rd, float3(P.xMin, -cr, -cr), float3(P.xMax, cr, cr));
        if (P.diskOuter > 0.0) {
            float rimH = 0.03 + 0.25 * P.streamWidth, R = P.diskOuter * 1.3;
            float2 d = cbBox(ro, rd, float3(-R, -R, -3.5 * rimH), float3(R, R, 3.5 * rimH));
            span = float2(min(span.x, d.x), max(span.y, d.y));
        }
        if (P.streamCount > 1) {
            float sm = P.streamWidth * 8.5;
            float2 d = cbBox(ro, rd, float3(P.streamBox.xy - sm, -min(sm, 0.15)), float3(P.streamBox.zw + sm, min(sm, 0.15)));
            span = float2(min(span.x, d.x), max(span.y, d.y));
        }
        t = max(t, span.x); tEnd = min(tEnd, span.y);
        float scale = clamp(P.stepScale, 0.25, 2.0);
        float dt = rad / (220.0 * scale);
        int maxSteps = int(480.0 * scale);
        float prevS = cbInside(ro + rd * t, P);
        for (int i = 0; i < maxSteps && t < tEnd && trans > 0.01; i++) {
            float3 p = ro + rd * t;
            // Only near the stream: its glow and the hot spot are negligible
            // beyond 8.5 stream widths, so skip the segment search there (#147).
            float sm = P.streamWidth * 8.5;
            if (P.streamCount > 1 && abs(p.z) < min(sm, 0.15)
                && all(p.xy > P.streamBox.xy - sm) && all(p.xy < P.streamBox.zw + sm)) {
                acc += trans * cbStream(p, stream, P.streamCount, P.streamWidth) * dt * 6.0;
                // Hot spot where the stream strikes the disk rim (#123).
                if (P.diskOuter > 0.0) {
                    float hs = length_squared(p - P.hotSpot);
                    float hw = P.streamWidth * 2.5;
                    acc += trans * float3(1.0, 0.92, 0.8) * exp(-hs / (hw * hw)) * dt * 30.0;
                }
            }
            // Thick disk rim: a glowing torus so the stream visibly meets it.
            if (P.diskOuter > 0.0) {
                float rr = length(p.xy);
                float rimH = 0.03 + 0.25 * P.streamWidth;
                float dr = (rr - P.diskOuter * 0.93) / (P.diskOuter * 0.1);
                float rim = exp(-dr * dr - (p.z * p.z) / (rimH * rimH));
                acc += trans * float3(1.0, 0.8, 0.6) * rim * dt * 4.0;
                trans *= exp(-rim * dt * 6.0);
            }
            float tn = t + dt;
            float3 pn = ro + rd * tn;
            // Disk round the primary in the orbit plane (z = 0).
            if (P.diskOuter > 0.0 && p.z * pn.z < 0.0) {
                float f = p.z / (p.z - pn.z);
                float3 h = mix(p, pn, f);
                float r = length(h.xy);
                if (r > P.diskInner && r < P.diskOuter) {
                    float x = r / P.diskInner;
                    float temp = pow(x, -0.75);
                    float edge = smoothstep(P.diskOuter, P.diskOuter * 0.8, r);
                    float ang = atan2(h.y, h.x);
                    float lanes = 0.8 + 0.2 * sin(ang * 5.0 + 9.0 * log(x) - P.time * 2.0 / (x * sqrt(x)));
                    float3 col = mix(float3(1.0, 0.75, 0.5), float3(0.8, 0.88, 1.0), saturate(temp));
                    acc += trans * col * temp * lanes * edge * 2.0;
                    trans *= 1.0 - 0.85 * edge;
                }
            }
            float s = cbInside(pn, P);
            if (s > 0.0 && prevS <= 0.0) {
                float a = t, bb = tn;
                for (int k = 0; k < 10; k++) {
                    float m = (a + bb) * 0.5;
                    if (cbInside(ro + rd * m, P) > 0.0) bb = m; else a = m;
                }
                float3 hp = ro + rd * bb;
                float3 grad = cbGradient(hp, P.q);
                float g = length(grad);
                float3 n = -grad / max(g, 1e-6);
                float mu = saturate(dot(n, -rd));
                bool primary = hp.x < P.l1;
                float rel = g / (primary ? P.g1 : P.g2);
                // Gravity darkening: flux ∝ g, colour cools as T ∝ g^¼.
                float3 base = primary ? P.color1 : P.color2;
                float3 tint = pow(float3(max(rel, 0.02)), float3(-0.15, 0.0, 0.2));
                float3 col = base * rel * tint * (1.0 - 0.6 * (1.0 - mu));
                acc += trans * col;
                trans = 0.0;
                break;
            }
            prevS = s;
            t = tn;
        }
    }
    // The sky stays fixed: look the star field up in the inertial frame.
    float ca = cos(P.orbitAngle), sa = sin(P.orbitAngle);
    float3 rdI = float3(ca * rd.x - sa * rd.y, sa * rd.x + ca * rd.y, rd.z);
    acc += trans * cbStarfield(rdI, P.time);
    return float4(acc * P.exposure, 1.0);
}
