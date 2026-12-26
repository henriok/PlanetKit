import CoreGraphics
import Foundation
import Metal
import PlanetCore
@_spi(Diagnostics) @testable import PlanetRender
import Testing

private func lum(_ image: CGImage) -> (w: Int, h: Int, l: [Double], rgb: [SIMD3<Double>]) {
    let w = image.width, h = image.height
    var px = [UInt8](repeating: 0, count: w * h * 4)
    let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    var l: [Double] = [], rgb: [SIMD3<Double>] = []
    for i in 0..<(w * h) {
        let c = SIMD3(Double(px[i * 4]), Double(px[i * 4 + 1]), Double(px[i * 4 + 2]))
        rgb.append(c)
        l.append(0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z)
    }
    return (w, h, l, rgb)
}

private func stdev(_ v: [Double]) -> Double {
    let m = v.reduce(0, +) / Double(max(v.count, 1))
    return (v.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(max(v.count, 1))).squareRoot()
}

/// Pixels of a centred box (fraction of the shorter side).
private func centre(_ img: (w: Int, h: Int, l: [Double], rgb: [SIMD3<Double>]), _ f: Double) -> [Double] {
    let half = Int(Double(min(img.w, img.h)) * f / 2)
    var out: [Double] = []
    for y in (img.h / 2 - half)..<(img.h / 2 + half) { for x in (img.w / 2 - half)..<(img.w / 2 + half) { out.append(img.l[y * img.w + x]) } }
    return out
}

@MainActor private func star(_ t: Float = 5772) throws -> StarSurfaceRenderer? {
    guard let d = MTLCreateSystemDefaultDevice() else { return nil }
    let r = try StarSurfaceRenderer(device: d)
    r.temperatureK = t
    r.surface = .typical(temperatureK: t, seed: 7)
    r.presentation = .off
    r.style = .realistic   // the physical checks below
    return r
}

/// Typical surfaces follow the spectral type: M dwarfs are active, A stars
/// have no convection, and spots drift toward the equator over the cycle.
@Test func typicalSurfacesFollowTheSpectralType() {
    let m = StarSurface.typical(temperatureK: 3200), g = StarSurface.typical(temperatureK: 5772)
    let a = StarSurface.typical(temperatureK: 9500)
    #expect(m.activity > g.activity && m.flareRate > g.flareRate)
    #expect(g.convective && !a.convective && a.spotGroupCount == 0)
    var early = g; early.cyclePhase = 0.05
    var late = g; late.cyclePhase = 0.95
    #expect(early.spotLatitudeRadians > late.spotLatitudeRadians, "Spörer's law")
    #expect(g.rotationRate(latitude: 1.2) < g.rotationRate(latitude: 0), "poles rotate slower")
    #expect(StarSurface.typical(temperatureK: 4000, radiusSolar: 50).granulationScale > 1, "giants have larger cells")
    let data = try! JSONEncoder().encode(m)
    #expect(try! JSONDecoder().decode(StarSurface.self, from: data) == m)
}

/// Close up, a Sun-like star shows granulation (texture), while an A star's
/// photosphere is smooth.
@Test @MainActor func granulationOnlyOnConvectiveStars() throws {
    guard let sun = try star(5772), let a = try star(9500) else { return }
    sun.camera.distanceRadii = 1.6; a.camera.distanceRadii = 1.6
    sun.surface.activity = 0   // no spots, only granulation
    let s = stdev(centre(lum(try sun.capture(width: 256, height: 256)), 0.25))
    let q = stdev(centre(lum(try a.capture(width: 256, height: 256)), 0.25))
    #expect(s > q * 2, "granulation σ \(s) vs radiative σ \(q)")
}

