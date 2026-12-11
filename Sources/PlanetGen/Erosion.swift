import simd

/// Stream-power erosion on the global grid: rivers cut valleys in proportion to
/// sqrt(upstream area) × slope, then a little thermal diffusion softens ridges.
/// Each pass re-routes drainage on the new surface.
public enum Erosion {
    public struct Parameters: Sendable {
        /// Erosion strength per pass.
        public var k: Float = 0.25
        /// Thermal diffusion per pass (0...1, fraction towards neighbour mean on land).
        public var diffusion: Float = 0.08
        public var passes: Int = 6
        public init() {}
    }

    /// Returns eroded heights (ocean cells untouched) and the final drainage.
    public static func run(heights: [Float], seaLevel: Float, grid: CubeGrid, neighbours: [Int32],
                           rain: [Float]? = nil, parameters: Parameters = .init()) -> (heights: [Float], hydrology: Hydrology) {
        var h = heights
        let count = h.count
        // Cell spacing ~ 2/n in face units; slope uses height per cell spacing.
        let cellsTotal = Float(count)
        var hy = Hydrology.compute(heights: h, seaLevel: seaLevel, neighbours: neighbours, rain: rain)
        for _ in 0..<parameters.passes {
            var next = h
            // Incision: never cut below the downstream cell (keeps drainage valid).
            for c in 0..<count where h[c] > seaLevel {
                let d = Int(hy.downstream[c])
                let target = d >= 0 ? hy.filled[d] : seaLevel
                let drop = hy.filled[c] - target
                guard drop > 0 else { continue }
                // Normalised area: fraction of the planet, so results are grid independent.
                let area = hy.accumulation[c] / cellsTotal * 1000
                let cut = min(drop * 0.9, parameters.k * sqrt(area) * drop)
                next[c] = max(seaLevel + 1e-5, h[c] - cut)
            }
            // Thermal diffusion on land.
            if parameters.diffusion > 0 {
                let src = next
                for c in 0..<count where src[c] > seaLevel {
                    var mean: Float = 0
                    for k in 0..<8 { mean += max(src[Int(neighbours[c * 8 + k])], seaLevel) }
                    mean /= 8
                    next[c] = src[c] + (mean - src[c]) * parameters.diffusion
                }
            }
            h = next
            hy = Hydrology.compute(heights: h, seaLevel: seaLevel, neighbours: neighbours, rain: rain)
        }
        _ = grid
        return (h, hy)
    }
}
