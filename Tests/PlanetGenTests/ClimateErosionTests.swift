import PlanetGen
import simd
import XCTest

final class ClimateErosionTests: XCTestCase {
    private func terrain(_ g: CubeGrid) -> [Float] {
        (0..<g.cellCount).map { c in
            let d = g.direction(c)
            let dome = simd_dot(d, simd_normalize(SIMD3<Double>(0.3, 0.8, 0.2)))
            let ripples = 0.15 * sin(d.x * 17) * cos(d.z * 13) * sin(d.y * 11)
            return Float(dome + ripples)
        }
    }

    /// Insolation: equator warmer than poles; zero tilt gives the strongest contrast.
    func testInsolation() {
        let tilt = 23.4 * Double.pi / 180
        XCTAssertGreaterThan(Climate.insolation(latitude: 0, tilt: tilt), Climate.insolation(latitude: 1.4, tilt: tilt))
        let contrast0 = Climate.insolation(latitude: 0, tilt: 0) - Climate.insolation(latitude: 1.5, tilt: 0)
        let contrast60 = Climate.insolation(latitude: 0, tilt: 1.05) - Climate.insolation(latitude: 1.5, tilt: 1.05)
        XCTAssertGreaterThan(contrast0, contrast60)
    }

    func testClimateBands() {
        let g = CubeGrid(n: 48)
        let h = terrain(g)
        let c = Climate.compute(grid: g, heights: h, seaLevel: -0.2, neighbours: g.neighbours(), parameters: .init())
        let eq = g.cell(of: [1, 0, 0]), pole = g.cell(of: [0, 1, 0])
        XCTAssertGreaterThan(c.temperature[eq], c.temperature[pole] + 30)
        XCTAssertTrue(c.rain.allSatisfy { $0 >= 0 && $0 <= 1 })
        // A dry world gets no rain.
        var dry = Climate.Parameters(); dry.humidity = 0
        let d = Climate.compute(grid: g, heights: h, seaLevel: -0.2, neighbours: g.neighbours(), parameters: dry)
        XCTAssertEqual(d.rain.max(), 0)
    }

    /// Erosion lowers land, never touches the ocean, and drainage stays valid.
    func testErosion() {
        let g = CubeGrid(n: 48)
        let h = terrain(g)
        let sea: Float = -0.2
        let (e, hy) = Erosion.run(heights: h, seaLevel: sea, grid: g, neighbours: g.neighbours())
        var lowered = 0
        for c in h.indices {
            if h[c] <= sea { XCTAssertEqual(e[c], h[c]) } else {
                XCTAssertGreaterThan(e[c], sea)
                if e[c] < h[c] - 1e-4 { lowered += 1 }
            }
        }
        XCTAssertGreaterThan(lowered, 100)
        for c in h.indices where e[c] > sea {
            if hy.downstream[c] >= 0 { XCTAssertLessThan(hy.filled[Int(hy.downstream[c])], hy.filled[c]) }
        }
    }

    func testBiomeClassification() {
        XCTAssertEqual(Biome.classify(ocean: true, temperature: 10, rain: 0.5, km: 0, vegetation: 1), .ocean)
        XCTAssertEqual(Biome.classify(ocean: false, temperature: -20, rain: 0.5, km: 0, vegetation: 1), .iceSheet)
        XCTAssertEqual(Biome.classify(ocean: false, temperature: 26, rain: 0.05, km: 0, vegetation: 1), .desert)
        XCTAssertEqual(Biome.classify(ocean: false, temperature: 26, rain: 0.9, km: 0, vegetation: 1), .tropicalRainforest)
        XCTAssertEqual(Biome.classify(ocean: false, temperature: 2, rain: 0.5, km: 0, vegetation: 1), .borealForest)
        XCTAssertEqual(Biome.classify(ocean: false, temperature: 26, rain: 0.9, km: 0, vegetation: 0), .barren)
    }
}
