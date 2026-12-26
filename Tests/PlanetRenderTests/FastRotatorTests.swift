import CoreGraphics
import Foundation
import Metal
import PlanetCore
@_spi(Diagnostics) @testable import PlanetRender
import Testing

/// #112: Roche flattening and von Zeipel gravity darkening.
@Test func fastRotatorsAreFlattenedAndGravityDarkened() {
    #expect(StarSurface.oblateness(0) == 1)
    #expect(abs(StarSurface.oblateness(1) - 1.5) < 1e-6, "break-up: Re = 1.5 Rp")
    let vega = StarSurface(convective: false, rotationFraction: 0.9)
    #expect(vega.oblateness > 1.15 && vega.oblateness < 1.3, "Vega ≈ 1.23")
    #expect(vega.gravityDarkening(latitude: .pi / 2) > 0.999, "pole is the reference")
    let eq = vega.gravityDarkening(latitude: 0)
    #expect(eq > 0.6 && eq < 0.85, "Vega's equator is ~25 % cooler, got \(eq)")
    #expect(StarSurface(rotationFraction: 5).rotationFraction == StarSurface.maxRotationFraction)
    #expect(StarSurface().gravityDarkening(latitude: 0) == 1)
}

/// Round stars write no new key; older files load as round stars.
@Test func rotationFractionIsBackwardCompatible() throws {
    let round = StarSurface.typical(temperatureK: 5772)
    let json = String(decoding: try JSONEncoder().encode(round), as: UTF8.self)
    #expect(!json.contains("rotationFraction"))
    let fast = StarSurface(convective: false, rotationFraction: 0.9)
    #expect(try JSONDecoder().decode(StarSurface.self, from: JSONEncoder().encode(fast)) == fast)
    #expect(try JSONDecoder().decode(StarSurface.self, from: Data(json.utf8)).rotationFraction == 0)
}

/// Giants: far larger, fewer cells than the Sun, and quieter.
@Test func giantsHaveLargeCellsAndQuietSurfaces() {
    let sun = StarSurface.typical(temperatureK: 5772)
    let arcturus = StarSurface.typical(temperatureK: 4286, radiusSolar: 25.4)
    let big = StarSurface.typical(temperatureK: 3600, radiusSolar: 700)
    #expect(arcturus.granulationScale > 9 && arcturus.granulationScale < 13)
    #expect(big.granulationScale == StarSurface.maxGranulationScale)
    #expect(arcturus.flareRate == 0 && arcturus.activity < sun.activity)
    #expect(StarSurface.typical(temperatureK: 5772, radiusSolar: 1).granulationScale == 1)
}

/// The rendered fast rotator is wider than tall and brighter at the poles
/// than at the equator (seen equator-on).
@MainActor @Test func fastRotatorRendersOblateWithBrightPoles() throws {
    guard let d = MTLCreateSystemDefaultDevice() else { return }
    let r = try StarSurfaceRenderer(device: d)
    r.temperatureK = 8000
    r.surface = StarSurface(activity: 0, convective: false, flareRate: 0, rotationFraction: 0.9)
    r.presentation = .off
    r.style = .realistic
    r.camera.pitch = 0; r.camera.yaw = 0; r.camera.distanceRadii = 4
    let img = try r.capture(width: 256, height: 256)
    var px = [UInt8](repeating: 0, count: 256 * 256 * 4)
    let ctx = try #require(CGContext(data: &px, width: 256, height: 256, bitsPerComponent: 8, bytesPerRow: 1024,
                                     space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: 256, height: 256))
    func l(_ x: Int, _ y: Int) -> Double {
        let i = (y * 256 + x) * 4
        return 0.2126 * Double(px[i]) + 0.7152 * Double(px[i + 1]) + 0.0722 * Double(px[i + 2])
    }
    // Extent of the bright disc along the middle row and column.
    let row = (0..<256).filter { l($0, 128) > 40 }.count
    let col = (0..<256).filter { l(128, $0) > 40 }.count
    #expect(Double(row) / Double(col) > 1.12, "width \(row) / height \(col)")
    // Polar cap brighter than the equatorial limb, same distance from centre.
    let half = col / 2
    let pole = l(128, 128 - half * 7 / 10), equator = l(128 + half * 7 / 10, 128)
    #expect(pole > equator, "pole \(pole) vs equator \(equator)")
}
