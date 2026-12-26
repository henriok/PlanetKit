import CoreGraphics
import Foundation
import Metal
import PlanetCore
@_spi(Diagnostics) @testable import PlanetRender
import Testing

/// #112: supergiants, Wolf-Rayet stars and luminous blue variables.
@Suite struct MassiveStarTests {
    @Test func presetsRoundTripAsVersion4() throws {
        for s in PlanetSystem.massiveStarPresets {
            let doc = PlanetSystemDocument(system: s)
            #expect(doc.version == 4, "\(s.name)")
            #expect(try PlanetSystemDocument.decode(doc.encoded()).system == s, "\(s.name)")
        }
        #expect(PlanetSystem.etaCarinae.nebula?.shape == .bipolar, "the Homunculus")
        #expect(PlanetSystem.wr124.nebula == .m167)
        #expect(DocumentFact.rows(for: .wr104).contains { $0.label == "Wind" && $0.value.contains("pinwheel") })
        #expect(StarWind.wr124.hidesSurface && !StarWind.rigel.hidesSurface)
    }

    @Test func outburstsAreRareAndBounded() {
        let w = StarWind.etaCarinae
        let samples = stride(from: 0.0, to: 600, by: 0.25).map { w.outburst(seconds: $0) }
        #expect(samples.max()! > 0.9 && samples.max()! <= 1)
        let active = Double(samples.filter { $0 > 0.05 }.count) / Double(samples.count)
        #expect(active > 0.05 && active < 0.6, "outbursts come and go (\(active))")
        #expect(StarWind.rigel.outburst(seconds: 100) == 0)
    }

    @Test func unknownKindStillLoads() throws {
        let w = try JSONDecoder().decode(StarWind.self, from: Data(#"{"kind":"hypergiant","density":0.5}"#.utf8))
        #expect(w.kind == .blueSupergiant && w.density == 0.5)
        #expect(StellarStage(rawValue: "supergiant") == .supergiant)
    }

    @MainActor @Test func windsChangeTheLook() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../builds/massive-shots")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func render(_ s: PlanetSystem, wind: Bool) throws -> CGImage {
            let r = try StarSurfaceRenderer(device: device)
            r.style = .realistic
            var sys = s
            if !wind { sys.starWind = nil }
            r.apply(sys)
            r.camera.distanceRadii = s.starWind.map { min($0.extentRadii * 2.2, 40) } ?? 4.5
            r.time = 5
            if wind { try r.capturePNG(to: dir.appendingPathComponent("\(SystemBody.slug(s.name)).png"), width: 400, height: 400) }
            return try r.capture(width: 96, height: 96)
        }
        // WR 124: the hidden core has no sharp edge (low contrast across the limb).
        let wr = try render(.wr124, wind: true), bare = try render(.wr124, wind: false)
        #expect(edge(wr) < edge(bare) * 0.8, "wind softens the edge: \(edge(wr)) vs \(edge(bare))")
        // WR 104: the pinwheel puts light far outside the star.
        let pw = try render(.wr104, wind: true), pwBare = try render(.wr104, wind: false)
        #expect(outer(pw) > outer(pwBare) + 0.01, "pinwheel dust: \(outer(pw)) vs \(outer(pwBare))")
        for s in [PlanetSystem.betelgeuseSupergiant, .antares, .rigel, .etaCarinae] { _ = try render(s, wind: true) }
    }

    /// Largest luminance step between neighbours along the middle row.
    func edge(_ img: CGImage) -> Double {
        (1..<img.width).map { abs(lum(img, $0, img.height / 2) - lum(img, $0 - 1, img.height / 2)) }.max() ?? 0
    }

    /// Mean luminance of a ring at 60–90 % of the half-width.
    func outer(_ img: CGImage) -> Double {
        var sum = 0.0, n = 0.0
        let c = Double(img.width) / 2
        for y in 0..<img.height { for x in 0..<img.width {
            let r = ((Double(x) - c) * (Double(x) - c) + (Double(y) - c) * (Double(y) - c)).squareRoot() / c
            if r > 0.6 && r < 0.9 { sum += lum(img, x, y); n += 1 }
        } }
        return sum / max(n, 1)
    }

    func lum(_ img: CGImage, _ x: Int, _ y: Int) -> Double {
        guard let data = img.dataProvider?.data, let p = CFDataGetBytePtr(data) else { return 0 }
        let o = y * img.bytesPerRow + x * 4
        let sum = Int(p[o]) + Int(p[o + 1]) + Int(p[o + 2])
        return Double(sum) / 765
    }
}
