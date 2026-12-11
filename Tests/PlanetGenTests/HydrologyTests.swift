import PlanetGen
import simd
import XCTest

final class HydrologyTests: XCTestCase {
    /// Bumpy test terrain: a broad dome plus ripples that create closed basins.
    private func terrain(_ g: CubeGrid) -> [Float] {
        (0..<g.cellCount).map { c in
            let d = g.direction(c)
            let dome = simd_dot(d, simd_normalize(SIMD3<Double>(0.3, 0.8, 0.2)))
            let ripples = 0.15 * sin(d.x * 17) * cos(d.z * 13) * sin(d.y * 11)
            return Float(dome + ripples)
        }
    }

    /// Every land cell reaches the ocean along strictly decreasing filled height,
    /// and the area arriving at the ocean equals the land area.
    func testAllLandDrainsToOcean() {
        let g = CubeGrid(n: 48)
        let h = terrain(g)
        let sea: Float = -0.2
        let hy = Hydrology.compute(heights: h, seaLevel: sea, neighbours: g.neighbours())
        let land = h.indices.filter { h[$0] > sea }
        XCTAssertGreaterThan(land.count, g.cellCount / 3)
        for c in land {
            var x = c, steps = 0
            while hy.downstream[x] >= 0 {
                let d = Int(hy.downstream[x])
                XCTAssertLessThan(hy.filled[d], hy.filled[x], "flow goes uphill at \(x)")
                x = d; steps += 1
                if steps > g.cellCount { XCTFail("cycle from \(c)"); return }
            }
            XCTAssertLessThanOrEqual(h[x], sea, "land cell \(c) ends on land at \(x)")
        }
        // Area reaching the ocean: accumulation of land cells whose downstream is ocean.
        let oceanCells = Set(h.indices.filter { h[$0] <= sea })
        var arriving: Float = 0
        for c in land where hy.downstream[c] == -1 || oceanCells.contains(Int(hy.downstream[c])) {
            arriving += hy.accumulation[c]
        }
        XCTAssertEqual(arriving, Float(land.count), accuracy: 0.5)
    }

    /// Filling never lowers terrain, and closed basins are raised to a spill level.
    func testDepressionsAreFilled() {
        let g = CubeGrid(n: 48)
        let h = terrain(g)
        let hy = Hydrology.compute(heights: h, seaLevel: -0.2, neighbours: g.neighbours())
        XCTAssertTrue(zip(h, hy.filled).allSatisfy { $0.1 >= $0.0 })
        XCTAssertGreaterThan(zip(h, hy.filled).filter { $0.1 - $0.0 > 1e-3 }.count, 0, "test terrain should have basins")
    }

    /// Same input gives the same result (heap ties are broken deterministically).
    func testDeterministic() {
        let g = CubeGrid(n: 32)
        let h = terrain(g), nb = g.neighbours()
        let a = Hydrology.compute(heights: h, seaLevel: -0.2, neighbours: nb)
        let b = Hydrology.compute(heights: h, seaLevel: -0.2, neighbours: nb)
        XCTAssertEqual(a.downstream, b.downstream)
        XCTAssertEqual(a.accumulation, b.accumulation)
    }
}
