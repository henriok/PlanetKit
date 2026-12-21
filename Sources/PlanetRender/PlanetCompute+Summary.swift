import Foundation
import Metal
import PlanetCore
import simd

extension PlanetCompute {
    /// Colour (clouds included) and emission maps, RGBA8 equirectangular.
    static func summaryMaps(width: Int, height: Int, ctx: GPUContext, plates: MTLBuffer, field: MTLBuffer,
                            storms: MTLBuffer, params: GPUPlanetParams) -> (color: [UInt8], emission: [UInt8]) {
        let count = width * height * 4
        guard let col = ctx.device.makeBuffer(length: count, options: .storageModeShared),
              let emit = ctx.device.makeBuffer(length: count, options: .storageModeShared) else { return ([], []) }
        var p = params
        var size = SIMD2<UInt32>(UInt32(width), UInt32(height))
        let ok = ctx.run("summaryMaps", threads: MTLSize(width: width, height: height, depth: 1),
                         group: MTLSize(width: 16, height: 16, depth: 1)) { enc in
            enc.setBytes(&p, length: MemoryLayout<GPUPlanetParams>.stride, index: 0)
            enc.setBuffer(plates, offset: 0, index: 1)
            enc.setBuffer(plates, offset: FeatureBuffer.offset, index: 7)
            enc.setBuffer(field, offset: 0, index: 6)
            enc.setBuffer(col, offset: 0, index: 2)
            enc.setBuffer(emit, offset: 0, index: 4)
            enc.setBytes(&size, length: 8, index: 3)
            enc.setBuffer(storms, offset: 0, index: 5)
        }
        guard ok else { return ([], []) }
        func bytes(_ b: MTLBuffer) -> [UInt8] {
            Array(UnsafeBufferPointer(start: b.contents().assumingMemoryBound(to: UInt8.self), count: count))
        }
        return (bytes(col), bytes(emit))
    }

    /// Radial ring density, inner to outer edge.
    static func ringProfile(samples: Int, ctx: GPUContext, params: GPUPlanetParams) -> [Float] {
        guard let out = ctx.device.makeBuffer(length: samples * 4, options: .storageModeShared) else { return [] }
        var p = params
        var n = UInt32(samples)
        let ok = ctx.run("ringProfile", threads: MTLSize(width: samples, height: 1, depth: 1),
                         group: MTLSize(width: 64, height: 1, depth: 1)) { enc in
            enc.setBytes(&p, length: MemoryLayout<GPUPlanetParams>.stride, index: 0)
            enc.setBuffer(out, offset: 0, index: 2)
            enc.setBytes(&n, length: 4, index: 3)
        }
        guard ok else { return [] }
        return Array(UnsafeBufferPointer(start: out.contents().assumingMemoryBound(to: Float.self), count: samples))
    }

    /// Builds the summary from finished maps (pure CPU).
    static func makeSummary(spec: PlanetSpec, maps: (color: [UInt8], emission: [UInt8]), width w: Int, height h: Int,
                            ring: [Float]) -> PlanetSummary {
        let map = maps.color
        let glows = maps.emission.enumerated().contains { $0.offset % 4 != 3 && $0.element > 8 }
        // Area-weighted mean (cos latitude), in linear light.
        var sum = SIMD3<Double>(), wsum = 0.0
        for y in 0..<h {
            let cw = cos((0.5 - (Double(y) + 0.5) / Double(h)) * .pi)
            for x in stride(from: 0, to: w, by: 2) {
                let i = (y * w + x) * 4
                guard i + 2 < map.count else { continue }
                let c = SIMD3<Double>(Double(map[i]), Double(map[i + 1]), Double(map[i + 2])) / 255
                sum += SIMD3(pow(c.x, 2.2), pow(c.y, 2.2), pow(c.z, 2.2)) * cw
                wsum += cw
            }
        }
        let mean = SIMD3<Float>(sum / max(wsum, 1e-9))
        let lum = simd_dot(mean, SIMD3<Float>(0.2126, 0.7152, 0.0722))
        var ringColor = SIMD3<Float>()
        if !ring.isEmpty {
            ringColor = spec.fab.physical == "N"
                ? SIMD3(0.20, 0.16, 0.125)
                : spec.ringColor ?? simd_mix(spec.bandColorA, SIMD3(0.9, 0.85, 0.78), SIMD3(repeating: 0.5))
        }
        return PlanetSummary(spec: spec, map: map, mapWidth: w, mapHeight: h, emission: glows ? maps.emission : [],
                             meanColor: mean, albedo: lum,
                             atmosphereColor: spec.atmosphereColor, atmosphereDensity: spec.atmosphereDensity,
                             ringInner: spec.ringInnerRadii, ringOuter: spec.ringOuterRadii,
                             ringDensity: ring, ringColor: ringColor)
    }
}
