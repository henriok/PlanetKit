import CoreGraphics
import Foundation
import Metal
import PlanetCore
@testable import PlanetRender
import simd
import Testing

/// Luminance (0…255) of an image, as a flat row-major array.
private func luminance(_ image: CGImage) -> (w: Int, h: Int, l: [Double]) {
    let w = image.width, h = image.height
    var px = [UInt8](repeating: 0, count: w * h * 4)
    let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    let l = (0..<(w * h)).map { i in
        0.2126 * Double(px[i * 4]) + 0.7152 * Double(px[i * 4 + 1]) + 0.0722 * Double(px[i * 4 + 2])
    }
    return (w, h, l)
}

private func mean(_ l: [Double]) -> Double { l.reduce(0, +) / Double(max(l.count, 1)) }

/// Mean luminance of a centred square covering `fraction` of the shorter side.
private func centreMean(_ img: (w: Int, h: Int, l: [Double]), fraction: Double) -> Double {
    let half = Int(Double(min(img.w, img.h)) * fraction / 2)
    var s = 0.0, n = 0
    for y in (img.h / 2 - half)..<(img.h / 2 + half) {
        for x in (img.w / 2 - half)..<(img.w / 2 + half) { s += img.l[y * img.w + x]; n += 1 }
    }
    return s / Double(max(n, 1))
}

@MainActor private func renderer(_ preset: BlackHoleSystemPreset = .isolated) throws -> BlackHoleRenderer? {
    guard let device = MTLCreateSystemDefaultDevice() else { return nil }
    let r = try BlackHoleRenderer(device: device)
    preset.apply(to: r)
    r.syncRadiusToMass()
    r.presentation = .off
    return r
}

/// The shadow: with no disk the centre is black (captured rays), while the
/// lensed star field around it is not. At 28 Rs with a 50° field the shadow
/// (b ≈ 2.6 Rs) spans about 12 % of the frame height.
@Test @MainActor func shadowIsDarkAndSkyIsNot() throws {
    guard let r = try renderer() else { return }
    r.showAccretionDisk = false
    r.camera.distanceRs = 28
    let img = luminance(try r.capture(width: 320, height: 320).image)
    #expect(centreMean(img, fraction: 0.05) < 3, "centre should be inside the shadow")
    #expect(mean(img.l) > 3, "star field should be visible around the shadow")
}

/// The accretion disk adds a lot of light, and switching it off removes it.
@Test @MainActor func accretionDiskCanBeSwitchedOff() throws {
    guard let r = try renderer() else { return }
    r.camera.distanceRs = 28; r.camera.pitch = 0.12
    r.showAccretionDisk = true
    let on = mean(luminance(try r.capture(width: 256, height: 160).image).l)
    r.showAccretionDisk = false
    let off = mean(luminance(try r.capture(width: 256, height: 160).image).l)
    #expect(on > off * 1.5, "disk on \(on) should be much brighter than off \(off)")
}

@Test func eggletonRocheLobeRatio() {
    // Eggleton (1983): r_L/a = 0.3789 for q = 1, 0.2068 for q = 0.1.
    #expect(abs(BlackHoleCompanionConfig.rocheLobeRadiusRatio(massRatio: 1.0) - 0.3789) < 0.001)
    #expect(abs(BlackHoleCompanionConfig.rocheLobeRadiusRatio(massRatio: 0.1) - 0.2068) < 0.001)
    #expect(BlackHoleCompanionConfig.rocheLobeRadiusRatio(massRatio: 0) == 0)
}

