import Foundation
import Metal
import PlanetCore
import simd

/// Cost of a summary build. `.standard` matches `PlanetRenderer.summary()`
/// in the system view; `.distant` is for far or small bodies.
public struct SummaryOptions: Hashable, Sendable, Codable {
    /// Map width in pixels (height is half).
    public var mapWidth: Int
    /// Global layer (erosion, rivers, climate, biomes); `nil` turns it off.
    public var globalFieldResolution: Int?

    /// Options; the defaults are `standard`.
    public init(mapWidth: Int = 512, globalFieldResolution: Int? = 64) {
        self.mapWidth = mapWidth
        self.globalFieldResolution = globalFieldResolution
    }

    /// 512-pixel map with a 64-cell global layer.
    public static let standard = SummaryOptions()
    /// Small map, no global layer: a few milliseconds per body.
    public static let distant = SummaryOptions(mapWidth: 128, globalFieldResolution: nil)
}

/// Shared shaders for summary builds, so each build does not recompile them.
/// Safe to use from any thread or task.
public final class SummaryBuilder: @unchecked Sendable {
    let ctx: GPUContext

    /// Compiles the planet shaders once on `device`.
    /// - Throws: `RenderError` when the shaders cannot be compiled.
    public init(device: MTLDevice) throws {
        ctx = try GPUContext(device: device, library: try ShaderLibrary.make(device: device))
    }

    /// Builds a summary on the calling thread (call from a background task).
    /// If Metal cannot allocate the buffers, returns `PlanetSummary.placeholder`
    /// (the look shown while loading) instead of crashing (#133).
    public func buildSync(spec: PlanetSpec, options: SummaryOptions = .standard) -> PlanetSummary {
        (try? buildOrThrow(spec: spec, options: options))
            ?? PlanetSummary.placeholder(spec: spec, mapWidth: options.mapWidth)
    }

    func buildOrThrow(spec: PlanetSpec, options: SummaryOptions) throws -> PlanetSummary {
        let plates = try PlanetCompute.platesBuffer(spec, ctx: ctx)
        var field = try PlanetCompute.emptyField(ctx: ctx)
        let sun = SIMD3<Double>(1, 0.15, 0.35)
        var p = PlanetRenderer.params(spec: spec, waterLevel: 0, fieldN: 0, sunDirection: sun)
        let water = PlanetCompute.waterLevel(spec, ctx: ctx, plates: plates, field: field, params: p)
        p = PlanetRenderer.params(spec: spec, waterLevel: water, fieldN: 0, sunDirection: sun)
        if let n = options.globalFieldResolution, spec.fab.kind == .solid || spec.fab.kind == .micro {
            let inputs = PlanetRenderer.globalInputs(spec: spec, n: n, waterLevel: water, ctx: ctx,
                                                     plates: plates, field: field, params: p)
            let fields = PlanetRenderer.simulate(inputs)
            if let buf = PlanetRenderer.packFields(fields, spec: spec, device: ctx.device) {
                field = buf
                p.fieldN = Int32(fields.grid.n)
            }
        }
        let w = max(options.mapWidth, 16), h = w / 2
        let storms = try GiantStormBuffer.make(device: ctx.device, spec: spec).buffer
        let maps = PlanetCompute.summaryMaps(width: w, height: h, ctx: ctx, plates: plates, field: field,
                                             storms: storms, params: p)
        let ring = spec.hasRings && spec.ringOuterRadii > spec.ringInnerRadii
            ? PlanetCompute.ringProfile(samples: 512, ctx: ctx, params: p) : []
        return PlanetCompute.makeSummary(spec: spec, maps: maps, width: w, height: h, ring: ring)
    }

    /// Builds a summary off the calling actor.
    public func build(spec: PlanetSpec, options: SummaryOptions = .standard) async -> PlanetSummary {
        await Task.detached(priority: .userInitiated) { [self] in
            buildSync(spec: spec, options: options)
        }.value
    }
}

extension PlanetSummary {
    /// Builds a summary in the background. For many bodies, reuse one
    /// `SummaryBuilder` instead: this compiles the shaders on every call.
    public static func build(spec: PlanetSpec, device: MTLDevice,
                             options: SummaryOptions = .standard) async throws -> PlanetSummary {
        let builder = try SummaryBuilder(device: device)
        return await builder.build(spec: spec, options: options)
    }

    /// Stand-in until the real summary is ready: a flat map in the preset's
    /// typical colour, with the body's atmosphere and rings.
    public static func placeholder(spec: PlanetSpec, mapWidth: Int = 512) -> PlanetSummary {
        let w = max(mapWidth, 16), h = w / 2
        let c = placeholderColor(spec)
        func byte(_ v: Float) -> UInt8 { UInt8(max(0, min(255, pow(max(v, 0), 1 / 2.2) * 255))) }
        let px = SIMD3<UInt8>(byte(c.x), byte(c.y), byte(c.z))
        var map = [UInt8](repeating: 255, count: w * h * 4)
        for i in stride(from: 0, to: map.count, by: 4) { map[i] = px.x; map[i + 1] = px.y; map[i + 2] = px.z }
        let rings = spec.hasRings && spec.ringOuterRadii > spec.ringInnerRadii
        return PlanetSummary(spec: spec, map: map, mapWidth: w, mapHeight: h, emission: [],
                             meanColor: c, albedo: simd_dot(c, SIMD3<Float>(0.2126, 0.7152, 0.0722)),
                             atmosphereColor: spec.atmosphereColor, atmosphereDensity: spec.atmosphereDensity,
                             ringInner: spec.ringInnerRadii, ringOuter: spec.ringOuterRadii,
                             ringDensity: rings ? [Float](repeating: 0.35, count: 512) : [],
                             ringColor: rings ? spec.ringColor ?? simd_mix(spec.bandColorA, SIMD3(0.9, 0.85, 0.78), SIMD3(repeating: 0.5)) : .zero)
    }

    /// Typical linear colour from the spec: bands for giants, otherwise a mix
    /// of rock, sea, vegetation, ice and cloud by coverage.
    static func placeholderColor(_ s: PlanetSpec) -> SIMD3<Float> {
        if s.fab.isGiant || s.fab.physical == "O" { return (s.bandColorA + s.bandColorB) * 0.5 }
        let water = s.waterCoverage, land = 1 - water
        var c = s.rockColor * land * (1 - s.vegetation * 0.6) + s.vegetationColor * land * s.vegetation * 0.6
        c += s.oceanColor * water
        // Weights tuned against real summaries (Earth, Mars, Jupiter): the maps
        // see clouds and polar ice only partly, so they count for less here.
        c = simd_mix(c, SIMD3(repeating: 0.9), SIMD3(repeating: s.iceCoverage * 0.5))
        c = simd_mix(c, s.cloudColor, SIMD3(repeating: min(s.cloudCoverage, 1) * 0.35))
        return c
    }
}
