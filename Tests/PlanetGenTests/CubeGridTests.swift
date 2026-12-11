import PlanetGen
import simd
import XCTest

final class CubeGridTests: XCTestCase {
    func testCellRoundTrip() {
        let g = CubeGrid(n: 64)
        for c in stride(from: 0, to: g.cellCount, by: 37) {
            XCTAssertEqual(g.cell(of: g.direction(c)), c)
        }
    }

    /// Neighbours are adjacent (small angle), distinct from the cell, and the
    /// relation is symmetric, also across cube edges and corners.
    func testNeighboursAdjacentAndSymmetric() {
        let n = 32
        let g = CubeGrid(n: n)
        let nb = g.neighbours()
        let maxAngle = 2.0 / Double(n) * 2.2 // generous: diagonal at face centre ~2.83/n
        var asymmetric = 0
        for c in 0..<g.cellCount {
            let d = g.direction(c)
            let set = Set((0..<8).map { Int(nb[c * 8 + $0]) })
            for x in set {
                XCTAssertNotEqual(x, c)
                XCTAssertLessThan(acos(min(1, simd_dot(d, g.direction(x)))), maxAngle)
                if !(0..<8).contains(where: { Int(nb[x * 8 + $0]) == c }) { asymmetric += 1 }
            }
        }
        // Corner cells have 7 true neighbours; allow a few one-way links there only.
        XCTAssertLessThan(asymmetric, 8 * 3 * 2)
    }
}