/// Spots darken the disc; limb darkening makes the centre brighter than the
/// edge; outside the limb there is a red chromosphere / prominence glow.
@Test @MainActor func spotsLimbAndProminences() throws {
    guard let r = try star(5772) else { return }
    r.camera.distanceRadii = 4.5
    r.surface.activity = 1; r.surface.cyclePhase = 0.5
    let spotted = lum(try r.capture(width: 256, height: 256))
    r.surface.activity = 0
    let quiet = lum(try r.capture(width: 256, height: 256))
    let darker = zip(spotted.l, quiet.l).filter { $0 < $1 * 0.6 }.count
    #expect(darker > 30, "spots should darken some pixels, got \(darker)")
    // Limb darkening along the middle row.
    let row = quiet.h / 2, mid = quiet.l[row * quiet.w + quiet.w / 2]
    // Disc radius in pixels: tan⁻¹(1/3.2) over a 40° field.
    let rPx = Double(quiet.h) / 2 * tan(asin(1 / 4.5)) / tan(20 * .pi / 180)
    let edge = quiet.l[row * quiet.w + quiet.w / 2 + Int(rPx * 0.95)]
    #expect(mid > edge * 1.04, "limb darkening: centre \(mid) vs edge \(edge)")
    // Red light just outside the limb (chromosphere + prominences) when active.
    r.surface.activity = 1
    let active = lum(try r.capture(width: 256, height: 256))
    var red = 0
    for y in 0..<active.h { for x in 0..<active.w {
        let dx = Double(x - active.w / 2), dy = Double(y - active.h / 2)
        let d = (dx * dx + dy * dy).squareRoot() / rPx
        let c = active.rgb[y * active.w + x]
        if d > 1.03 && d < 1.3 && c.x > c.z * 1.4 && c.x > 40 { red += 1 }
    } }
    #expect(red > 20, "red limb features expected, got \(red)")
}

/// Prominences are loops anchored on the surface: they turn with the star,
/// so after part of a rotation the red light above the limb has moved, and
/// loops in front of the disc show as dark filaments.
@Test @MainActor func prominencesRotateWithTheStar() throws {
    guard let r = try star(5772) else { return }
    r.camera.distanceRadii = 4.5
    r.surface.activity = 1; r.surface.cyclePhase = 0.5
    func limbRed(_ img: (w: Int, h: Int, l: [Double], rgb: [SIMD3<Double>])) -> [Bool] {
        let rPx = Double(img.h) / 2 * tan(asin(1 / 4.5)) / tan(20 * .pi / 180)
        var out: [Bool] = []
        for y in 0..<img.h { for x in 0..<img.w {
            let dx = Double(x - img.w / 2), dy = Double(y - img.h / 2)
            let d = (dx * dx + dy * dy).squareRoot() / rPx
            let c = img.rgb[y * img.w + x]
            out.append(d > 1.06 && d < 1.4 && c.x > c.z * 1.4 && c.x > 40)
        } }
        return out
    }
    let a = limbRed(lum(try r.capture(width: 256, height: 256)))
    r.advance(dt: r.surface.rotationPeriodSeconds * 0.2)
    let b = limbRed(lum(try r.capture(width: 256, height: 256)))
    let both = zip(a, b).filter { $0 && $1 }.count, either = zip(a, b).filter { $0 || $1 }.count
    #expect(a.filter { $0 }.count > 20, "tall prominences above the limb")
    #expect(Double(both) < Double(either) * 0.6, "prominences moved with the rotation: \(both) of \(either) unchanged")
}

/// The default cinematic look is more saturated and far more turbulent than
/// the realistic one, with flames reaching out past the limb.
@Test @MainActor func cinematicStyleIsHotAndChaotic() throws {
    guard let r = try star(5772) else { return }
    r.surface.activity = 1; r.surface.cyclePhase = 0.5; r.time = 12
    let real = lum(try r.capture(width: 256, height: 256))
    r.style = .cinematic
    let cine = lum(try r.capture(width: 256, height: 256))
    func sat(_ img: (w: Int, h: Int, l: [Double], rgb: [SIMD3<Double>])) -> Double {
        var s = 0.0, n = 0.0
        for y in (img.h * 2 / 5)..<(img.h * 3 / 5) { for x in (img.w * 2 / 5)..<(img.w * 3 / 5) {
            let p = img.rgb[y * img.w + x], mx = max(p.x, p.y, p.z), mn = min(p.x, p.y, p.z)
            if mx > 0 { s += (mx - mn) / mx; n += 1 }
        } }
        return s / max(n, 1)
    }
    #expect(sat(cine) > sat(real) * 1.8, "cinematic \(sat(cine)) vs realistic \(sat(real))")
    #expect(stdev(centre(cine, 0.2)) > stdev(centre(real, 0.2)) * 2, "turbulent surface")
}

