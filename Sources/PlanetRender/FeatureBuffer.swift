import Foundation
import Metal
import PlanetCore
import simd

/// GPU layout for one authored feature primitive; must match `FeatureGPU`
/// in `20_Height.metal`. A feature becomes one or more primitives: a
/// landmass one per blob, a range one per path segment, a region one disc.
struct GPUFeature {
    var a: SIMD3<Float>      // centre (disc) or segment start, unit direction
    var radius: Float        // disc radius or half width, in chord units
    var b: SIMD3<Float>      // segment end (range), else = a
    var amount: Float        // landmass elevation or range height
    var color: SIMD3<Float>  // region albedo
    var kind: Int32          // 0 landmass, 1 range, 2 region
}

enum FeatureBuffer {
    static let capacity = 96
    static let stride = MemoryLayout<GPUFeature>.stride

    /// Biome albedo for authored regions (linear RGB), by Galaxy Simulator name.
    static func biomeColor(_ name: String?) -> SIMD3<Float>? {
        switch name?.lowercased() {
        case "desert", "sand", "dunes": [0.70, 0.56, 0.36]
        case "forest", "temperate", "deciduous": [0.07, 0.13, 0.05]
        case "jungle", "rainforest", "tropical": [0.04, 0.11, 0.03]
        case "boreal", "taiga": [0.05, 0.09, 0.06]
        case "tundra": [0.36, 0.34, 0.28]
        case "grassland", "savanna", "steppe", "plains": [0.30, 0.30, 0.14]
        case "ice", "glacier", "snow": [0.90, 0.92, 0.96]
        case "rock", "mountain", "volcanic": [0.22, 0.20, 0.18]
        default: nil
        }
    }

    private static func dir(_ p: [Double]) -> SIMD3<Float>? {
        guard p.count >= 2 else { return nil }
        let d = GeoCoordinate(latitudeDeg: p[0], longitudeDeg: p[1]).direction
        return SIMD3(Float(d.x), Float(d.y), Float(d.z))
    }

    private static func chord(deg: Double) -> Float { Float(2 * sin(min(max(deg, 0.05), 179) * .pi / 360)) }

    /// Primitives for a solid body; giants draw storms through `GiantStorms`.
    static func gpuFeatures(for spec: PlanetSpec) -> [GPUFeature] {
        guard !spec.fab.isGiant, !spec.features.isEmpty else { return [] }
        var out: [GPUFeature] = []
        for f in spec.features {
            switch f.kind {
            case .landmass:
                for blob in f.shape.blobs ?? [] where blob.count >= 3 {
                    guard let a = dir(blob) else { continue }
                    out.append(GPUFeature(a: a, radius: chord(deg: blob[2]), b: a,
                                          amount: Float(f.elevation ?? 0.3), color: .zero, kind: 0))
                }
            case .range:
                let pts = (f.shape.path ?? []).compactMap(dir)
                let w = chord(deg: (f.widthDeg ?? 3) / 2)
                for i in 0..<max(pts.count - 1, 0) {
                    out.append(GPUFeature(a: pts[i], radius: w, b: pts[i + 1], amount: Float(f.height ?? 0.5), color: .zero, kind: 1))
                }
                if pts.count == 1 { out.append(GPUFeature(a: pts[0], radius: w, b: pts[0], amount: Float(f.height ?? 0.5), color: .zero, kind: 1)) }
            case .region:
                guard let c = f.shape.center, let a = dir(c), let col = f.color ?? biomeColor(f.biome) else { continue }
                out.append(GPUFeature(a: a, radius: chord(deg: f.shape.extentDeg ?? 10), b: a, amount: 1, color: col, kind: 2))
            case .storm, .iceCap:
                continue
            }
        }
        return Array(out.prefix(capacity))
    }

    /// True when authored landmasses define the coastline (sea level at datum 0).
    static func hasAuthoredLand(_ spec: PlanetSpec) -> Bool {
        gpuFeatures(for: spec).contains { $0.kind == 0 && $0.amount > 0 }
    }

    static func make(device: MTLDevice, spec: PlanetSpec) throws -> MTLBuffer {
        let feats = gpuFeatures(for: spec)
        let buf = try device.makeBuffer(length: max(feats.count, 1) * stride, options: .storageModeShared, label: "features")
        let ptr = buf.contents().assumingMemoryBound(to: GPUFeature.self)
        for (i, f) in feats.enumerated() { ptr[i] = f }
        return buf
    }

    /// Features share the plates buffer: 64 plates, then the features at
    /// `offset` (bound at index 7), so every kernel that sees the plates
    /// sees the features without another buffer to thread through.
    static let offset = (64 * MemoryLayout<GPUPlate>.stride + 255) / 256 * 256
    static let platesLength = offset + capacity * stride

    static func fill(_ buf: MTLBuffer, spec: PlanetSpec) {
        memset(buf.contents(), 0, buf.length)
        PlateBuilder.plates(for: spec).withUnsafeBytes { raw in
            buf.contents().copyMemory(from: raw.baseAddress!, byteCount: min(raw.count, offset))
        }
        let ptr = (buf.contents() + offset).assumingMemoryBound(to: GPUFeature.self)
        for (i, f) in gpuFeatures(for: spec).enumerated() { ptr[i] = f }
    }
}