/// A companion just behind the hole is lensed into the image; with it
/// switched off (same disk state, same camera) that light is gone.
@Test @MainActor func companionBehindTheHoleIsLensedIntoView() throws {
    guard let r = try renderer(.gaiaBH1Like) else { return }
    r.camera.distanceRs = 40; r.camera.pitch = 0.08
    r.placeCompanionBehindHole(offsetRadians: 0.035)
    let with = luminance(try r.capture(width: 320, height: 200).image)
    r.companion?.enabled = false
    let without = luminance(try r.capture(width: 320, height: 200).image)
    let newlyBright = zip(with.l, without.l).filter { $0 > 140 && $1 < 90 }.count
    #expect(newlyBright > 50, "lensed companion should add bright pixels, got \(newlyBright)")
}

/// Placing the companion behind the hole puts it on the far side, along the
/// line of sight.
@Test @MainActor func placeCompanionBehindHoleFacesAwayFromTheCamera() throws {
    guard let r = try renderer(.gaiaBH1Like) else { return }
    r.placeCompanionBehindHole()
    let p = r.frameParams(size: CGSize(width: 100, height: 100))
    let cam = p.camPos, comp = p.companionPos
    let cosAngle = simd_dot(simd_normalize(cam), simd_normalize(comp))
    #expect(p.showCompanion == 1)
    #expect(cosAngle < -0.9, "companion should be opposite the camera, cos = \(cosAngle)")
}

/// #39 point 1: with `orbitTimeScale = 0` the lensing alignment survives a
/// live view, while the disk animation keeps running; at scale 1 it drifts.
@Test @MainActor func pausedOrbitKeepsTheLensingAlignment() throws {
    guard let r = try renderer(.cygnusX1Like) else { return }
    // Companion position in Rs (scene units are tiny at the default scale).
    func posRs() -> SIMD3<Float> { r.frameParams(size: CGSize(width: 100, height: 100)).companionPos / r.schwarzschildRadius }
    r.placeCompanionBehindHole()
    let before = posRs()
    r.orbitTimeScale = 0
    for _ in 0..<600 { r.advance(dt: 1.0 / 60) }   // ten seconds at 60 fps
    #expect(simd_distance(posRs(), before) < 0.01, "paused orbit should not move")
    #expect(r.time > 9.9, "disk animation should keep running")
    r.orbitTimeScale = 1
    r.advance(dt: 1)   // about 1/6 of the ~6 s display period
    #expect(simd_distance(posRs(), before) > 10, "running orbit should move")
    // The clock can also be set directly.
    r.orbitTime = 0
    #expect(r.orbitTime == 0)
}

/// #39 point 2: switching presets leaves nothing over, and `reset()` restores
/// a new renderer's state.
@Test @MainActor func presetsAreCompleteAndResetRestoresDefaults() throws {
    guard let device = MTLCreateSystemDefaultDevice() else { return }
    let fresh = try BlackHoleRenderer(device: device)
    let r = try BlackHoleRenderer(device: device)
    BlackHoleSystemPreset.gaiaBH1Like.apply(to: r)
    BlackHoleSystemPreset.isolated.apply(to: r)
    #expect(r.system == .isolated)
    #expect(r.massSolar == 10 && r.diskInclinationDeg == 17 && r.showAccretionDisk && r.companion == nil)
    #expect(abs(r.schwarzschildRadius - Float(2.95 * 10 / 1e6)) < 1e-9, "radius follows the preset mass")

    BlackHoleSystemPreset.rocheOverflowLike.apply(to: r)
    r.camera.distanceRs = 90; r.orbitTimeScale = 0; r.advance(dt: 3)
    r.reset()
    #expect(r.system == fresh.system)
    #expect(r.camera.distanceRs == fresh.camera.distanceRs && r.camera.yaw == fresh.camera.yaw)
    #expect(r.orbitTime == 0 && r.time == 0 && r.orbitTimeScale == 1)
}

/// #39 point 4: the Cygnus X-1 preset matches Miller-Jones et al. (2021).
@Test func cygnusX1MassesMatchThePublishedValues() {
    let s = BlackHoleSystem.cygnusX1Like
    #expect(s.massSolar == 21)
    #expect(s.companion?.massSolar == 41)
}
