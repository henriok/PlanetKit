import Foundation
import Metal
import Testing
@testable import PlanetCore
@_spi(Diagnostics) @testable import PlanetRender

@Suite @MainActor struct GiantStormRenderTests {
    @Test(arguments: ["QFA", "SFA", "TFA"])
    func summaryShowsClassStormColours(fab: String) throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let spec = PlanetSpec.preset(try #require(FABCode(fab)))
        let r = try PlanetRenderer(device: device, spec: spec)
        let map = r.summary(mapWidth: 256).map
        let w = 256, h = 128
        let storm = try #require(GiantStorms.storms(for: spec).first)
        let coord = storm.coordinate
        let x = Int((coord.longitudeDeg / 360 + 0.5) * Double(w)) % w
        let y = Int((0.5 - coord.latitudeDeg / 180) * Double(h))
        let i = (y * w + x) * 4
        let px = SIMD3(Float(map[i]), Float(map[i + 1]), Float(map[i + 2])) / 255
        if fab.hasPrefix("Q") {
            #expect(px.z > px.x + 0.05, "ice giant storm should read blue")
        } else if fab.hasPrefix("T") {
            #expect(px.x > px.z + 0.05, "Jupiter great storm should read reddish")
        }
    }
}