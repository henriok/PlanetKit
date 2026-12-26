import CoreGraphics
import Foundation
import Metal
import PlanetCore
@_spi(Diagnostics) @testable import PlanetRender
import simd
import Testing

/// Surface view (#4): `SkyState` for hosts and the transmittance blend.
@MainActor struct SkyStateTests {
    func renderer() throws -> PlanetRenderer? {
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        let r = try PlanetRenderer(device: device, spec: .preset(try FABCode.parse("FAC").get(), seed: 0x5EED),
                                   globalFieldResolution: 64)
        r.spinSpeed = 0
        return r
    }

    @Test func sunAltitudeAndAzimuthRoundTrip() throws {
        guard let r = try renderer() else { return }
        #expect(r.skyState() == nil, "no sky state in orbit")
        r.surface = SurfaceCamera(latitudeDeg: 35, longitudeDeg: -70)
        for (alt, az) in [(60.0, 90.0), (5, 250), (-12, 10)] {
            r.sunDirection = try #require(r.sunDirection(altitudeDeg: alt, azimuthDeg: az))
            let s = try #require(r.skyState())
            #expect(abs(s.sunAltitudeDeg - alt) < 1e-6 && abs(s.sunAzimuthDeg - az) < 1e-6)
        }
    }

    @Test func celestialToLocalPutsThePoleAtTheLatitude() throws {
        guard let r = try renderer() else { return }
        r.spec.axialTiltDeg = 23.44
        r.time = 12
        r.surface = SurfaceCamera(latitudeDeg: 57.7, longitudeDeg: 12)
        let s = try #require(r.skyState())
        // The planet's north pole stands due north at an altitude equal to the latitude.
        let pole = r.worldDirection(of: GeoCoordinate(latitudeDeg: 90, longitudeDeg: 0))
        let h = s.horizontal(ofHostDirection: pole)
        #expect(abs(h.altitudeDeg - 57.7) < 1e-3)
        #expect(min(h.azimuthDeg, 360 - h.azimuthDeg) < 1e-3)
        // A host frame rotated by q sees the same sky for directions rotated by q⁻¹.
        let q = simd_quatd(angle: 0.7, axis: simd_normalize(SIMD3(1, 2, 3)))
        let s2 = try #require(r.skyState(hostToOrbitFrame: q))
        let h2 = s2.horizontal(ofHostDirection: q.inverse.act(pole))
        #expect(abs(h2.altitudeDeg - 57.7) < 1e-3)
    }

    @Test func limitingMagnitudeAndExtinction() throws {
        #expect(SkyState.limitingMagnitude(sunAltitudeDeg: -30, skyBrightness: 1) == 6.5)
        #expect(SkyState.limitingMagnitude(sunAltitudeDeg: 40, skyBrightness: 1) == -4)
        #expect(SkyState.limitingMagnitude(sunAltitudeDeg: 40, skyBrightness: 0) == 6.5, "airless: stars by day")
        let dusk = SkyState.limitingMagnitude(sunAltitudeDeg: -8, skyBrightness: 1)
        #expect(dusk > -4 && dusk < 6.5)
        #expect(abs(SkyState.airmass(altitudeDeg: 90) - 1) < 1e-3)
        #expect(SkyState.airmass(altitudeDeg: 0) > 30)
        guard let r = try renderer() else { return }
        r.surface = SurfaceCamera(latitudeDeg: 20, longitudeDeg: 15)
        r.sunDirection = try #require(r.sunDirection(altitudeDeg: -40, azimuthDeg: 90))
        let night = try #require(r.skyState())
        #expect(night.limitingMagnitude == 6.5)
        #expect(night.isVisible(magnitude: 2, altitudeDeg: 60))
        #expect(!night.isVisible(magnitude: 6.4, altitudeDeg: 2), "faint stars vanish near the horizon")
        #expect(!night.isVisible(magnitude: -1, altitudeDeg: -5), "below the horizon")
    }

    /// A bright host background behind the day sky is dimmed when
    /// `skyTransmittance` is on, and only added to when it is off.
    @Test func skyTransmittanceDimsTheHostBackground() throws {
        guard let r = try renderer() else { return }
        let device = r.device
        try r.prepareHost()
        r.spec.cloudCoverage = 0
        r.surface = SurfaceCamera(latitudeDeg: 20, longitudeDeg: 15, headingDeg: 90, pitchDeg: 2)
        r.sunDirection = try #require(r.sunDirection(altitudeDeg: 30, azimuthDeg: 270))
        func horizonRed(transmit: Bool) throws -> Double {
            let w = 160, h = 100
            func tex(_ f: MTLPixelFormat, ms: Bool, shared: Bool) -> MTLTexture {
                let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: w, height: h, mipmapped: false)
                d.usage = [.renderTarget]; d.storageMode = shared ? .shared : .private
                if ms { d.textureType = .type2DMultisample; d.sampleCount = 4 }
                return device.makeTexture(descriptor: d)!
            }
            let ct = tex(.bgra8Unorm_srgb, ms: true, shared: false), rt = tex(.bgra8Unorm_srgb, ms: false, shared: true)
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = ct; pass.colorAttachments[0].resolveTexture = rt
            pass.colorAttachments[0].loadAction = .clear; pass.colorAttachments[0].storeAction = .multisampleResolve
            pass.colorAttachments[0].clearColor = MTLClearColor(red: 1, green: 0, blue: 0, alpha: 1)
            pass.depthAttachment.texture = tex(.depth32Float, ms: true, shared: false)
            pass.depthAttachment.loadAction = .clear; pass.depthAttachment.storeAction = .dontCare
            // Warm up patches, then measure one frame.
            for _ in 0..<40 {
                let cmd = try #require(device.makeCommandQueue()?.makeCommandBuffer())
                try r.encode(into: cmd, pass: pass, size: CGSize(width: w, height: h),
                             options: HostFrameOptions(skyTransmittance: transmit))
                cmd.commit(); cmd.waitUntilCompleted()
            }
            var px = [UInt8](repeating: 0, count: w * h * 4)
            rt.getBytes(&px, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
            // Sky just above the horizon (rows 25–40 %), BGRA.
            var red = 0.0, n = 0.0
            for y in Int(Double(h) * 0.25)..<Int(Double(h) * 0.4) {
                for x in 0..<w { red += Double(px[(y * w + x) * 4 + 2]); n += 1 }
            }
            return red / n
        }
        let added = try horizonRed(transmit: false), dimmed = try horizonRed(transmit: true)
        #expect(added > 250, "without transmittance the red background shines through: \(added)")
        #expect(dimmed < added - 30, "haze near the horizon hides the background: \(dimmed) vs \(added)")
    }
}
