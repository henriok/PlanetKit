import CoreGraphics
import Foundation
import ImageIO
import Metal
import PlanetCore
@_spi(Diagnostics) @testable import PlanetRender
import Testing

/// #73, #111: nebula model, format and renderer.
@Suite struct NebulaTests {
    @Test func presetsRoundTripAsVersion4() throws {
        for n in Nebula.allPresets {
            let s = PlanetSystem.nebula(n)
            let doc = PlanetSystemDocument(system: s)
            #expect(doc.version == 4)
            #expect(try PlanetSystemDocument.decode(doc.encoded()).system == s, "\(n.name)")
        }
        #expect(PlanetSystem.crabNebula.neutronStar == .crab, "the Crab has its pulsar")
        #expect(PlanetSystem.veilNebula.neutronStar == nil)
        #expect(DocumentFact.rows(for: .ringNebula).contains { $0.label == "Nebula" && $0.value.hasPrefix("Ring") })
    }

    @Test func expansionIsGentleAndBounded() {
        let n = Nebula.casA
        #expect(n.displayScale(seconds: 0) == 1)
        #expect(n.displayScale(seconds: 30) > 1 && n.displayScale(seconds: 30) < 1.1)
        #expect(n.displayScale(seconds: 1e7) <= 1.25)
        // Faster remnants swell faster than slow planetary nebulae.
        #expect(Nebula.casA.displayGrowthPerSecond > Nebula.ring.displayGrowthPerSecond)
    }

    @Test func unknownShapeReadsAsShell() throws {
        let n = try JSONDecoder().decode(Nebula.self, from: Data(#"{"shape":"supershell","radiusLy":3}"#.utf8))
        #expect(n.shape == .shell && n.radiusLy == 3 && n.centre == Nebula.Centre.none)
    }

    @MainActor @Test func rendersEveryPreset() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let r = try NebulaRenderer(device: device)
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../builds/neb-shots")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for n in Nebula.allPresets {
            r.nebula = n
            try r.capturePNG(to: dir.appendingPathComponent("\(SystemBody.slug(n.name)).png"), width: 400, height: 400)
            let img = try r.capture(width: 100, height: 100)
            var gas = 0.0
            for y in stride(from: 10, to: 90, by: 4) { for x in stride(from: 10, to: 90, by: 4) { gas += luminance(img, x: x, y: y) } }
            #expect(gas / 400 > 0.03, "\(n.name) shows gas (\(gas / 400))")
        }
    }

    @MainActor @Test func quickLookShowsTheNebula() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let img = try DocumentSnapshot.render(system: .crabNebula, width: 120, height: 120, device: device)
        var gas = 0.0
        for y in stride(from: 20, to: 100, by: 8) { for x in stride(from: 20, to: 100, by: 8) { gas += luminance(img, x: x, y: y) } }
        #expect(gas / 100 > 0.05, "nebula, not the bare pulsar close-up")
        #expect(gas / 100 < 0.85, "not blown out (\(gas / 100))")
    }

    func luminance(_ img: CGImage, x: Int, y: Int) -> Double {
        guard let data = img.dataProvider?.data, let p = CFDataGetBytePtr(data) else { return 0 }
        let o = y * img.bytesPerRow + x * 4
        let sum = Int(p[o]) + Int(p[o + 1]) + Int(p[o + 2])
        return Double(sum) / 765
    }
}

extension NebulaTests {
    /// #123: `.battery` is much cheaper and still looks like the same nebula.
    @MainActor @Test func fastQualityIsCheapAndClose() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let r = try NebulaRenderer(device: device)
        r.nebula = .ring
        r.presentation = .off
        func timed(_ q: RenderQuality) throws -> (CGImage, Double) {
            r.quality = q
            _ = try r.capture(width: 64, height: 40)          // warm up pipelines and targets
            let t0 = Date()
            var img = try r.capture(width: 960, height: 600)
            for _ in 0..<2 { img = try r.capture(width: 960, height: 600) }
            return (img, Date().timeIntervalSince(t0) / 3 * 1000)
        }
        let (full, fullMs) = try timed(.high)
        let (fast, fastMs) = try timed(.battery)
        #expect(r.steps == 72)
        #expect(fastMs < fullMs * 0.6, "fast \(fastMs) ms vs full \(fullMs) ms")
        let diff = ImageDiff(expected: full, actual: fast)
        #expect(diff.meanDeltaE < 4, "\(diff)")
        print("NEBULA full \(fullMs) ms, fast \(fastMs) ms, \(diff)")
    }
}
