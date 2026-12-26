import CoreGraphics
import Foundation
import Metal
import Testing
import simd
@testable import PlanetCore
@_spi(Diagnostics) @testable import PlanetRender

/// #24: shared HDR pipeline, occlusion-aware bloom, host ownership.
@Suite @MainActor struct HDRBloomTests {
    static func luminance(_ img: CGImage, around p: CGPoint, radius: Int) -> Double {
        let w = img.width, h = img.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        var sum = 0.0, n = 0.0
        for y in max(0, Int(p.y) - radius)..<min(h, Int(p.y) + radius) {
            for x in max(0, Int(p.x) - radius)..<min(w, Int(p.x) + radius) {
                let i = (y * w + x) * 4
                sum += Double(px[i]) + Double(px[i + 1]) + Double(px[i + 2]); n += 3
            }
        }
        return sum / max(n, 1)
    }

    /// A lone star, framed close so its bloom is large on screen.
    func starOnly() throws -> SystemRenderer? {
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        let r = try SystemRenderer(device: device, system: PlanetSystem(name: "Star", bodies: []), mapWidth: 64)
        r.camera.distance = 18; r.camera.pitch = 0
        r.advance(dt: 0)
        return r
    }

    @Test func bloomBrightensAroundTheStarOnly() throws {
        guard let r = try starOnly() else { return }
        let (w, h) = (640, 400)
        let centre = CGPoint(x: w / 2, y: h / 2)
        r.presentation = .off
        let off = try r.capture(width: w, height: h).image
        r.presentation = .standard
        let on = try r.capture(width: w, height: h).image
        // Ring well outside the drawn halo: bloom adds light there.
        let ring = CGPoint(x: centre.x + 110, y: centre.y)
        #expect(Self.luminance(on, around: ring, radius: 6) > Self.luminance(off, around: ring, radius: 6) + 1)
        // Far corner stays black either way.
        #expect(Self.luminance(on, around: CGPoint(x: 4, y: 4), radius: 3) < 2)
    }

    /// Bloom comes from the composited scene: a planet in front of the star
    /// removes the star's bloom, not just its disc.
    @Test func occludedStarHasNoBloom() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let (w, h) = (640, 400)
        func frame(blocked: Bool) throws -> CGImage {
            // A giant planet between the camera and the star.
            var b = SystemBody(id: "p", spec: .preset(FABCode("TFA")!), orbitAU: 0.3)
            b.spec.radiusKm = 69_911
            let s = PlanetSystem(name: "Transit", bodies: blocked ? [b] : [])
            let r = try SystemRenderer(device: device, system: s, mapWidth: 64)
            r.showOrbits = false
            let p = blocked ? SystemLayout.position(of: b, in: s, years: 0) : SIMD3(SystemLayout.orbitRadius(au: 0.3), 0, 0)
            // Camera on the far side of the planet, looking at the star through it.
            r.camera.yaw = atan2(p.z, p.x); r.camera.pitch = 0
            r.camera.distance = simd_length(p) + 2.5
            r.camera.target = .zero
            r.presentation = .standard
            return try r.capture(width: w, height: h).image
        }
        let open = try frame(blocked: false), shut = try frame(blocked: true)
        let mid = CGPoint(x: w / 2, y: h / 2)
        // The planet really is in front of the star (disc hidden)...
        #expect(Self.luminance(shut, around: mid, radius: 4) < Self.luminance(open, around: mid, radius: 4) * 0.5)
        // ...and the bloom beside it goes too.
        let near = CGPoint(x: w / 2 + 120, y: h / 2)
        #expect(Self.luminance(shut, around: near, radius: 6) < Self.luminance(open, around: near, radius: 6) * 0.5)
    }

    @Test func exposureScalesTheImage() throws {
        guard let r = try starOnly() else { return }
        r.presentation = PresentationSettings(exposureEV: -3, bloomEnabled: false)
        let dark = try r.capture(width: 320, height: 200).image
        r.presentation = PresentationSettings(exposureEV: 0, bloomEnabled: false)
        let ref = try r.capture(width: 320, height: 200).image
        let p = CGPoint(x: 160 + 30, y: 100)
        #expect(Self.luminance(dark, around: p, radius: 3) < Self.luminance(ref, around: p, radius: 3))
    }

    /// `.linearHDR` gives the host scene × exposure (+ bloom) without tone
    /// mapping: the star core exceeds 1.0 in a float target.
    @Test func linearHostOutputIsNotToneMapped() throws {
        guard let r = try starOnly() else { return }
        let device = r.device, (w, h) = (320, 200)
        try r.prepareHost(format: RenderTargetFormat(color: .rgba16Float, depth: .depth32Float, sampleCount: 1))
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: w, height: h, mipmapped: false)
        d.usage = [.renderTarget]; d.storageMode = .shared
        let t = try #require(device.makeTexture(descriptor: d))
        func run(_ out: HDROutput) throws -> Float {
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = t
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
            pass.colorAttachments[0].storeAction = .store
            let q = device.makeCommandQueue()!, cmd = q.makeCommandBuffer()!
            try r.encode(into: cmd, pass: pass, size: CGSize(width: w, height: h), options: HostFrameOptions(output: out))
            cmd.commit(); cmd.waitUntilCompleted()
            var px = [Float16](repeating: 0, count: 4)
            t.getBytes(&px, bytesPerRow: w * 8, from: MTLRegionMake2D(w / 2, h / 2, 1, 1), mipmapLevel: 0)
            return Float(px[0])
        }
        #expect(try run(.linearHDR) > 1.5)
        #expect(try run(.planetKitTonemapped) <= 1.0)
    }

    /// Off and fixed exposure are deterministic (tests, thumbnails).
    @Test func offModeIsDeterministic() throws {
        guard let r = try starOnly() else { return }
        r.presentation = .off
        let a = try r.capture(width: 160, height: 100).image, b = try r.capture(width: 160, height: 100).image
        #expect(a.dataProvider?.data == b.dataProvider?.data)
    }

    /// Bloom levels follow quality and radius.
    @Test func bloomLevels() {
        let size = CGSize(width: 2560, height: 1600)
        #expect(PresentationSettings.standard.levels(for: size) > PresentationSettings(quality: .low).levels(for: size) - 1)
        #expect(PresentationSettings(quality: .low).levels(for: size) <= 4)
        #expect(!PresentationSettings.off.bloomActive)
    }
}
