import CoreGraphics
import Foundation
import Metal
import PlanetCore
@_spi(Diagnostics) @testable import PlanetRender
import Testing
import simd

/// Mean linear colour of an image region (fractions of width/height).
private func meanColor(_ image: CGImage, x: ClosedRange<Double>, y: ClosedRange<Double>) -> SIMD3<Double> {
    let w = image.width, h = image.height
    var bytes = [UInt8](repeating: 0, count: w * h * 4)
    let info = CGImageAlphaInfo.noneSkipLast.rawValue
    let ctx = CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info)!
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    var sum = SIMD3<Double>(), n = 0.0
    for py in Int(y.lowerBound * Double(h))..<Int(y.upperBound * Double(h)) {
        for px in Int(x.lowerBound * Double(w))..<Int(x.upperBound * Double(w)) {
            let i = (py * w + px) * 4
            sum += SIMD3(Double(bytes[i]), Double(bytes[i + 1]), Double(bytes[i + 2])) / 255
            n += 1
        }
    }
    return sum / max(n, 1)
}

/// #2: a dim red star gives a dimmer, redder day than the Sun.
@Test @MainActor func trappistDayIsDimAndRed() throws {
    guard let device = MTLCreateSystemDefaultDevice() else { return }
    let base = PlanetSpec.preset(FABCode("FAC")!)
    let system = PlanetSystem(name: "TRAPPIST-1", starTemperatureK: 2566, starRadiusSolar: 0.114,
                              starLuminositySolar: 5.5e-4, starMassSolar: 0.09,
                              bodies: [SystemBody(spec: base, orbitAU: 0.02925)])
    func shot(_ spec: PlanetSpec) throws -> SIMD3<Double> {
        let r = try PlanetRenderer(device: device, spec: spec, globalFieldResolution: SystemRenderer.summaryFieldResolution)
        r.globalLayerEnabled = false
        r.sunDirection = SIMD3(0.6, 0.25, 1)   // day side faces the camera
        r.camera.yaw = .pi / 2; r.camera.pitch = 0.1; r.camera.altitude = 1.6
        try r.prepareOffscreen()
        let img = try r.captureImage(width: 256, height: 256, maxFrames: 20)
        return meanColor(img, x: 0.4...0.6, y: 0.4...0.6)
    }
    let sun = try shot(base)
    let red = try shot(system.spec(of: system.bodies[0]))
    #expect(red.x + red.y + red.z < (sun.x + sun.y + sun.z) * 0.95, "day should be dimmer: \(red) vs \(sun)")
    #expect(red.x / max(red.z, 1e-3) > sun.x / max(sun.z, 1e-3), "day should be redder: \(red) vs \(sun)")
}

@Test func daylightScaleIsMonotoneAndEarthIsOne() {
    #expect(PlanetRenderer.daylightScale(insolation: 1) == 1)
    #expect(PlanetRenderer.daylightScale(insolation: 0.64) < 1)
    #expect(PlanetRenderer.daylightScale(insolation: 6.7) > 1)
}
