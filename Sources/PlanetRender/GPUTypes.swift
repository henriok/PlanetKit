import simd

// Swift mirrors of the Metal structs. Layout must match 00_Common.metal etc.

struct GPUPlanetParams {
    var viewProj = float4x4(1)
    var cameraRel = SIMD3<Float>()
    var radiusKm: Float = 6371
    var sunDir = SIMD3<Float>(1, 0, 0)
    var waterLevel: Float = 0
    var sunColor = SIMD3<Float>(1, 1, 1)
    var mountainScale: Float = 0.001
    var rockColor = SIMD3<Float>()
    var vegetation: Float = 0
    var vegColor = SIMD3<Float>()
    var craterDensity: Float = 0
    var oceanColor = SIMD3<Float>()
    var cloudCoverage: Float = 0
    var atmoColor = SIMD3<Float>()
    var atmoDensity: Float = 0
    var bandA = SIMD3<Float>()
    var iceCoverage: Float = 0
    var bandB = SIMD3<Float>()
    var time: Float = 0
    var seedOffset = SIMD3<Float>()
    var kind: Int32 = 0
    var planetRot = float4x4(1)
    var plateCount: Int32 = 0
    var ringInner: Float = 0
    var ringOuter: Float = 0
    var hasRings: Int32 = 0
    var fieldN: Int32 = 0
    var giantClass: Int32 = -1
    var population: Float = 0
    var techLevel: Float = 1
    /// 0 settled body, 1 solid protoplanet (F:N), 2 gas protoplanet (F:O).
    var proto: Int32 = 0
    var cloudColor = SIMD3<Float>(1, 1, 1)
    var haze: Float = 0
    var volcanism: Float = 0
    var aurora: Float = 0
    /// Surface style: 0 default, 1 dry desert world (Mars), 2 ice shell (Europa).
    var surfaceStyle: Int32 = 0
    /// Angular radius of the star disc seen from the planet, radians.
    var sunAngularRadius: Float = 0.0046
    /// Number of entries in the giant-storms buffer (0 for solid bodies).
    var stormCount: Int32 = 0
    // Authored look (#94 step 2); counts 0 keep the procedural defaults.
    var ringColor = SIMD3<Float>(0, 0, 0)
    var ringOpacity: Float = 1
    var ringGaps: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>) = (.zero, .zero, .zero, .zero)
    var ringGapCount: Int32 = 0
    var bandPaletteCount: Int32 = 0
    var bandTurbulence: Float = -1
    var bandCountOverride: Float = 0
    var bandPalette: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)
        = (.zero, .zero, .zero, .zero, .zero, .zero)
    var featureCount: Int32 = 0
    var iceLatitude: Float = 0
    var highland = SIMD4<Float>(0, 0, 0, 0)
    var weatherDays: Float = 0
}

struct GPUPlate {
    var centre: SIMD4<Float>
    var motion: SIMD4<Float>
}

struct GPUPatchInfo {
    var faceOrigin: SIMD3<Float>
    var faceU: SIMD3<Float>
    var faceV: SIMD3<Float>
    var patchCentre: SIMD3<Float>
    var grid: Int32
    var octaves: Int32
    var depth: Int32
    var coarseOctaves: Int32
}

struct GPUDrawPatch {
    var centreRel: SIMD3<Float>
    var centreLocal: SIMD3<Float>
    var depth: Int32
    /// Split threshold the selector used (selector.detail); 0 disables geomorphing.
    var lodDetail: Float = 0
    var grazingFloor: Float = 1
    var pad: Float = 0
}

/// Surface view sky (55_Sky.metal `SkyUniforms`).
struct GPUSkyUniforms {
    var invViewProj = float4x4(1)
    var camRelCentre = SIMD3<Float>()
    var hR: Float = 0
    var betaR = SIMD3<Float>()
    var hM: Float = 0
    var betaM: Float = 0
    var top: Float = 1
    var sunIntensity: Float = 20
    var ozone: Float = 0
    var weight: Float = 1
    /// 1: dim what is behind the sky by its transmittance (host mode).
    var transmit: Float = 0
}

struct GPUShellUniforms {
    var camRelCentre: SIMD3<Float>
    var radius: Float
    var mode: Int32
    /// Atmosphere: share left to the orbital shell while the surface sky blends in.
    var weight: Float = 1
    var pad: SIMD2<Float> = .zero
}

/// Bytes per SurfaceVertex (position, normal, colour, cloud, morph, style, shadow, lights, urban, skyglow,
/// trunk, downtown, port, road = 104).
let surfaceVertexStride = 104
