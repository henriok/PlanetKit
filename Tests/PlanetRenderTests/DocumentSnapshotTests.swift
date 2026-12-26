import CoreGraphics
import Foundation
import ImageIO
import Metal
import PlanetCore
@_spi(Diagnostics) import PlanetRender
import Testing

private let examples = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("docs/examples")

private func savePNG(_ img: CGImage, _ url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, img, nil)
    CGImageDestinationFinalize(dest)
}

/// Share of pixels brighter than black space.
private func litFraction(_ img: CGImage) -> Double {
    let w = img.width, h = img.height
    var px = [UInt8](repeating: 0, count: w * h * 4)
    let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
    var lit = 0
    for i in 0..<(w * h) where Int(px[i * 4]) + Int(px[i * 4 + 1]) + Int(px[i * 4 + 2]) > 30 { lit += 1 }
    return Double(lit) / Double(w * h)
}

@Suite("Document snapshots (Quick Look)")
@MainActor
struct DocumentSnapshotTests {
    @Test func decodesBothFormats() throws {
        let planet = try PlanetFileContent.read(from: examples.appendingPathComponent("super-earth.planet"))
        guard case .planet = planet else { Issue.record("expected a planet"); return }
        #expect(planet.facts.contains { $0.label == "Radius" })
        let system = try PlanetFileContent.read(from: examples.appendingPathComponent("pluto-charon.planetsystem"))
        guard case .system(let s) = system else { Issue.record("expected a system"); return }
        #expect(system.facts.contains { $0.label == "Pairs" })
        #expect(DocumentFact.bodyList(for: s).count == s.bodies.count)
        #expect(throws: PlanetFileContent.LoadError.self) { try PlanetFileContent.decode(Data(#"{"format":"x"}"#.utf8)) }
    }

    @Test func blackHoleFacts() throws {
        let c = try PlanetFileContent.read(from: examples.appendingPathComponent("gaia-bh1.planetsystem"))
        #expect(c.facts.contains { $0.label == "Black hole" })
        #expect(c.facts.contains { $0.label == "Companion" })
    }

    @Test(arguments: ["super-earth.planet", "pluto-charon.planetsystem", "gaia-bh1.planetsystem"])
    func rendersEveryExample(_ file: String) throws {
        guard MTLCreateSystemDefaultDevice() != nil else { return }
        let url = examples.appendingPathComponent(file)
        let t0 = Date()
        // Planet previews simulate the full-resolution global layer, slow in debug builds.
        let purpose: DocumentSnapshot.Purpose = file.hasSuffix(".planet") ? .thumbnail : .preview
        let preview = try DocumentSnapshot.render(fileAt: url, width: 320, height: 240, purpose: purpose)
        let t1 = Date()
        #expect(preview.width == 320 && preview.height == 240)
        #expect(litFraction(preview) > 0.01, "\(file) preview is black")
        let thumb = try DocumentSnapshot.render(fileAt: url, width: 128, height: 128, purpose: .thumbnail)
        #expect(litFraction(thumb) > 0.01, "\(file) thumbnail is black")
        if let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] {
            print("snapshot \(file): preview \(Int(t1.timeIntervalSince(t0) * 1000)) ms, thumbnail \(Int(Date().timeIntervalSince(t1) * 1000)) ms")
            try savePNG(preview, URL(fileURLWithPath: dir).appendingPathComponent(file + ".preview.png"))
            try savePNG(thumb, URL(fileURLWithPath: dir).appendingPathComponent(file + ".thumb.png"))
        }
    }

    @Test func rendersGiantAndSolarSystem() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { return }
        let giant = PlanetSpec.preset(try #require(FABCode("JAC")))
        let g = try DocumentSnapshot.render(planet: giant, width: 160, height: 160, purpose: .thumbnail)
        #expect(litFraction(g) > 0.05)
        let s = try DocumentSnapshot.render(system: .sol, width: 320, height: 200)
        #expect(litFraction(s) > 0.001)
    }
}
