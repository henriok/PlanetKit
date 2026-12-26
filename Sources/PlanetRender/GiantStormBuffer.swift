import Metal
import PlanetCore
import simd

/// GPU layout for one storm; must match `GiantStormGPU` in `30_Patch.metal`.
struct GPUGiantStorm {
    var direction: SIMD3<Float>
    var size: Float
    var colorLo: SIMD3<Float>
    var style: Int32
    var colorHi: SIMD3<Float>
    var isGreat: Float
}

enum GiantStormBuffer {
    static let stride = MemoryLayout<GPUGiantStorm>.stride
    static let capacity = GiantStorms.maxCount

    static func make(device: MTLDevice, spec: PlanetSpec) throws -> (buffer: MTLBuffer, count: Int32) {
        let storms = GiantStorms.storms(for: spec)
        let buf = try device.makeBuffer(length: capacity * stride, options: .storageModeShared, label: "giant storms")
        let ptr = buf.contents().assumingMemoryBound(to: GPUGiantStorm.self)
        for i in 0..<capacity {
            if i < storms.count {
                let s = storms[i]
                ptr[i] = GPUGiantStorm(
                    direction: SIMD3(Float(s.direction.x), Float(s.direction.y), Float(s.direction.z)),
                    size: Float(s.size),
                    colorLo: s.color,
                    style: s.style.rawValue,
                    colorHi: s.colorHi,
                    isGreat: s.isGreat ? 1 : 0)
            } else {
                ptr[i] = GPUGiantStorm(direction: .zero, size: 0, colorLo: .zero, style: 0, colorHi: .zero, isGreat: 0)
            }
        }
        return (buf, Int32(storms.count))
    }
}