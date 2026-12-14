import Foundation
import Metal
import PlanetCore
import simd

/// What the system view needs to draw a planet as a small lit sphere: a
/// colour map from the same procedural shaders as the planet view, plus the
/// handful of values for atmosphere, rings and orientation. Cheap to keep
/// for every body in a system; build it once per `PlanetSpec`.
public struct PlanetSummary: Sendable {
    public let spec: PlanetSpec
    /// Equirectangular sRGB colour map, RGBA8, `mapWidth` × `mapHeight`
    /// (longitude −π…π left to right, north at the top).
    public let map: [UInt8]
    public let mapWidth: Int
    public let mapHeight: Int
    /// Self-emitted light (magma oceans, hot giants), same layout as `map`;
    /// empty when the body does not glow.
    public let emission: [UInt8]
    /// Area-weighted mean colour of the map (linear RGB).
    public let meanColor: SIMD3<Float>
    /// Bond-like albedo estimate: mean luminance of the map, clouds included.
    public let albedo: Float
    public let atmosphereColor: SIMD3<Float>
    public let atmosphereDensity: Float
    /// Rings: inner/outer radius (planet radii), radial density 0…1 and colour.
    public let ringInner: Float
    public let ringOuter: Float
    public let ringDensity: [Float]
    public let ringColor: SIMD3<Float>

    public var radiusKm: Double { spec.radiusKm }
    public var axialTiltDeg: Float { spec.axialTiltDeg }
    public var hasRings: Bool { !ringDensity.isEmpty }
}

extension PlanetRenderer {
    /// Builds the summary for the current spec. The global layer (rivers,
    /// biomes) is included when it is ready; with `globalLayerSynchronous`
    /// (default) it always is.
    public func summary(mapWidth: Int = 512) -> PlanetSummary {
        let w = max(mapWidth, 16), h = w / 2
        let maps = summaryMaps(width: w, height: h)
        let map = maps.color
        let glows = maps.emission.enumerated().contains { $0.offset % 4 != 3 && $0.element > 8 }
        let emission = glows ? maps.emission : []
        // Area-weighted mean (cos latitude), in linear light.
        var sum = SIMD3<Double>(), wsum = 0.0
        for y in 0..<h {
            let lat = (0.5 - (Double(y) + 0.5) / Double(h)) * .pi
            let cw = cos(lat)
            for x in stride(from: 0, to: w, by: 2) {
                let i = (y * w + x) * 4
                let c = SIMD3<Double>(Double(map[i]), Double(map[i + 1]), Double(map[i + 2])) / 255
                sum += SIMD3(pow(c.x, 2.2), pow(c.y, 2.2), pow(c.z, 2.2)) * cw
                wsum += cw
            }
        }
        let mean = SIMD3<Float>(sum / max(wsum, 1e-9))
        let lum = simd_dot(mean, SIMD3<Float>(0.2126, 0.7152, 0.0722))
        var ring: [Float] = []
        var ringColor = SIMD3<Float>()
        if spec.hasRings && spec.ringOuterRadii > spec.ringInnerRadii {
            ring = ringProfile(samples: 512)
            ringColor = spec.fab.physical == "N"
                ? SIMD3(0.20, 0.16, 0.125)
                : simd_mix(spec.bandColorA, SIMD3(0.9, 0.85, 0.78), SIMD3(repeating: 0.5))
        }
        return PlanetSummary(spec: spec, map: map, mapWidth: w, mapHeight: h, emission: emission,
                             meanColor: mean, albedo: lum,
                             atmosphereColor: spec.atmosphereColor, atmosphereDensity: spec.atmosphereDensity,
                             ringInner: spec.ringInnerRadii, ringOuter: spec.ringOuterRadii,
                             ringDensity: ring, ringColor: ringColor)
    }

    /// Colour (clouds included) and emission maps from `summaryMaps`.
    func summaryMaps(width: Int, height: Int) -> (color: [UInt8], emission: [UInt8]) {
        let count = width * height * 4
        guard let col = device.makeBuffer(length: count, options: .storageModeShared),
              let emit = device.makeBuffer(length: count, options: .storageModeShared),
              let fn = library.makeFunction(name: "summaryMaps"),
              let pso = try? device.makeComputePipelineState(function: fn),
              let cmd = queue.makeCommandBuffer(), let enc = cmd.makeComputeCommandEncoder() else { return ([], []) }
        var p = baseParams()
        var size = SIMD2<UInt32>(UInt32(width), UInt32(height))
        enc.setComputePipelineState(pso)
        enc.setBytes(&p, length: MemoryLayout<GPUPlanetParams>.stride, index: 0)
        enc.setBuffer(platesBuffer, offset: 0, index: 1)
        enc.setBuffer(fieldBuffer, offset: 0, index: 6)
        enc.setBuffer(col, offset: 0, index: 2)
        enc.setBuffer(emit, offset: 0, index: 4)
        enc.setBytes(&size, length: 8, index: 3)
        enc.dispatchThreads(MTLSize(width: width, height: height, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        enc.endEncoding()
        cmd.commit(); cmd.waitUntilCompleted()
        func bytes(_ b: MTLBuffer) -> [UInt8] {
            Array(UnsafeBufferPointer(start: b.contents().assumingMemoryBound(to: UInt8.self), count: count))
        }
        return (bytes(col), bytes(emit))
    }

    /// Radial ring density, inner to outer edge.
    func ringProfile(samples: Int) -> [Float] {
        guard let out = device.makeBuffer(length: samples * 4, options: .storageModeShared),
              let fn = library.makeFunction(name: "ringProfile"),
              let pso = try? device.makeComputePipelineState(function: fn),
              let cmd = queue.makeCommandBuffer(), let enc = cmd.makeComputeCommandEncoder() else { return [] }
        var p = baseParams()
        var n = UInt32(samples)
        enc.setComputePipelineState(pso)
        enc.setBytes(&p, length: MemoryLayout<GPUPlanetParams>.stride, index: 0)
        enc.setBuffer(out, offset: 0, index: 2)
        enc.setBytes(&n, length: 4, index: 3)
        enc.dispatchThreads(MTLSize(width: samples, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 64, height: 1, depth: 1))
        enc.endEncoding()
        cmd.commit(); cmd.waitUntilCompleted()
        return Array(UnsafeBufferPointer(start: out.contents().assumingMemoryBound(to: Float.self), count: samples))
    }
}
