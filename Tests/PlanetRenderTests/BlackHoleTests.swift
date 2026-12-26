import CoreGraphics
import Foundation
import Metal
import PlanetCore
@_spi(Diagnostics) @testable import PlanetRender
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

/// #43: an eccentric orbit follows Kepler's equation with the hole at the
/// focus: periapsis a(1 − e), apoapsis a(1 + e), and placing the companion
/// behind the hole still lines it up.
@Test @MainActor func eccentricOrbitFollowsKepler() throws {
    guard let r = try renderer(.gaiaBH3Like) else { return }
    let c = try #require(r.companion)
    let a = Double(c.separationRs), e = c.eccentricity
    #expect(e == 0.73)
    r.orbitTimeScale = 0
    var lo = Double.infinity, hi = 0.0
    for i in 0..<720 {
        r.orbitTime = c.orbitalPeriodSeconds * Double(i) / 720
        let d = simd_length(try #require(r.companionPosition)) / Double(r.schwarzschildRadius)
        lo = min(lo, d); hi = max(hi, d)
    }
    #expect(abs(lo - a * (1 - e)) < 0.05 * a, "periapsis \(lo)")
    #expect(abs(hi - a * (1 + e)) < 0.01 * a, "apoapsis \(hi)")

    r.orbitTime = 17
    r.placeCompanionBehindHole()
    let cam = simd_normalize(r.camera.position)
    let comp = simd_normalize(try #require(r.companionPosition))
    #expect(simd_dot(cam, comp) < -0.9, "eccentric companion should be opposite the camera")
}

/// A circular companion's JSON has no eccentricity keys (older readers and
/// sample files are unaffected); an eccentric one round-trips.
@Test func companionEccentricityCoding() throws {
    let circular = try JSONEncoder().encode(BlackHoleSystem.gaiaBH1Like)
    #expect(!String(decoding: circular, as: UTF8.self).contains("eccentricity"))
    let data = try JSONEncoder().encode(BlackHoleSystem.gaiaBH3Like)
    #expect(try JSONDecoder().decode(BlackHoleSystem.self, from: data) == .gaiaBH3Like)
}

/// #44: the camera range is public and `zoom` respects it.
@Test func cameraDistanceRangeIsPublic() {
    var cam = BlackHoleCamera()
    cam.zoom(1000)
    #expect(cam.distanceRs == BlackHoleCamera.distanceRange.upperBound)
    cam.zoom(0.0001)
    #expect(cam.distanceRs == BlackHoleCamera.distanceRange.lowerBound)
}

/// #44: a lower render scale ray-marches fewer pixels (cheaper) and still
/// produces the same picture at the output size.
@Test @MainActor func renderScaleKeepsThePicture() throws {
    guard let r = try renderer(.cygnusX1Like) else { return }
    r.camera.distanceRs = 40; r.camera.pitch = 0.2
    r.orbitTimeScale = 0
    let full = luminance(try r.capture(width: 320, height: 200).image)
    r.quality = .fast
    #expect(r.sceneSize(for: CGSize(width: 320, height: 200)) == CGSize(width: 160, height: 100))
    let fast = luminance(try r.capture(width: 320, height: 200).image)
    #expect(fast.w == 320 && fast.h == 200)
    let diff = zip(full.l, fast.l).map { abs($0 - $1) }.reduce(0, +) / Double(full.l.count)
    #expect(diff < 8, "half-resolution frame should look the same, mean |Δ| = \(diff)")
    #expect(BlackHoleQuality(renderScale: 0.01, maxSteps: 5) == BlackHoleQuality(renderScale: 0.25, maxSteps: 64))
}

/// #44: the system's exposure bias lowers the frame's exposure (Cygnus X-1
/// keeps its disk gradient), and it is part of `system`.
@Test @MainActor func systemExposureBiasDarkensTheFrame() throws {
    guard let r = try renderer(.cygnusX1Like) else { return }
    r.camera.distanceRs = 40; r.camera.pitch = 0.2
    r.orbitTimeScale = 0
    #expect(r.exposureBiasEV == -1 && r.system.exposureBiasEV == -1)
    let biased = mean(luminance(try r.capture(width: 200, height: 120).image).l)
    r.exposureBiasEV = 0
    let plain = mean(luminance(try r.capture(width: 200, height: 120).image).l)
    #expect(biased < plain * 0.85, "−1 EV should darken: \(biased) vs \(plain)")
}

/// #42: escaped rays sample the host's sky texture. A uniform cube map of
/// known radiance shows up around the shadow, the shadow stays black, and
/// an equirect texture works too.
@Test @MainActor func backgroundTextureIsSeenThroughTheLens() throws {
    guard let r = try renderer(), let device = MTLCreateSystemDefaultDevice() else { return }
    r.showAccretionDisk = false
    r.camera.distanceRs = 28
    func uniform(cube: Bool) -> MTLTexture {
        let d = cube ? MTLTextureDescriptor.textureCubeDescriptor(pixelFormat: .rgba32Float, size: 4, mipmapped: false)
                     : MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba32Float, width: 8, height: 4, mipmapped: false)
        d.usage = [.shaderRead]
        let t = device.makeTexture(descriptor: d)!
        let w = cube ? 4 : 8, h = 4
        var px = [Float](repeating: 0, count: w * h * 4)
        for i in 0..<(w * h) { px[i * 4] = 0.2; px[i * 4 + 1] = 0.6; px[i * 4 + 2] = 0.2; px[i * 4 + 3] = 1 }
        for slice in 0..<(cube ? 6 : 1) {
            t.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, slice: slice, withBytes: px,
                      bytesPerRow: w * 16, bytesPerImage: w * h * 16)
        }
        return t
    }
    let stars = luminance(try r.capture(width: 200, height: 200).image)
    for cube in [true, false] {
        r.backgroundTexture = uniform(cube: cube)
        let img = luminance(try r.capture(width: 200, height: 200).image)
        #expect(centreMean(img, fraction: 0.05) < 3, "shadow stays black")
        #expect(img.l[5 * 200 + 5] > 60, "corner shows the uniform sky (cube \(cube))")
        #expect(mean(img.l) > mean(stars.l) * 2)
    }
    r.reset()
    #expect(r.backgroundTexture == nil && r.quality == .full)
}

