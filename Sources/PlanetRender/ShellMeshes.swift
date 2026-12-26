import Metal
import PlanetCore
import simd

/// Static meshes for shells (clouds, atmosphere), rings and stars.
struct ShellMeshes {
    let sphere: MTLBuffer
    let sphereIndices: MTLBuffer
    let sphereIndexCount: Int
    let ring: MTLBuffer
    let ringIndices: MTLBuffer
    let ringIndexCount: Int
    let stars: MTLBuffer
    let starCount: Int
    let guides: MTLBuffer
    let equatorVertexCount: Int
    let axisVertexCount: Int

    init(device: MTLDevice) throws {
        // Dense UV-free sphere: cube sphere directions, 6 faces x n x n.
        let n = 192
        var dirs: [Float] = []
        var idx: [UInt32] = []
        for (f, face) in PatchKey.faces.enumerated() {
            for y in 0..<n {
                for x in 0..<n {
                    let p = face.o + face.u * (Double(x) / Double(n - 1)) + face.v * (Double(y) / Double(n - 1))
                    let d = simd_normalize(PatchKey.cubeToSphere(p))
                    dirs += [Float(d.x), Float(d.y), Float(d.z)]
                }
            }
            let b = UInt32(f * n * n)
            for y in 0..<(n - 1) {
                for x in 0..<(n - 1) {
                    let i = b + UInt32(y * n + x)
                    idx += [i, i + 1, i + UInt32(n) + 1, i, i + UInt32(n) + 1, i + UInt32(n)]
                }
            }
        }
        sphere = try device.makeBuffer(array: dirs, label: "sphere vertices")
        sphereIndices = try device.makeBuffer(array: idx, label: "sphere indices")
        sphereIndexCount = idx.count

        // Ring annulus: many radial steps so ringlets resolve as vertex colour.
        let radial = 900, around = 360
        var rv: [Float] = []
        var ri: [UInt32] = []
        for a in 0...around {
            for r in 0..<radial {
                rv += [Float(r) / Float(radial - 1), Float(a) / Float(around) * 2 * .pi]
            }
        }
        for a in 0..<around {
            for r in 0..<(radial - 1) {
                let i = UInt32(a * radial + r), j = i + UInt32(radial)
                ri += [i, i + 1, j + 1, i, j + 1, j]
            }
        }
        ring = try device.makeBuffer(array: rv, label: "ring vertices")
        ringIndices = try device.makeBuffer(array: ri, label: "ring indices")
        ringIndexCount = ri.count

        // Background stars with a Milky Way band, deterministic.
        var rng = SplitMix(seed: 0xC0FFEE)
        var sv: [Float] = []
        let count = 12000
        for _ in 0..<count {
            var d = SIMD3<Double>(rng.gauss(), rng.gauss(), rng.gauss())
            if rng.unit() < 0.45 { d.y *= 0.12 } // galactic plane concentration
            d = simd_normalize(d)
            let mag = pow(rng.unit(), 6.0) * 1.6 + 0.04
            let t = rng.unit()
            let c = t < 0.3 ? SIMD3<Double>(1.0, 0.75, 0.55) : (t < 0.7 ? SIMD3(1, 0.95, 0.9) : SIMD3(0.7, 0.8, 1.0))
            let col = c * mag
            sv += [Float(d.x), Float(d.y), Float(d.z), Float(col.x), Float(col.y), Float(col.z)]
        }
        stars = try device.makeBuffer(array: sv, label: "stars")
        starCount = count

        // Guides: equator circle and spin axis as line strips in the planet's
        // local frame (x, y, z, kind). Kind 0 equator, 1 north half, -1 south half.
        var gv: [Float] = []
        let seg = 2048
        for i in 0...seg {
            let t = Double(i) / Double(seg) * 2 * .pi
            gv += [Float(cos(t)), 0, Float(sin(t)), 0]
        }
        let axisSeg = 400
        for i in 0...axisSeg {
            let y = -1.45 + 2.9 * Double(i) / Double(axisSeg)
            gv += [0, Float(y), 0, y >= 0 ? 1 : -1]
        }
        guides = try device.makeBuffer(array: gv, label: "guides")
        equatorVertexCount = seg + 1
        axisVertexCount = axisSeg + 1
    }
}

/// Thread-safe holder for the latest GPU frame time (written from Metal's completion thread).
final class GPUTimer: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Double = 0
    func record(_ ms: Double) { lock.lock(); value = ms; lock.unlock() }
    var latest: Double { lock.lock(); defer { lock.unlock() }; return value }
}

/// Small deterministic RNG used on the CPU side.
struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
    mutating func gauss() -> Double {
        let u = max(unit(), 1e-12), v = unit()
        return (-2 * log(u)).squareRoot() * cos(2 * .pi * v)
    }
}

/// Builds the plate set for the global tectonic layer from the spec.
enum PlateBuilder {
    static func plates(for spec: PlanetSpec) -> [GPUPlate] {
        var rng = SplitMix(seed: spec.seed ^ 0xA5A5)
        let count = max(spec.plateCount, 1)
        // Continental plates: exactly round(land * count * 1.2) of them, so the
        // continents can hold the requested land fraction above sea level.
        let land = Double(1 - spec.waterCoverage)
        let nCont = min(count, max(1, Int((land * Double(count) * 1.2).rounded())))
        var order = Array(0..<count)
        for i in stride(from: count - 1, to: 0, by: -1) { order.swapAt(i, Int(rng.next() % UInt64(i + 1))) }
        let continentalSet = Set(order.prefix(nCont))
        return (0..<count).map { i in
            let c = simd_normalize(SIMD3<Double>(rng.gauss(), rng.gauss(), rng.gauss()))
            let continental: Float = continentalSet.contains(i) ? 1 : 0
            var m = SIMD3<Double>(rng.gauss(), rng.gauss(), rng.gauss())
            m -= c * simd_dot(m, c)
            let offset = Float(rng.unit() * 0.12 - 0.06)
            return GPUPlate(centre: SIMD4(SIMD3<Float>(c), continental),
                            motion: SIMD4(SIMD3<Float>(m) * 0.8, offset))
        }
    }
}

extension SIMD3 where Scalar == Float {
    init(_ d: SIMD3<Double>) { self.init(Float(d.x), Float(d.y), Float(d.z)) }
}
