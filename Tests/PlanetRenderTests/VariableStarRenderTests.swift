import CoreGraphics
import Foundation
import Metal
import PlanetCore
@testable import PlanetRender
import Testing

/// Phase (0…1) of a variable at which its light peaks / bottoms out.
private func extremes(_ v: StarVariability) -> (max: Double, min: Double) {
    let c = v.lightCurve(samples: 400)
    return (Double(c.indices.max { c[$0] < c[$1] }!) / 400, Double(c.indices.min { c[$0] < c[$1] }!) / 400)
}

/// Close-up: a Cepheid is brighter at maximum, Algol darker in eclipse.
@Test @MainActor func variableStarCloseUp() throws {
    guard let device = MTLCreateSystemDefaultDevice() else { return }
    let r = try StarSurfaceRenderer(device: device)
    for sys in [PlanetSystem.deltaCephei, .algol] {
        r.apply(sys)
        let v = sys.variability!
        let (pMax, pMin) = extremes(v)
        r.time = pMax * v.displayCycleSeconds
        let hi = try r.capture(width: 400, height: 400)
        r.time = pMin * v.displayCycleSeconds
        let lo = try r.capture(width: 400, height: 400)
        let lHi = meanLuma(hi, x0: 0.35, x1: 0.65, y0: 0.35, y1: 0.65)
        let lLo = meanLuma(lo, x0: 0.35, x1: 0.65, y0: 0.35, y1: 0.65)
        print("\(sys.name): max \(lHi) min \(lLo)")
        #expect(lHi > lLo * 1.07, "\(sys.name)")   // tone mapping compresses the bright end
        if let dir = ProcessInfo.processInfo.environment["PLANGEN3_SHOTS"] {
            let slug = SystemBody.slug(sys.name)
            r.time = pMax * v.displayCycleSeconds
            try r.capturePNG(to: URL(fileURLWithPath: dir).appendingPathComponent("star-\(slug)-max.png"), width: 800, height: 800)
            r.time = pMin * v.displayCycleSeconds
            try r.capturePNG(to: URL(fileURLWithPath: dir).appendingPathComponent("star-\(slug)-min.png"), width: 800, height: 800)
        }
    }
}

/// System view: a Mira's planets (none here, so the star itself) dim at minimum.
@Test @MainActor func variableStarSystemView() throws {
    guard let device = MTLCreateSystemDefaultDevice() else { return }
    var sys = PlanetSystem.mira
    sys.bodies = PlanetSystem.sol.bodies.prefix(3).map { $0 }
    let r = try SystemRenderer(device: device, system: sys, mapWidth: 64)
    r.camera.distance = 30
    let v = sys.variability!
    let (pMax, pMin) = extremes(v)
    r.variabilityTime = pMax * v.displayCycleSeconds
    let hi = try r.capture(width: 600, height: 400).image
    r.variabilityTime = pMin * v.displayCycleSeconds
    let lo = try r.capture(width: 600, height: 400).image
    #expect(meanLuma(hi, x0: 0, x1: 1, y0: 0, y1: 1) > meanLuma(lo, x0: 0, x1: 1, y0: 0, y1: 1) * 1.1)
}
