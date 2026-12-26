import Metal
import PlanetCore
import simd

/// GPU parameters for StarShaders (layout matches `StarParams` in Metal).
struct StarGPUParams {
    var invViewProj = float4x4(1)
    var camPos = SIMD3<Float>(0, 0, 3)
    var time: Float = 0
    var color = SIMD3<Float>(1, 1, 1)
    var rotation: Float = 0
    var activity: Float = 0.5
    var differential: Float = 0.2
    var granScale: Float = 1
    var convective: Float = 1
    var spotLat: Float = 0.4
    var spotCount: Int32 = 0
    var promCount: Int32 = 0
    var flare: Float = 0
    var flarePos = SIMD3<Float>(1, 0, 0)
    var seed: Float = 1
    var coronaGain: Float = 1
    var detail: Float = 1
    var compRadius: Float = 0        // companion radius in primary radii, 0 = none
    var cinematic: Float = 0         // style: 0 realistic, 1 cinematic, 2 system
    var compPos = SIMD3<Float>()     // companion centre, primary radii (16 B, like Metal float3)
    var compColor = SIMD3<Float>()
    var exposure: Float = 1
    var oblate: Float = 1            // equatorial / polar radius (#112), 1 = round
    var omega2: Float = 0            // Ω² Rp³ / GM, 0 = no gravity darkening
    var gdMean: Float = 1            // disc-mean gravity darkening (brightness reference)
    var windDensity: Float = 0       // #112 winds, see StarParams
    var windExtent: Float = 3
    var windSpeed: Float = 0.3
    var dust: Float = 0
    var pinwheel: Float = 0
    var pinwheelPeriod: Float = 20
    var lumpy: Float = 0
    var outburst: Float = 0
}

/// Look of `StarSurfaceRenderer`.
public enum StarRenderStyle: String, Sendable, CaseIterable {
    /// Physically motivated surface: limb darkening, granulation, spots, faculae.
    case realistic
    /// Exaggerated for drama: churning plasma, white-hot filaments, a burning
    /// limb, flame-like corona and bright erupting prominences.
    case cinematic
    /// The System view's star, close up: an evenly glowing disc in the
    /// star's display colour with the same halo (shared `StarLook`
    /// constants), so the close-up visibly is the star from the system.
    /// Keeps the close-up camera, variability and eclipsing companion; no
    /// surface detail or prominences.
    case system
}

/// Orbit camera around a star, distance in star radii.
public struct StarCamera: Sendable {
    /// Distances `zoom` keeps to, in star radii.
    public static let distanceRange: ClosedRange<Double> = 1.15...200
    /// Horizontal angle around the star, radians.
    public var yaw = 0.3
    /// Elevation above the equator, radians.
    public var pitch = 0.2
    /// Distance from the centre in star radii.
    public var distanceRadii = 4.5

    /// The default view at 4.5 star radii.
    public init() {}

    /// Camera position in star radii, star at the origin.
    public var position: SIMD3<Double> {
        SIMD3(cos(pitch) * sin(yaw), sin(pitch), cos(pitch) * cos(yaw)) * distanceRadii
    }

    /// Multiplies the distance by `factor`, clamped to `distanceRange`.
    public mutating func zoom(_ factor: Double) {
        distanceRadii = min(Self.distanceRange.upperBound, max(Self.distanceRange.lowerBound, distanceRadii * factor))
    }
}
