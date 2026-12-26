import CoreGraphics
import Foundation
import Metal
import PlanetCore
@_spi(Diagnostics) @testable import PlanetRender
import simd
import Testing

/// #115: comets with dust and ion tails.
@Suite struct CometTests {
    @Test func orbitsMatchTheElements() {
        let h = Comet.halley
        #expect(abs(h.semiMajorAxisAU - 17.8) < 0.2, "Halley a ≈ 17.8 AU")
        #expect(abs(pow(h.semiMajorAxisAU, 1.5) - 75.3) < 2, "76-year period")
        // Perihelion and aphelion distances along the orbit.
        let ds = stride(from: 0.0, to: 76, by: 0.01).map { simd_length(h.positionAU(years: $0)) }
        #expect(abs(ds.min()! - h.perihelionAU) < 0.05)
        #expect(abs(ds.max()! - h.aphelionAU) < 0.5)
    }

    @Test func activityPeaksNearTheStar() {
        let h = Comet.halley
        #expect(h.activity(au: 0.6) > h.activity(au: 2))
        #expect(h.activity(au: 10) == 0, "inactive far out")
        #expect(h.tailLength(au: 0.6) > 0.2)
        // A brighter star switches comets on farther out.
        #expect(h.activity(au: 4, luminositySolar: 10) > 0)
    }

    @Test func roundTripsAsVersion4() throws {
        let s = PlanetSystem.solWithComets
        let doc = PlanetSystemDocument(system: s)
        #expect(doc.version == 4)
        #expect(try PlanetSystemDocument.decode(doc.encoded()).system == s)
        #expect(PlanetSystemDocument(system: .sol).version < 4, "no comets: format unchanged")
        #expect(DocumentFact.rows(for: s).filter { $0.label == "Comet" }.count == 3)
    }

    @MainActor @Test func tailsPointAwayFromTheStar() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        var s = PlanetSystem(name: "Comet test", bodies: [])
        s.comets = [.halley]
        let r = try SystemRenderer(device: device, system: s, mapWidth: 64)
        // Find perihelion time.
        let t = stride(from: 0.0, to: 76, by: 0.005).min { simd_length(Comet.halley.positionAU(years: $0)) < simd_length(Comet.halley.positionAU(years: $1)) }!
        r.years = t + 0.05
        let pts = r.cometPoints()
        #expect(pts.count > 100, "tail points near perihelion")
        let head = SIMD3<Float>(pts[0].x, pts[0].y, pts[0].z)
        let ionEnd = SIMD3<Float>(pts[2 * 60].x, pts[2 * 60].y, pts[2 * 60].z)
        #expect(simd_dot(simd_normalize(ionEnd - head), simd_normalize(head)) > 0.99, "ion tail anti-sunward")
        r.years = t + 30
        #expect(r.cometPoints().count == 2, "only the nucleus far out")
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../builds/comet-shots")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        r.years = t + 0.05
        r.frameSystem()
        try r.capturePNG(to: dir.appendingPathComponent("halley.png"), width: 640, height: 400)
    }
}