/// The cinematic flame halo is anchored on the rotating surface: turning
/// the star (clock fixed) changes the limb, and a full turn brings it back.
@Test @MainActor func cinematicHaloRotatesWithTheStar() throws {
    guard let r = try star(5772) else { return }
    r.style = .cinematic
    r.surface.activity = 1; r.surface.cyclePhase = 0.5; r.time = 5
    r.surface.differentialRotation = 0
    func halo() throws -> [Double] {
        let img = lum(try r.capture(width: 256, height: 256))
        let rPx = Double(img.h) / 2 * tan(asin(1 / r.camera.distanceRadii)) / tan(20 * .pi / 180)
        var out: [Double] = []
        for y in 0..<img.h { for x in 0..<img.w {
            let dx = Double(x - img.w / 2), dy = Double(y - img.h / 2)
            let d = (dx * dx + dy * dy).squareRoot() / rPx
            if d > 1.05 && d < 1.3 { out.append(img.l[y * img.w + x]) }
        } }
        return out
    }
    func diff(_ a: [Double], _ b: [Double]) -> Double { zip(a, b).map { abs($0 - $1) }.reduce(0, +) / Double(a.count) }
    let a = try halo()
    r.rotationAngle += 0.6
    let b = try halo()
    r.rotationAngle += 2 * .pi - 0.6
    let c = try halo()
    #expect(diff(a, b) > 3, "halo changed with rotation: \(diff(a, b))")
    #expect(diff(a, c) < diff(a, b) * 0.3, "a full turn restores it: \(diff(a, c))")
}

/// `.system` draws the close-up as the System view's star: a smooth disc
/// without granulation, spots or prominences, still following variability.
@Test @MainActor func systemStyleIsTheSystemViewStar() throws {
    guard let r = try star(5772) else { return }
    r.style = .system
    r.surface.activity = 1; r.surface.cyclePhase = 0.5; r.time = 12
    let img = lum(try r.capture(width: 256, height: 256))
    #expect(stdev(centre(img, 0.2)) < 3, "smooth disc")
    let c = img.rgb[(img.h / 2) * img.w + img.w / 2]
    #expect(c.x > c.z * 1.05 && c.x > 180, "warm, bright disc: \(c)")
    // Nothing red and loop-like above the limb.
    let rPx = Double(img.h) / 2 * tan(asin(1 / r.camera.distanceRadii)) / tan(20 * .pi / 180)
    var red = 0
    for y in 0..<img.h { for x in 0..<img.w {
        let dx = Double(x - img.w / 2), dy = Double(y - img.h / 2)
        let d = (dx * dx + dy * dy).squareRoot() / rPx
        let p = img.rgb[y * img.w + x]
        if d > 1.06 && d < 1.4 && p.x > p.y * 1.8 && p.x > 40 { red += 1 }
    } }
    #expect(red == 0, "no prominences: \(red)")
}

/// A flare brightens the disc while it lasts; the clock and seed are stable.
@Test @MainActor func flaresComeAndGo() throws {
    guard let r = try star(3200) else { return }
    var peak: Float = 0, quiet = 0
    for i in 0..<2400 {
        r.time = Double(i) * 0.05
        let f = r.flareState().0
        peak = max(peak, f)
        if f == 0 { quiet += 1 }
    }
    #expect(peak > 0.5, "an M dwarf flares within two minutes")
    #expect(quiet > 1200, "and is quiet most of the time")
    let sys = PlanetSystem(name: "Proxima", starId: "Proxima Centauri", starTemperatureK: 3042, bodies: [])
    r.apply(sys); let s1 = r.surface.seed
    r.apply(sys); #expect(r.surface.seed == s1)
    #expect(r.surface.flareRate >= 3)
}
