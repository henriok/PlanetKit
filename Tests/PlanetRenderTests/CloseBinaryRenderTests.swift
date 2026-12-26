import CoreGraphics
import Foundation
import Metal
import PlanetCore
@_spi(Diagnostics) @testable import PlanetRender
import Testing

/// #113: close binary renderer smoke test and contact sheet.
@Suite struct CloseBinaryRenderTests {
    @MainActor @Test func rendersShapesStreamsAndDisks() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let r = try CloseBinaryRenderer(device: device)
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../builds/cb-shots")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let presets: [(String, CloseBinary)] = [("wuma", .wUMa), ("awuma", .awUMa), ("algol", .algolRoche),
                                                ("betalyr", .betaLyrae), ("spica", .spica)]
        for (name, b) in presets {
            r.binary = b
            r.yaw = -1.3; r.pitch = 0.45
            try r.capturePNG(to: dir.appendingPathComponent("\(name).png"), width: 480, height: 300)
            let img = try r.capture(width: 160, height: 100)
            // The system centre (x = 0.5) is on screen; something bright there.
            var peak = 0.0
            for y in 30..<70 { for x in 40..<120 { peak = max(peak, luminance(img, x: x, y: y)) } }
            #expect(peak > 0.4, "\(name) peak \(peak)")
        }
    }

    func luminance(_ img: CGImage, x: Int, y: Int) -> Double {
        guard let data = img.dataProvider?.data, let p = CFDataGetBytePtr(data) else { return 0 }
        let o = y * img.bytesPerRow + x * 4
        let sum = Int(p[o]) + Int(p[o + 1]) + Int(p[o + 2])
        return Double(sum) / 765
    }
}

extension CloseBinaryRenderTests {
    @MainActor @Test func snapshotAndSystemPulse() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let img = try DocumentSnapshot.render(system: .wUrsaeMajoris, width: 200, height: 120, device: device)
        #expect(img.width == 200)
        let r = try SystemRenderer(device: device, system: .wUrsaeMajoris, mapWidth: 64)
        r.presentation = .off
        r.frameSystem()
        let cycle = CloseBinary.wUMa.displayCycleSeconds
        r.variabilityTime = 0.25 * cycle
        let bright = try r.capture(width: 96, height: 72).image
        r.variabilityTime = 0
        let dim = try r.capture(width: 96, height: 72).image
        #expect(luminance(bright, x: 48, y: 36) > luminance(dim, x: 48, y: 36))
    }
}
