// Shared types and hash-based 3D noise. All detail is procedural and seeded,
// so any level of detail can be evaluated on demand without textures.
#include <metal_stdlib>
using namespace metal;

struct PlanetParams {
    float4x4 viewProj;
    float3 cameraRel;      // camera position relative to planet centre, in planet radii
    float radiusKm;
    float3 sunDir;
    float waterLevel;      // in normalised height units
    float3 sunColor;
    float mountainScale;
    float3 rockColor;
    float vegetation;
    float3 vegColor;
    float craterDensity;
    float3 oceanColor;
    float cloudCoverage;
    float3 atmoColor;
    float atmoDensity;
    float3 bandA;
    float iceCoverage;
    float3 bandB;
    float time;
    float3 seedOffset;
    int kind;              // 0 solid, 1 gas giant, 2 ice giant
    float4x4 planetRot;    // axial tilt and spin
    int plateCount;
    float ringInner;
    float ringOuter;
    int hasRings;
    int fieldN;            // global field cells per face edge, 0 = none
    int giantClass;        // 0..6 = Q..W for giants, -1 otherwise
    float population;      // settled share 0...1
    float techLevel;       // 0 fire, 1 electric
    int proto;             // 0 settled body, 1 solid protoplanet (F:N), 2 gas protoplanet (F:O)
    float3 cloudColor;     // cloud albedo tint
    float haze;            // diffuse haze layer 0...1
    float volcanism;       // Io-like volcanism 0...1
    float aurora;          // polar aurora strength 0...1
    int surfaceStyle;      // 0 default, 1 dry desert world, 2 ice shell
    float pad0;
};

// Integer hash (PCG-like), stable across GPUs.
inline uint hash3(int3 p) {
    uint h = uint(p.x) * 0x8da6b343u ^ uint(p.y) * 0xd8163841u ^ uint(p.z) * 0xcb1ab31fu;
    h ^= h >> 16; h *= 0x7feb352du; h ^= h >> 15; h *= 0x846ca68bu; h ^= h >> 16;
    return h;
}

inline float3 hashVec(int3 p) {
    uint h = hash3(p);
    return float3(float(h & 1023u), float((h >> 10) & 1023u), float((h >> 20) & 1023u)) / 511.5 - 1.0;
}

// Gradient noise in [-1, 1].
inline float gnoise(float3 p) {
    int3 i = int3(floor(p));
    float3 f = fract(p);
    float3 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
    float n000 = dot(hashVec(i + int3(0,0,0)), f - float3(0,0,0));
    float n100 = dot(hashVec(i + int3(1,0,0)), f - float3(1,0,0));
    float n010 = dot(hashVec(i + int3(0,1,0)), f - float3(0,1,0));
    float n110 = dot(hashVec(i + int3(1,1,0)), f - float3(1,1,0));
    float n001 = dot(hashVec(i + int3(0,0,1)), f - float3(0,0,1));
    float n101 = dot(hashVec(i + int3(1,0,1)), f - float3(1,0,1));
    float n011 = dot(hashVec(i + int3(0,1,1)), f - float3(0,1,1));
    float n111 = dot(hashVec(i + int3(1,1,1)), f - float3(1,1,1));
    float x00 = mix(n000, n100, u.x), x10 = mix(n010, n110, u.x);
    float x01 = mix(n001, n101, u.x), x11 = mix(n011, n111, u.x);
    return mix(mix(x00, x10, u.y), mix(x01, x11, u.y), u.z) * 1.6;
}

inline float fbm(float3 p, int octaves) {
    float sum = 0, amp = 0.5;
    for (int i = 0; i < octaves; i++) { sum += amp * gnoise(p); p = p * 2.03 + 17.1; amp *= 0.5; }
    return sum;
}

// Ridged multifractal: sharp crests, erosion-like valleys between them.
inline float ridged(float3 p, int octaves) {
    float sum = 0, amp = 0.5, weight = 1;
    for (int i = 0; i < octaves; i++) {
        float n = 1.0 - abs(gnoise(p));
        n *= n * weight;
        weight = clamp(n * 2.0, 0.0, 1.0);
        sum += n * amp;
        p = p * 2.1 + 31.7; amp *= 0.5;
    }
    return sum;
}
