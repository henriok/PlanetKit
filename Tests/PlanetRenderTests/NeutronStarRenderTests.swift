import CoreGraphics
import Foundation
import ImageIO
import Metal
import PlanetCore
@_spi(Diagnostics) @testable import PlanetRender
import Testing

/// #75 step 2: neutron star renderer smoke test and contact sheet.
@Suite struct NeutronStarRenderTests {
    @MainActor @Test func rendersPresetsWithALensedSurfaceAndBeams() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let r = try NeutronStarRenderer(device: device)
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../builds/ns-shots")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (name, ns, t) in [("vela", NeutronStarSystem.vela, 0.0), ("magnetar", .magnetar, 0.0),
                              ("magnetar-flare", .magnetar, 12.4), ("msp", .millisecondBinary, 0.0)] {
            r.star = ns
            r.camera = NeutronStarCamera()
            r.camera.pitch = 0.25
            r.time = t
            r.spinTimeScale = 0
            try r.capturePNG(to: dir.appendingPathComponent("\(name).png"), width: 480, height: 360)
            let img = try r.capture(width: 160, height: 120)
            let centre = luminance(img, x: 80, y: 60), corner = luminance(img, x: 4, y: 4)
            #expect(centre > corner + 0.2, "\(name): star brighter than sky (\(centre) vs \(corner))")
        }
        // Spin moves the beams: frames at different phases differ.
        r.star = .vela
        r.spinTimeScale = 1
        let a = try r.capture(width: 96, height: 72)
        r.advance(dt: r.star.displaySpinPeriodSeconds * 0.25)
        let b = try r.capture(width: 96, height: 72)
        #expect(a.dataProvider?.data as Data? != b.dataProvider?.data as Data?)
    }

    @MainActor @Test func snapshotsAndSystemView() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../builds/ns-shots")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for s in [PlanetSystem.velaPulsar, .psrB1257] {
            let img = try DocumentSnapshot.render(system: s, width: 320, height: 240, device: device)
            #expect(img.width == 320)
            let url = dir.appendingPathComponent("snap-\(SystemBody.slug(s.name)).png")
            if let d = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) {
                CGImageDestinationAddImage(d, img, nil); CGImageDestinationFinalize(d)
            }
        }
        // The central point pulses in the system view.
        let r = try SystemRenderer(device: device, system: .psrB1257, mapWidth: 64)
        r.presentation = .off
        r.frameSystem()
        let ns = PlanetSystem.psrB1257.neutronStar!
        let phases = (0..<200).map { Double($0) / 200 }
        let on = phases.max { ns.pulseIntensity(phase: $0) < ns.pulseIntensity(phase: $1) }!
        let off = phases.min { ns.pulseIntensity(phase: $0) < ns.pulseIntensity(phase: $1) }!
        r.variabilityTime = on * ns.displaySpinPeriodSeconds
        let bright = try r.capture(width: 96, height: 72).image
        r.variabilityTime = off * ns.displaySpinPeriodSeconds
        let dim = try r.capture(width: 96, height: 72).image
        #expect(luminance(bright, x: 48, y: 36) > luminance(dim, x: 48, y: 36))
    }

    func luminance(_ img: CGImage, x: Int, y: Int) -> Double {
        guard let data = img.dataProvider?.data, let p = CFDataGetBytePtr(data) else { return 0 }
        let o = y * img.bytesPerRow + x * 4
        let sum = Int(p[o]) + Int(p[o + 1]) + Int(p[o + 2])
        return Double(sum) / 765
    }
}
