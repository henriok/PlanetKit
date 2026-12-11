import Foundation
import Metal
import PlanetCore
import PlanetGen
import simd

/// Global-layer fields for one planet, computed on the coarse cube grid.
public struct GlobalFields: Sendable {
    public let grid: CubeGrid
    public let heights: [Float]
    public let seaLevel: Float
    public let hydrology: Hydrology
}

extension PlanetRenderer {
    /// Samples the global terrain (no fractal detail) on a cube grid and
    /// computes drainage. `n` = cells per face edge.
    public func computeGlobalFields(n: Int = 256) -> GlobalFields {
        let grid = CubeGrid(n: n)
        let dirs = (0..<grid.cellCount).map { SIMD3<Float>(grid.direction($0)) }
        // GPU height lookups in batches to keep buffers moderate.
        var heights: [Float] = []
        heights.reserveCapacity(dirs.count)
        let batch = 65_536
        for start in stride(from: 0, to: dirs.count, by: batch) {
            heights += terrainHeights(at: Array(dirs[start..<min(start + batch, dirs.count)]), octaves: 0)
        }
        let hy = Hydrology.compute(heights: heights, seaLevel: waterLevel, neighbours: grid.neighbours())
        return GlobalFields(grid: grid, heights: heights, seaLevel: waterLevel, hydrology: hy)
    }
}
