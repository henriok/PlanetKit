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
    float sunAngularRadius; // star disc seen from the planet, radians
    int stormCount;        // giant storms in buffer(5); 0 for solid bodies
    // Authored look (#94 step 2). Counts 0 keep the procedural defaults.
    float3 ringColor;      // ring particle colour
    float ringOpacity;     // 0...1 multiplier on ring density (1 = default)
    float4 ringGaps[4];    // xy = gap inner/outer, normalised 0...1 across the ring
    int ringGapCount;
    int bandPaletteCount;  // colours in bandPalette, equator to pole
    float bandTurbulence;  // < 0 keeps the class default
    float bandCountOverride; // <= 0 keeps the class default
    float4 bandPalette[6];
    int featureCount;      // authored surface features in buffer(7)
    float iceLatitude;     // > 0: authored ice cap edge, |sin(lat)|
    float4 highland;       // rgb highland colour, w = 1 when authored
    float weatherDays;     // weather clock in planet days (#62); 0 = static layout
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
// Longitude of a direction about +y. At the poles x = z = 0 and atan2(0, 0)
// is undefined under fast math (NaN on Apple GPUs), which turned pole
// vertices of giants into fp16-max pixels that bloom blew up (#34).
inline float safeLon(float z, float x) {
    return (abs(x) + abs(z) > 1e-12) ? atan2(z, x) : 0.0;
}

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

// Gradient noise in [-1, 1], with its analytic gradient in yzw: one lattice
// lookup instead of four for value plus finite differences.
inline float4 gnoiseD(float3 p) {
    int3 i = int3(floor(p));
    float3 f = fract(p);
    float3 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
    float3 du = 30.0 * f * f * (f * (f - 2.0) + 1.0);
    float3 g000 = hashVec(i + int3(0,0,0)), g100 = hashVec(i + int3(1,0,0));
    float3 g010 = hashVec(i + int3(0,1,0)), g110 = hashVec(i + int3(1,1,0));
    float3 g001 = hashVec(i + int3(0,0,1)), g101 = hashVec(i + int3(1,0,1));
    float3 g011 = hashVec(i + int3(0,1,1)), g111 = hashVec(i + int3(1,1,1));
    float n000 = dot(g000, f - float3(0,0,0)), n100 = dot(g100, f - float3(1,0,0));
    float n010 = dot(g010, f - float3(0,1,0)), n110 = dot(g110, f - float3(1,1,0));
    float n001 = dot(g001, f - float3(0,0,1)), n101 = dot(g101, f - float3(1,0,1));
    float n011 = dot(g011, f - float3(0,1,1)), n111 = dot(g111, f - float3(1,1,1));
    // Trilinear blend written as a polynomial in u, so its derivative is exact.
    float k0 = n000, k1 = n100 - n000, k2 = n010 - n000, k3 = n001 - n000;
    float k4 = n000 - n100 - n010 + n110, k5 = n000 - n010 - n001 + n011;
    float k6 = n000 - n100 - n001 + n101;
    float k7 = -n000 + n100 + n010 - n110 + n001 - n101 - n011 + n111;
    float3 g0 = g000, g1 = g100 - g000, g2 = g010 - g000, g3 = g001 - g000;
    float3 g4 = g000 - g100 - g010 + g110, g5 = g000 - g010 - g001 + g011;
    float3 g6 = g000 - g100 - g001 + g101;
    float3 g7 = -g000 + g100 + g010 - g110 + g001 - g101 - g011 + g111;
    float v = k0 + k1 * u.x + k2 * u.y + k3 * u.z + k4 * u.x * u.y + k5 * u.y * u.z
            + k6 * u.z * u.x + k7 * u.x * u.y * u.z;
    float3 d = g0 + g1 * u.x + g2 * u.y + g3 * u.z + g4 * u.x * u.y + g5 * u.y * u.z
             + g6 * u.z * u.x + g7 * u.x * u.y * u.z
             + du * float3(k1 + k4 * u.y + k6 * u.z + k7 * u.y * u.z,
                           k2 + k5 * u.z + k4 * u.x + k7 * u.z * u.x,
                           k3 + k6 * u.x + k5 * u.y + k7 * u.x * u.y);
    return float4(v, d) * 1.6;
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
