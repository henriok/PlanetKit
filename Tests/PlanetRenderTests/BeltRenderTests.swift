import CoreGraphics
import Foundation
import Metal
import PlanetCore
@_spi(Diagnostics) @testable import PlanetRender
import Testing
import simd

/// Mean luminance of an image region (fractions of width/height).
func meanLuma(_ img: CGImage, x0: Double, x1: Double, y0: Double, y1: Double) -> Double {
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
        for (name, sys) in [("vega", PlanetSystem.vega), ("beta-pictoris", .betaPictoris), ("epsilon-eridani", .epsilonEridani)] {
            let v = try SystemRenderer(device: device, system: sys, mapWidth: 64)
            v.camera.pitch = name == "beta-pictoris" ? 0.12 : 0.6   // β Pic is seen edge-on from Earth
            try v.capturePNG(to: u.appendingPathComponent("system-\(name).png"), width: 1280, height: 800)
        }
        r.showHabitableZone = true
        r.focus(on: r.system.bodies.firstIndex { $0.spec.name == "Earth" }, distance: 14)
        r.step(seconds: 1)
        try r.capturePNG(to: u.appendingPathComponent("system-earth-hz-marker.png"), width: 1280, height: 800)
    }
}

/// Picking: a point projected from a known AU in the ecliptic reads back as
/// that AU, finds the right belt, and the habitable zone only when shown.
@Test @MainActor func beltAndZonePicking() throws {
    guard let device = MTLCreateSystemDefaultDevice() else { return }
    let r = try SystemRenderer(device: device, system: .solWithBelts, mapWidth: 64)
    r.camera.pitch = 1.0
    r.camera.distance = 120
    let size = CGSize(width: 1000, height: 800)
    let vp = r.viewProjection(size: size)
    func screen(au: Double, angle: Double) -> CGPoint {
        let d = SystemLayout.orbitRadius(au: au)
        let c = vp * SIMD4<Float>(Float(cos(angle) * d), 0, Float(sin(angle) * d), 1)
        return CGPoint(x: (Double(c.x / c.w) * 0.5 + 0.5) * size.width, y: (0.5 - Double(c.y / c.w) * 0.5) * size.height)
    }
    for au in [1.0, 2.7, 40.0] {
        let back = try #require(r.eclipticAU(at: screen(au: au, angle: 2.0), viewSize: size))
        #expect(abs(back - au) / au < 0.03)
    }
    #expect(r.belt(at: screen(au: 2.7, angle: 0.5), viewSize: size) == 0)
    #expect(r.belt(at: screen(au: 40, angle: 0.5), viewSize: size) == 1)
    #expect(r.belt(at: screen(au: 10, angle: 0.5), viewSize: size) == nil)
    #expect(!r.isInHabitableZone(at: screen(au: 1.2, angle: 1), viewSize: size))
    r.showHabitableZone = true
    #expect(r.isInHabitableZone(at: screen(au: 1.2, angle: 1), viewSize: size))
    #expect(!r.isInHabitableZone(at: screen(au: 3, angle: 1), viewSize: size))
    // Earth (1 AU) and Mars (1.52 AU) lie in the conservative zone (0.95–1.68 AU).
    let (_, levels) = r.habitableMarkers(size: size)
    #expect(levels.count == 2 && levels.allSatisfy { $0 == 1 })
    // The host can hide the rings and keep the zone.
    r.showsHabitableMarkers = false
    #expect(r.habitableMarkers(size: size).1.isEmpty)
    #expect(r.isInHabitableZone(at: screen(au: 1.2, angle: 1), viewSize: size))
}
