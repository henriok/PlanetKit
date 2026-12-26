import Metal
import PlanetCore
@_spi(Diagnostics) import PlanetRender
import Testing
import simd

@Suite struct TerrainContinuityTests {
    /// Walks many random great-circle arcs and records the largest height
    /// change per step, at two step sizes. On continuous terrain the largest
    /// change shrinks with the step (≈ slope × step); a seam, for example at a
    /// plate border or triple junction, keeps its size however small the step.
    @MainActor
    @Test(arguments: ["FAC", "JDC", "EBA", "GAC"])
    func globalLayerHasNoSteps(_ fab: String) throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let r = try PlanetRenderer(device: device, spec: PlanetSpec.preset(FABCode(fab)!))
        var rng = SplitMix64(seed: 42)
        let coarse = maxStep(r, step: 2e-4, rng: &rng)
        let fine = maxStep(r, step: 2e-5, rng: &rng)
        // A 10× smaller step must give a several times smaller maximum change.
        #expect(fine < coarse / 4, "\(fab): max step \(coarse) at 2e-4 rad, \(fine) at 2e-5 rad")
        // Ridge crests are steep (~400 units/rad) but continuous; the seams
        // this guards against jumped by 1.1–1.6 units.
        #expect(fine < 0.02, "\(fab): height jump \(fine) at 2e-5 rad")
    }

    @MainActor
    private func maxStep(_ r: PlanetRenderer, step: Float, rng: inout SplitMix64) -> Float {
        func randomUnit() -> SIMD3<Float> {
            simd_normalize(SIMD3<Float>(rng.unit(), rng.unit(), rng.unit()))
        }
        // Arcs of 0.4 rad cross several plate borders each.
        let arcs = 300, steps = Int(0.4 / step)
        var worst: Float = 0
        for batch in stride(from: 0, to: arcs, by: 20) {
            var dirs: [SIMD3<Float>] = []
            for _ in batch..<min(batch + 20, arcs) {
                let a = randomUnit()
                let b = simd_normalize(simd_cross(a, randomUnit()))
                for i in 0..<steps {
                    let t = Float(i) * step
                    dirs.append(a * cos(t) + b * sin(t))
                }
            }
            let h = r.terrainHeights(at: dirs, octaves: 0)
            for k in 1..<h.count where k % steps != 0 { worst = max(worst, abs(h[k] - h[k - 1])) }
        }
        return worst
    }
}

/// Deterministic generator so failures reproduce.
struct SplitMix64 {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    /// Uniform in -1...1.
    mutating func unit() -> Float { Float(next() >> 40) / Float(1 << 23) - 1 }
}
