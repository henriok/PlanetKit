import CoreGraphics
import Foundation
import ImageIO
import Metal
import PlanetCore
@_spi(Diagnostics) @testable import PlanetRender
import Testing

/// Mean chromaticity (r, g, b over their sum) of the pixels in a centred
/// box, ignoring near-black ones.
private func chroma(_ img: CGImage, box: Double = 0.06) -> SIMD3<Double> {
    let w = img.width, h = img.height
    var px = [UInt8](repeating: 0, count: w * h * 4)
    let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
    var s = SIMD3<Double>(0, 0, 0)
    let r = Int(box * Double(min(w, h)))
    for y in (h / 2 - r)..<(h / 2 + r) { for x in (w / 2 - r)..<(w / 2 + r) {
        let i = (y * w + x) * 4
        let c = SIMD3<Double>(Double(px[i]), Double(px[i + 1]), Double(px[i + 2]))
        if c.sum() > 30 { s += c }
    } }
    return s / max(s.sum(), 1)
}

/// The three star looks (system view, realistic and cinematic close-ups)
/// share one display colour, so the same star reads as the same star: the
/// disc's hue agrees between views, and cool/hot stars order the same way.
@Test @MainActor func starColourAgreesAcrossViews() throws {
    guard let device = MTLCreateSystemDefaultDevice() else { return }
    let dir = ProcessInfo.processInfo.environment["PLANGEN3_SHOTS"].map { URL(fileURLWithPath: $0) }
    var redness: [[Double]] = []
    for k: Float in [3400, 5772, 9500] {
        var sys = PlanetSystem.sol
        sys.starTemperatureK = k
        sys.bodies = []
        let s = try SystemRenderer(device: device, system: sys, mapWidth: 64)
        s.presentation = .standard
        s.camera.distance = 12; s.camera.pitch = 0
        let sysImg = try s.capture(width: 300, height: 300).image
        let star = try StarSurfaceRenderer(device: device)
        star.temperatureK = k
        star.camera.distanceRadii = 4.5
        var views = [("systemview", sysImg)]
        for style in StarRenderStyle.allCases {
            star.style = style
            views.append((style.rawValue, try star.capture(width: 300, height: 300)))
        }
        let cs = views.map { chroma($0.1) }
        let rb = cs.map { $0.x - $0.z }
        print("T \(k): " + zip(views, rb).map { "\($0.0.0) r−b \(String(format: "%.3f", $0.1))" }.joined(separator: ", "))
        // Same hue direction in all three views, within a modest spread.
        #expect((rb.max()! - rb.min()!) < 0.12, "T \(k): views disagree \(rb)")
        redness.append(rb)
        if let dir {
            for (name, img) in views {
                let url = dir.appendingPathComponent("colour-\(Int(k))-\(name).png")
                let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
                CGImageDestinationAddImage(dest, img, nil); CGImageDestinationFinalize(dest)
            }
        }
    }
    // Every view orders M (redder) > G > A (bluer).
    for v in 0..<redness[0].count {
        #expect(redness[0][v] > redness[1][v] && redness[1][v] > redness[2][v], "view \(v) ordering")
    }
    // The Sun is yellow-white in every view: warmer than neutral, not orange-red.
    for v in redness[1] { #expect(v > 0.02 && v < 0.2, "Sun hue \(v)") }
}
