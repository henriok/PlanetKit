import Foundation
import Metal
import Testing
import simd
@testable import PlanetCore
@testable import PlanetRender

/// #26 in the renderer: subsystem members sit around their barycentre.
@Suite @MainActor struct HierarchyRenderTests {
    @Test func plutoCharonRendersAroundItsBarycentre() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let r = try SystemRenderer(device: device, system: .plutoCharon, mapWidth: 64)
        r.years = 0.004
        let p = try #require(r.position(ofBody: 0)), c = try #require(r.position(ofBody: 1))
        let bary = SystemLayout.displayPosition(ofId: "pluto-charon", in: r.system, years: r.years)
        // Mass-weighted centre of the two display positions is the barycentre.
        let m1 = 1.3025e22, m2 = 1.5897e21
        #expect(simd_distance((p * m1 + c * m2) / (m1 + m2), bary) < 1e-6)
        r.focus(on: 0, distance: 6)
        r.advance(dt: 1)
        if let dir = ProcessInfo.processInfo.environment["PLANETKIT_SNAPSHOT_DIR"] {
            r.focus(on: 0, distance: 9)
            r.camera.pitch = 0.9
            r.advance(dt: 1)
            try r.capturePNG(to: URL(fileURLWithPath: dir).appendingPathComponent("pluto-charon.png"), width: 1280, height: 800)
        }
    }
}
