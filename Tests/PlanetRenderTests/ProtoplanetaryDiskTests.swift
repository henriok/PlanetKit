import CoreGraphics
import Foundation
import Metal
import PlanetCore
@_spi(Diagnostics) @testable import PlanetRender
import Testing

/// #114: young stars with protoplanetary disks.
@Suite struct ProtoplanetaryDiskTests {
    @Test func presetsRoundTripAsVersion4() throws {
        for s in [PlanetSystem.hlTauri, .twHydrae, .transitionDisk] {
            let doc = PlanetSystemDocument(system: s)
            #expect(doc.version == 4)
            #expect(try PlanetSystemDocument.decode(doc.encoded()).system == s, "\(s.name)")
        }
        #expect(DocumentFact.rows(for: .hlTauri).contains { $0.label == "Disk" && $0.value.contains("5 gaps") })
    }

    @Test func gapsAndFlaring() {
        let d = ProtoplanetaryDisk.hlTauri
        #expect(d.surfaceDensity(au: 32) < d.surfaceDensity(au: 37) * 0.4, "gap at 32 AU")
        #expect(d.surfaceDensity(au: 0.5) == 0 && d.surfaceDensity(au: 200) == 0)
        // Flared: H/R grows outward.
        #expect(d.scaleHeight(au: 100) / 100 > d.scaleHeight(au: 10) / 10)
        let f = stride(from: 0.0, to: 60, by: 0.5).map { d.flickerFactor(seconds: $0) }
        #expect(f.min()! > 0.6 && f.max()! < 1.4 && f.max()! - f.min()! > 0.2)
    }

    @MainActor @Test func rendersRingsAndGaps() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../builds/disk-shots")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let r = try ProtoplanetaryDiskRenderer(device: device)
        for s in [PlanetSystem.hlTauri, .twHydrae, .transitionDisk] {
            r.apply(s)
            try r.capturePNG(to: dir.appendingPathComponent("\(SystemBody.slug(s.name)).png"), width: 480, height: 480)
        }
        // Face-on TW Hydrae: the 22 AU gap is darker than the ring outside it.
        r.apply(.twHydrae)
        r.distance = 1.6
        let img = try r.capture(width: 200, height: 200)
        let d = ProtoplanetaryDisk.twHydrae
        // Pixels per outer radius at distance 1.6 with fov 40°: 100 / (1.6 · tan 20°).
        let ppr = 100 / (1.6 * tan(20 * Double.pi / 180))
        func ring(_ au: Double) -> Double {
            let rr = au / d.outerAU * ppr
            var s = 0.0
            for k in 0..<36 {
                let a = Double(k) / 36 * 2 * .pi
                s += lum(img, Int(100 + rr * cos(a)), Int(100 + rr * sin(a)))
            }
            return s / 36
        }
        #expect(ring(22) < ring(29) * 0.85, "gap darker: \(ring(22)) vs \(ring(29))")
        let q = try DocumentSnapshot.render(system: .hlTauri, width: 96, height: 96, device: device)
        #expect(lum(q, 60, 48) > 0.02, "QuickLook shows the disk")
    }

    func lum(_ img: CGImage, _ x: Int, _ y: Int) -> Double {
        guard x >= 0, y >= 0, x < img.width, y < img.height,
              let data = img.dataProvider?.data, let p = CFDataGetBytePtr(data) else { return 0 }
        let o = y * img.bytesPerRow + x * 4
        let sum = Int(p[o]) + Int(p[o + 1]) + Int(p[o + 2])
        return Double(sum) / 765
    }
}
