import CoreGraphics
import Foundation
import Metal
import PlanetCore
@testable @_spi(SurfaceSpike) import PlanetRender
import simd
import Testing

/// Surface view spike (#4): colour bands of the eye-height sky at noon, dusk and
/// midnight, sun extinction, and stars at night. Thresholds are loose on purpose:
/// they catch a broken sky, not small look changes.
@MainActor struct SurfaceSpikeTests {
    struct Band { var r = 0.0, g = 0.0, b = 0.0 }

    func renderer() throws -> PlanetRenderer? {
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        let r = try PlanetRenderer(device: device, spec: .preset(try FABCode.parse("FAC").get(), seed: 0x5EED),
                                   globalFieldResolution: 64)
        try r.prepareOffscreen()
        r.spinSpeed = 0
        return r
    }

    /// Renders with the sun at `sunAlt` (east) and returns pixels of the given image.
    func shot(_ r: PlanetRenderer, sunAlt: Double, pitch: Double) throws -> CGImage {
        r.surfaceSpike = SurfaceSpikeCamera(latitudeDeg: 20, longitudeDeg: 15, headingDeg: 90, pitchDeg: pitch)
        r.sunDirection = try #require(r.spikeSunDirection(altitudeDeg: sunAlt, azimuthDeg: 90))
        return try r.captureImage(width: 320, height: 200, maxFrames: 60)
    }

    func pixels(_ img: CGImage) -> (w: Int, h: Int, px: [UInt8]) {
        let w = img.width, h = img.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        return (w, h, px)
    }

    /// Mean colour of rows between the fractions `y0` and `y1` of the height (0 = top).
    func band(_ img: CGImage, _ y0: Double, _ y1: Double) -> Band {
        let (w, h, px) = pixels(img)
        var s = Band(); var n = 0.0
        for y in Int(y0 * Double(h))..<Int(y1 * Double(h)) {
            for x in 0..<w {
                let i = (y * w + x) * 4
                s.r += Double(px[i]); s.g += Double(px[i + 1]); s.b += Double(px[i + 2]); n += 1
            }
        }
        return Band(r: s.r / n, g: s.g / n, b: s.b / n)
    }

    @Test func noonSkyIsBlueAndBright() throws {
        guard let r = try renderer() else { return }
        let zenith = band(try shot(r, sunAlt: 60, pitch: 5), 0, 0.2)
        #expect(zenith.b > zenith.r * 1.5)
        #expect(zenith.b > 120)
    }

    @Test func duskHorizonIsWarmUnderADarkBlueZenith() throws {
        guard let r = try renderer() else { return }
        let img = try shot(r, sunAlt: -3, pitch: 2)
        let top = band(img, 0, 0.1), horizon = band(img, 0.4, 0.5)
        #expect(horizon.r > horizon.b * 1.5, "horizon should glow red-orange")
        #expect(top.b >= top.r, "zenith should stay blue-violet")
        #expect(top.r + top.g + top.b < 90, "zenith should be dark at dusk")
    }

    @Test func midnightSkyIsDarkWithStars() throws {
        guard let r = try renderer() else { return }
        let (w, h, px) = pixels(try shot(r, sunAlt: -40, pitch: 20))
        var stars = 0, sum = 0.0
        for y in 0..<(h / 2) {
            for x in 0..<w {
                let i = (y * w + x) * 4
                let v = Int(px[i]) + Int(px[i + 1]) + Int(px[i + 2])
                sum += Double(v); if v > 120 { stars += 1 }
            }
        }
        #expect(sum / Double(w * h / 2) < 15, "night sky should be dark")
        #expect(stars > 10, "stars should be visible")
    }

    @Test func sunIsReddenedNearTheHorizonAndHiddenBelowIt() throws {
        guard let r = try renderer() else { return }
        r.surfaceSpike = SurfaceSpikeCamera(latitudeDeg: 20, longitudeDeg: 15)
        r.sunDirection = try #require(r.spikeSunDirection(altitudeDeg: 60, azimuthDeg: 90))
        let high = r.spikeSunTransmittance
        r.sunDirection = try #require(r.spikeSunDirection(altitudeDeg: 2, azimuthDeg: 90))
        let low = r.spikeSunTransmittance
        r.sunDirection = try #require(r.spikeSunDirection(altitudeDeg: -3, azimuthDeg: 90))
        let below = r.spikeSunTransmittance
        #expect(high.x > 0.8 && high.z > 0.6)
        #expect(low.x < high.x && low.x > low.z * 10, "low sun is dimmer and red")
        #expect(below == .zero)
    }
}
