import CoreGraphics
import Foundation
import Metal
import PlanetCore
@testable import PlanetRender
import Testing

/// Mean luminance of an image region (fractions of width/height).
private func meanLuma(_ img: CGImage, x0: Double, x1: Double, y0: Double, y1: Double) -> Double {
    let w = img.width, h = img.height
    var px = [UInt8](repeating: 0, count: w * h * 4)
    let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
    var sum = 0.0, n = 0
    for y in Int(y0 * Double(h))..<Int(y1 * Double(h)) {
        for x in Int(x0 * Double(w))..<Int(x1 * Double(w)) {
            let i = (y * w + x) * 4
            sum += 0.2126 * Double(px[i]) + 0.7152 * Double(px[i + 1]) + 0.0722 * Double(px[i + 2]); n += 1
        }
    }
    return sum / Double(max(n, 1))
}

/// Belts and the habitable zone add light; turning them off removes it.
@Test @MainActor func beltsAndHabitableZoneRender() throws {
    guard let device = MTLCreateSystemDefaultDevice() else { return }
    let r = try SystemRenderer(device: device, system: .solWithBelts, mapWidth: 64)
    r.showOrbits = false
    r.camera.pitch = 1.2
    r.camera.distance = 90
    r.showBelts = false
    let off = try r.capture(width: 800, height: 600).image
    r.showBelts = true
    let on = try r.capture(width: 800, height: 600, frames: 3)
    print("Belts: GPU \(on.gpuMs) ms/frame")
    // The inner system sits near the centre; compare a band around it.
    let lOff = meanLuma(off, x0: 0.1, x1: 0.9, y0: 0.1, y1: 0.9)
    let lOn = meanLuma(on.image, x0: 0.1, x1: 0.9, y0: 0.1, y1: 0.9)
    #expect(lOn > lOff + 0.3)
    r.showHabitableZone = true
    let hz = try r.capture(width: 800, height: 600).image
    #expect(meanLuma(hz, x0: 0.3, x1: 0.7, y0: 0.3, y1: 0.7) > meanLuma(on.image, x0: 0.3, x1: 0.7, y0: 0.3, y1: 0.7) + 0.3)
    if let dir = ProcessInfo.processInfo.environment["PLANGEN3_SHOTS"] {
        let u = URL(fileURLWithPath: dir)
        r.showOrbits = true
        try r.capturePNG(to: u.appendingPathComponent("system-sol-belts-hz.png"), width: 1280, height: 800)
        r.showHabitableZone = false
        r.camera.pitch = 0.35
        r.camera.distance = 45
        try r.capturePNG(to: u.appendingPathComponent("system-sol-mainbelt.png"), width: 1280, height: 800)
        r.camera.distance = 200
        try r.capturePNG(to: u.appendingPathComponent("system-sol-kuiper.png"), width: 1280, height: 800)
        let f = try SystemRenderer(device: device, system: .fomalhaut, mapWidth: 64)
        f.camera.pitch = 0.6
        f.showHabitableZone = true
        try f.capturePNG(to: u.appendingPathComponent("system-fomalhaut.png"), width: 1280, height: 800)
    }
}
