@_spi(Diagnostics) import PlanetRender
import simd
import XCTest

final class OrbitCameraTests: XCTestCase {
    /// Default camera must match the old yaw/pitch formula so scripted shots are unchanged.
    func testDefaultMatchesYawPitch() {
        var c = OrbitCamera()
        c.yaw = 1.3; c.pitch = 0.3; c.altitude = 1
        let expected = SIMD3(cos(0.3) * cos(1.3), sin(0.3), cos(0.3) * sin(1.3)) * 2
        XCTAssertLessThan(simd_distance(c.position, expected), 1e-12)
    }

    /// Dragging vertically keeps going over the pole instead of clamping, and the
    /// camera frame stays orthonormal all the way round.
    func testDragPassesOverPole() {
        var c = OrbitCamera()
        c.yaw = 0; c.pitch = 0
        var maxY = -1.0
        for _ in 0..<800 {
            c.drag(dx: 0, dy: 1, k: 0.004) // 800 * 0.004 = 3.2 rad, past the pole
            maxY = max(maxY, abs(c.direction.y))
            XCTAssertLessThan(abs(simd_dot(c.direction, c.up)), 1e-9)
            XCTAssertEqual(simd_length(c.up), 1, accuracy: 1e-9)
        }
        XCTAssertGreaterThan(maxY, 0.9999, "camera never reached a pole")
        XCTAssertLessThan(c.direction.x, -0.99, "camera did not continue to the far side")
        c.resetOrientation()
        XCTAssertLessThan(simd_distance(c.direction, SIMD3(1, 0, 0)), 1e-12)
    }
}
