@testable import PlanetGen
import simd
import XCTest

/// City growth follows the terrain (#93): it runs further along roads and
/// over flat land than up slopes, and never covers water.
final class SettlementGrowthTests: XCTestCase {
    func testUrbanGrowthFollowsRoadsAndAvoidsSlopesAndWater() {
        let n = 48
        let g = CubeGrid(n: n)
        let nb = g.neighbours()
        func cell(_ i: Int, _ j: Int) -> Int { (4 * n + j) * n + i }   // face +Z
        let ci = 24, cj = 24, centre = cell(ci, cj)
        // Flat land to the east, a steep rise to the west, sea three rows south.
        var heights = [Float](repeating: 0.1, count: g.cellCount)
        var land = [Bool](repeating: true, count: g.cellCount)
        for j in 0..<n { for i in 0..<ci { heights[cell(i, j)] = 0.1 + Float(ci - i) * 0.05 } }
        for i in 0..<n { land[cell(i, cj - 3)] = false; heights[cell(i, cj - 3)] = -0.2 }
        // A road running north from the centre.
        var roads = Set<Int64>()
        for j in cj..<(cj + 10) {
            let a = cell(ci, j), b = cell(ci, j + 1)
            roads.insert(Int64(min(a, b)) << 32 | Int64(max(a, b)))
        }
        let city = Settlements.City(cell: centre, direction: g.direction(centre), size: 1, coastal: false)
        let u = Settlements.urbanShare(cities: [city], grid: g, heights: heights, land: land,
                                       coastal: [Bool](repeating: false, count: g.cellCount),
                                       river: [Float](repeating: 0, count: g.cellCount), nb: nb,
                                       kmPerUnit: 10, roads: roads)
        XCTAssertGreaterThan(u[centre], 0.9)
        XCTAssertGreaterThan(u[cell(ci + 4, cj)], u[cell(ci - 4, cj)], "flat land beats a slope")
        XCTAssertGreaterThan(u[cell(ci, cj + 8)], u[cell(ci + 8, cj)], "ribbon growth along the road")
        XCTAssertEqual(u[cell(ci, cj - 3)], 0, "no city on the sea")
        XCTAssertEqual(u[cell(ci, cj - 4)], 0, "the sea stops growth")
    }
}
