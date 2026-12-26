import CoreGraphics
import Foundation
import Metal
import PlanetCore
@_spi(Diagnostics) @testable import PlanetRender
import Testing
import simd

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
        r.camera.yaw = 0; r.camera.pitch = 0   // Algol's eclipses are seen along +z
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

/// Algol's companion is drawn: at primary eclipse it covers part of the
/// primary (a darker, redder patch), at quadrature it sits beside it.
@Test @MainActor func algolCompanionIsDrawn() throws {
    guard let device = MTLCreateSystemDefaultDevice() else { return }
    let v = StarVariability.algol
    #expect(v.hasCompanion)
    // Phase 0: between primary and viewer (+z); impact a·|cos i| < 1 + r → partial eclipse.
    let o = try #require(v.companionOffset(phase: 0))
    #expect(o.z > 4 && abs(o.y) < 1 + v.companionRadiusRatio)
    let r = try StarSurfaceRenderer(device: device)
    r.apply(.algol)
    r.camera.yaw = 0; r.camera.pitch = 0; r.camera.distanceRadii = 16
    r.time = 0
    let eclipse = try r.capture(width: 400, height: 400)
    r.time = 0.25 * v.displayCycleSeconds
    let side = try r.capture(width: 400, height: 400)
    let cE = meanLuma(eclipse, x0: 0.45, x1: 0.55, y0: 0.3, y1: 0.7)
    let cS = meanLuma(side, x0: 0.45, x1: 0.55, y0: 0.3, y1: 0.7)
    print("Algol centre: eclipse \(cE) side \(cS)")
    #expect(cE < cS * 0.9)
    // At quadrature the companion is off to one side: light appears there.
    let right = meanLuma(side, x0: 0.75, x1: 0.95, y0: 0.4, y1: 0.6), left = meanLuma(side, x0: 0.05, x1: 0.25, y0: 0.4, y1: 0.6)
    #expect(max(left, right) > 20)
    if let dir = ProcessInfo.processInfo.environment["PLANGEN3_SHOTS"] {
        let u = URL(fileURLWithPath: dir)
        r.time = 0
        try r.capturePNG(to: u.appendingPathComponent("star-algol-eclipse.png"), width: 900, height: 600)
        r.time = 0.2 * v.displayCycleSeconds
        try r.capturePNG(to: u.appendingPathComponent("star-algol-side.png"), width: 900, height: 600)
    }
}

/// System view: Algol B appears as a second, cooler star beside Algol A.
@Test @MainActor func algolCompanionInSystemView() throws {
    guard let device = MTLCreateSystemDefaultDevice() else { return }
    let r = try SystemRenderer(device: device, system: .algol, mapWidth: 64)
    r.camera.yaw = .pi / 2; r.camera.pitch = 0.3; r.camera.distance = 60
    r.variabilityTime = 0.25 * StarVariability.algol.displayCycleSeconds
    let (pos, radius, color) = try #require(r.companionBillboard(primaryRadius: 2.6))
    #expect(simd_length(pos) > 10 && radius > 3 && color.x > color.z)
    let img = try r.capture(width: 800, height: 500).image
    let left = meanLuma(img, x0: 0.25, x1: 0.42, y0: 0.35, y1: 0.65), right = meanLuma(img, x0: 0.58, x1: 0.75, y0: 0.35, y1: 0.65)
    #expect(max(left, right) > 15)
    if let dir = ProcessInfo.processInfo.environment["PLANGEN3_SHOTS"] {
        try r.capturePNG(to: URL(fileURLWithPath: dir).appendingPathComponent("system-algol.png"), width: 1280, height: 800)
    }
}

/// #54: the System view's eclipse follows the camera. Along the line of
/// sight (+z) the companion covers the primary at phase 0 and the image
/// darkens; from above the orbital plane there is no eclipse.
@Test @MainActor func algolEclipseFollowsTheCamera() throws {
    guard let device = MTLCreateSystemDefaultDevice() else { return }
    let r = try SystemRenderer(device: device, system: .algol, mapWidth: 64)
    let cycle = StarVariability.algol.displayCycleSeconds
    func centre(at phase: Double) throws -> Double {
        r.variabilityTime = phase * cycle
        return meanLuma(try r.capture(width: 400, height: 400).image, x0: 0.4, x1: 0.6, y0: 0.4, y1: 0.6)
    }
    // Camera on +z: yaw π/2, pitch 0.
    r.camera.yaw = .pi / 2; r.camera.pitch = 0; r.camera.distance = 40
    let eclipse = try centre(at: 0), out = try centre(at: 0.25)
    print("Algol +z: eclipse \(eclipse) out \(out), flux \(r.observedStarFlux ?? -1)")
    #expect(eclipse < out * 0.85, "companion covers the primary")
    r.variabilityTime = 0
    #expect(try #require(r.observedStarFlux) < 0.8)
    // Pole-on: the companion never crosses the disc; flux stays ~1.
    r.camera.pitch = 1.5
    r.variabilityTime = 0
    #expect(try #require(r.observedStarFlux) > 0.97)
    let flux = StarVariability.algol.lightCurve(samples: 64, viewDirection: SIMD3(0, 1, 0), primaryTemperatureK: 12_500)
    #expect(flux.min()! > 0.97)
    // Edge-on along +z the computed curve dips deep at 0, shallow at 0.5.
    let los = StarVariability.algol.lightCurve(samples: 64, viewDirection: SIMD3(0, 0, 1), primaryTemperatureK: 12_500)
    #expect(los[0] < 0.75 && los[32] > 0.9 && los[16] > 0.99)
}

/// #55: in the System view the brightest frame of a Cepheid is at the
/// light maximum, not at maximum radius.
@Test @MainActor func cepheidBrightnessFollowsTheLightCurve() throws {
    guard let device = MTLCreateSystemDefaultDevice() else { return }
    let r = try SystemRenderer(device: device, system: .deltaCephei, mapWidth: 64)
    let v = StarVariability.deltaCephei
    var lum: [Double] = []
    for k in 0..<8 {
        r.variabilityTime = Double(k) / 8 * v.displayCycleSeconds
        lum.append(meanLuma(try r.capture(width: 300, height: 300).image, x0: 0, x1: 1, y0: 0, y1: 1))
    }
    let curve = (0..<8).map { v.lightCurve(samples: 8)[$0] }
    print("Cepheid image \(lum.map { Int($0) }) curve \(curve.map { String(format: "%.2f", $0) })")
    #expect(lum.indices.max { lum[$0] < lum[$1] } == curve.indices.max { curve[$0] < curve[$1] })
    #expect(lum.indices.min { lum[$0] < lum[$1] } == curve.indices.min { curve[$0] < curve[$1] })
}
