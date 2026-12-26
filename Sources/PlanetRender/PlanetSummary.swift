import Foundation
import Metal
import PlanetCore
import simd

/// What the system view needs to draw a planet as a small lit sphere: a
/// colour map from the same procedural shaders as the planet view, plus the
/// handful of values for atmosphere, rings and orientation. Cheap to keep
/// for every body in a system; build it once per `PlanetSpec`.
public struct PlanetSummary: Sendable, Equatable {
    /// The spec the summary was built from.
    public let spec: PlanetSpec
    /// Equirectangular sRGB colour map, RGBA8, `mapWidth` × `mapHeight`
    /// (longitude −π…π left to right, north at the top).
    public let map: [UInt8]
    /// Width of `map` in pixels.
    public let mapWidth: Int
    /// Height of `map` in pixels (half the width).
    public let mapHeight: Int
    /// Self-emitted light (magma oceans, hot giants), same layout as `map`;
    /// empty when the body does not glow.
    public let emission: [UInt8]
    /// Area-weighted mean colour of the map (linear RGB).
    public let meanColor: SIMD3<Float>
    /// Bond-like albedo estimate: mean luminance of the map, clouds included.
    public let albedo: Float
    /// Rim colour of the atmosphere, linear RGB.
    public let atmosphereColor: SIMD3<Float>
    /// Visual thickness of the atmosphere, 0 for airless bodies.
    public let atmosphereDensity: Float
    /// Rings: inner/outer radius (planet radii), radial density 0…1 and colour.
    public let ringInner: Float
    /// Outer ring radius in planet radii.
    public let ringOuter: Float
    /// Radial ring density 0…1 from `ringInner` to `ringOuter`; empty without rings.
    public let ringDensity: [Float]
    /// Ring colour, linear RGB.
    public let ringColor: SIMD3<Float>

    /// Planet radius in km, from the spec.
    public var radiusKm: Double { spec.radiusKm }
    /// Axial tilt in degrees, from the spec.
    public var axialTiltDeg: Float { spec.axialTiltDeg }
    /// Whether the planet has rings.
    public var hasRings: Bool { !ringDensity.isEmpty }
}

extension PlanetRenderer {
    /// Builds the summary for the current spec. The global layer (rivers,
    /// biomes) is included when it is ready; with `globalLayerSynchronous`
    /// (default) it always is.
    public func summary(mapWidth: Int = 512) -> PlanetSummary {
        let w = max(mapWidth, 16), h = w / 2
        let ring = spec.hasRings && spec.ringOuterRadii > spec.ringInnerRadii ? ringProfile(samples: 512) : []
        return PlanetCompute.makeSummary(spec: spec, maps: summaryMaps(width: w, height: h), width: w, height: h, ring: ring)
    }

    /// Colour (clouds included) and emission maps from `summaryMaps`.
    func summaryMaps(width: Int, height: Int) -> (color: [UInt8], emission: [UInt8]) {
        PlanetCompute.summaryMaps(width: width, height: height, ctx: gpu, plates: platesBuffer, field: fieldBuffer,
                                  storms: stormsBuffer, params: baseParams())
    }

    /// Radial ring density, inner to outer edge.
    func ringProfile(samples: Int) -> [Float] {
        PlanetCompute.ringProfile(samples: samples, ctx: gpu, params: baseParams())
    }
}