/// #45: L1 and circularisation radius match the textbook fits (Frank, King
/// & Raine), and the disk is truncated inside the hole's Roche lobe.
@Test func massTransferGeometry() {
    // q = 1: L1 halfway; r_circ = 2 · 0.5⁴ = 0.125 a.
    #expect(abs(BlackHoleCompanion.l1DistanceRatio(massRatio: 1) - 0.5) < 1e-9)
    #expect(abs(BlackHoleCompanion.circularisationRadiusRatio(massRatio: 1) - 0.125) < 1e-9)
    // A light donor: L1 moves toward the donor.
    #expect(BlackHoleCompanion.l1DistanceRatio(massRatio: 0.1) > 0.7)
    let s = BlackHoleSystem.rocheOverflowLike
    let tidal = try! #require(s.tidalDiskRadiusRs)
    let c = s.companion!
    let holeLobe = Float(BlackHoleCompanion.rocheLobeRadiusRatio(massRatio: s.massSolar / c.massSolar)) * c.separationRs
    #expect(tidal < holeLobe && tidal > 0.8 * holeLobe)
    #expect(s.effectiveDiskOuterRs <= tidal)
    // Detached systems keep their own disk size.
    #expect(BlackHoleSystem.cygnusX1Like.effectiveDiskOuterRs == BlackHoleSystem.cygnusX1Like.diskOuterRs)
}

/// #45: the ballistic stream starts at L1 and ends at the disk rim, and the
/// Coriolis force bends it ahead of the hole (+y, along the orbital motion).
@Test func ballisticStreamCurvesAheadOfTheHole() throws {
    let s = BlackHoleSystem.rocheOverflowLike
    let path = s.streamPath()
    let c = try #require(s.companion)
    #expect(path.count == 24)
    let b1 = BlackHoleCompanion.l1DistanceRatio(massRatio: c.massSolar / s.massSolar)
    #expect(abs(path[0].x - b1) < 0.02 && abs(path[0].y) < 1e-6)
    let end = Double(s.effectiveDiskOuterRs / c.separationRs)
    #expect(abs(simd_length(path.last!) - end) < 0.01)
    #expect(path[path.count / 2].y > 0.02, "stream should curve along the motion")
    // No stream when the flag is off.
    var off = s; off.companion?.showMassTransferStream = false
    #expect(off.streamPath().isEmpty)
}

/// #45: the stream follows the companion around the orbit, and the hot spot
/// sits on the disk rim where the stream ends.
@Test @MainActor func streamAndHotSpotFollowTheOrbit() throws {
    guard let r = try renderer(.rocheOverflowLike) else { return }
    r.orbitTimeScale = 0
    let p0 = r.frameParams(size: CGSize(width: 100, height: 100))
    #expect(p0.streamCount == 24 && p0.hotSpotIntensity > 0)
    let rim = simd_length(p0.hotSpot) / r.schwarzschildRadius
    #expect(abs(rim - r.system.effectiveDiskOuterRs) < 0.2, "hot spot on the rim, r = \(rim)")
    let first = r.streamPoints[0]
    let toComp = simd_normalize(p0.companionPos)
    #expect(simd_dot(simd_normalize(SIMD3(first.x, first.y, first.z)), toComp) > 0.99, "stream starts toward the donor")
    r.orbitTime = r.companion!.orbitalPeriodSeconds / 4
    let p1 = r.frameParams(size: CGSize(width: 100, height: 100))
    #expect(simd_distance(p0.hotSpot, p1.hotSpot) / r.schwarzschildRadius > 5, "hot spot moves with the orbit")
    r.showAccretionDisk = false
    #expect(r.frameParams(size: CGSize(width: 100, height: 100)).hotSpotIntensity == 0)
}

/// #45: the stream is visible: with it on, a side view gains bright pixels
/// between the donor and the disk.
@Test @MainActor func massTransferStreamIsVisible() throws {
    guard let r = try renderer(.rocheOverflowLike) else { return }
    r.camera.distanceRs = 45; r.camera.pitch = 0.45; r.orbitTimeScale = 0
    r.placeCompanionBehindHole(offsetRadians: 1.4)
    let with = luminance(try r.capture(width: 320, height: 200).image)
    r.companion?.showMassTransferStream = false
    let without = luminance(try r.capture(width: 320, height: 200).image)
    let brighter = zip(with.l, without.l).filter { $0 > $1 + 20 }.count
    #expect(brighter > 150, "stream and hot spot should add light, got \(brighter) px")
}
