// Surface view (#4): full-screen sky seen from inside the atmosphere,
// with physical scale heights (not the exaggerated orbital shell).
#include <metal_stdlib>
using namespace metal;

struct SkyUniforms {
    float4x4 invViewProj;
    float3 camRelCentre;   // planet centre minus camera, planet radii
    float hR;              // Rayleigh scale height, planet radii
    float3 betaR;          // Rayleigh scattering at the ground, per planet radius
    float hM;              // Mie scale height, planet radii
    float betaM;           // Mie scattering at the ground, per planet radius
    float top;             // atmosphere top radius
    float sunIntensity;
    float ozone;           // ozone absorption scale (planet radius in m × density); 0 = none
    float weight;          // blend against the orbital shell (1 = sky pass only)
    float transmit;        // 1: dim what is behind the sky by its transmittance
};

struct SkyOut { float4 position [[position]]; float2 ndc; };

vertex SkyOut skyVertex(uint vid [[vertex_id]]) {
    float2 p = float2((vid << 1) & 2, vid & 2) * 2.0 - 1.0;   // full-screen triangle
    SkyOut o;
    o.position = float4(p, 0, 1);                              // depth 0 = far (reversed-Z)
    o.ndc = p;
    return o;
}

inline float2 skySphere(float3 ro, float3 rd, float r) {
    float b = dot(ro, rd), c = dot(ro, ro) - r * r, d = b * b - c;
    if (d < 0) return float2(1, 0);
    float s = sqrt(d);
    return float2(-b - s, -b + s);
}

fragment float4 skyFragment(SkyOut in [[stage_in]],
                            constant PlanetParams &P [[buffer(1)]],
                            constant SkyUniforms &S [[buffer(2)]]) {
    float4 w = S.invViewProj * float4(in.ndc, 0.5, 1);
    float3 rd = normalize(w.xyz / w.w);
    float3 ro = -S.camRelCentre;                               // camera relative to planet centre
    float2 ta = skySphere(ro, rd, S.top);
    if (ta.y <= 0) return float4(0);
    float t0 = max(ta.x, 0.0), t1 = ta.y;
    float2 tg = skySphere(ro, rd, 1.0);
    if (tg.y > tg.x && tg.x > 0) t1 = min(t1, tg.x);
    float3 l = P.sunDir;
    float mu = dot(rd, l);
    float phaseR = 3.0 / (16.0 * M_PI_F) * (1 + mu * mu);
    float g = 0.76;
    float phaseM = 3.0 / (8.0 * M_PI_F) * ((1 - g * g) * (1 + mu * mu)) /
                   ((2 + g * g) * pow(1 + g * g - 2 * g * mu, 1.5));
    const int N = 24, M = 8;
    float3 sumR = 0, sumM = 0;
    float odR = 0, odM = 0;
    float prev = t0;
    for (int i = 0; i < N; i++) {
        // Quadratic spacing: dense samples near the eye, where the air is thick.
        float u = (float(i) + 0.5) / float(N);
        float t = t0 + (t1 - t0) * u * u;
        float dt = t - prev; prev = t;
        float3 x = ro + rd * t;
        float h = max(length(x) - 1.0, 0.0);
        float dR = exp(-h / S.hR) * dt, dM = exp(-h / S.hM) * dt;
        odR += dR; odM += dM;
        // Light ray towards the sun; no light where the planet blocks it.
        float2 tl = skySphere(x, l, S.top);
        float2 tgl = skySphere(x, l, 1.0);
        if (tgl.y > tgl.x && tgl.x > 0) continue;
        float sl = tl.y / float(M), lR = 0, lM = 0;
        for (int j = 0; j < M; j++) {
            float hl = max(length(x + l * sl * (float(j) + 0.5)) - 1.0, 0.0);
            lR += exp(-hl / S.hR) * sl; lM += exp(-hl / S.hM) * sl;
        }
        // Ozone absorbs orange light along the long twilight path, keeping the zenith blue.
        // Approximated with the Rayleigh profile instead of a 25 km layer.
        float3 betaO = float3(0.65, 1.88, 0.085) * 1e-6 * S.ozone * 6.0;
        float3 tau = S.betaR * (odR + lR) + S.betaM * 1.1 * (odM + lM) + betaO * (odR + lR);
        float3 tr = exp(-tau);
        sumR += tr * dR; sumM += tr * dM;
    }
    float3 col = (sumR * S.betaR * phaseR + sumM * S.betaM * phaseM) * P.sunColor * S.sunIntensity;
    // Premultiplied blend: dst · (1 − a) + sky. `a` is the mean opacity of the
    // air along the view ray, so stars and moons behind fade through haze
    // (grey approximation of the per-channel transmittance).
    float3 betaO = float3(0.65, 1.88, 0.085) * 1e-6 * S.ozone * 6.0;
    float3 trView = exp(-(S.betaR * odR + S.betaM * 1.1 * odM + betaO * odR));
    float a = S.transmit * S.weight * (1.0 - (trView.r + trView.g + trView.b) / 3.0);
    return float4(sceneOut(col) * S.weight, a);
}
