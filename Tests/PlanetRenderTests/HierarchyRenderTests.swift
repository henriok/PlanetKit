import CoreGraphics
import Foundation
import Metal
import Testing
import simd
@testable import PlanetCore
@_spi(Diagnostics) @testable import PlanetRender

/// #26 in the renderer: subsystem members sit around their barycentre.
@Suite @MainActor struct HierarchyRenderTests {
    /// #101: cached orbit lines match a full per-frame rebuild at any time.
    /// Child paths may start at another point on the same closed curve, so
    /// each cached point must lie on the rebuilt polyline (within one segment).
    @Test func cachedOrbitsMatchFullRebuild() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let r = try SystemRenderer(device: device, system: .plutoCharon, mapWidth: 64)
        let n = r.orbitSegments + 1
        for t in [0.0, 0.004, 0.37, 12.5] {
            r.years = t
            r.buildOrbits()
            let ob = try #require(r.orbitBuffer)
            let ids = r.system.bodies.map(\.id) + r.system.barycentres.map(\.id)
            #expect(ob.length == ids.count * n * 12)
            let got = ob.contents().assumingMemoryBound(to: Float.self)
            for (i, id) in ids.enumerated() {
                let ref = SystemLayout.orbitPath(ofId: id, in: r.system, years: t, segments: r.orbitSegments).map { SIMD3<Float>($0) }
                #expect(ref.count == n, "\(id) has an orbit path")
                let step = zip(ref, ref.dropFirst()).map { simd_distance($0, $1) }.max() ?? 0
                var worst: Float = 0
                for k in 0..<n {
                    let j = i * n + k
                    let q = SIMD3<Float>(got[3 * j], got[3 * j + 1], got[3 * j + 2])
                    worst = max(worst, ref.map { simd_distance($0, q) }.min() ?? .infinity)
                }
                #expect(worst <= step * 0.51 + 1e-4, "\(id) at \(t): \(worst) > half step \(step)")
                if r.system.parent(of: id) == nil {
                    // Top-level ellipses are fixed: identical point for point.
                    let q = SIMD3<Float>(got[3 * i * n], got[3 * i * n + 1], got[3 * i * n + 2])
                    #expect(simd_distance(q, ref[0]) < 1e-4)
                }
            }
        }
    }

    /// A pair around the star gets an orbit ring through its barycentre.
    @Test func barycentreHasOrbitThroughItsCentre() throws {
        // Rendered: framing the whole system, the ring adds visible line pixels.
        if let device = MTLCreateSystemDefaultDevice() {
            let r = try SystemRenderer(device: device, system: .plutoCharon, mapWidth: 64)
            r.focus(on: nil)
            r.camera.pitch = 1.2
            r.advance(dt: 0.1)
            func lit(_ img: CGImage) -> Int {
                let w = img.width, h = img.height
                var px = [UInt8](repeating: 0, count: w * h * 4)
                let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
                ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
                return stride(from: 0, to: px.count, by: 4).filter { px[$0 + 2] > 25 }.count
            }
            let with = lit(try r.capture(width: 640, height: 400).image)
            r.orbitCache = r.orbitCache.map { OrbitCache(dropping: r.system.barycentres.map(\.id), from: $0) }
            r.buildOrbits()
            let without = lit(try r.capture(width: 640, height: 400).image)
            #expect(with > without + 200, "barycentre ring visible: \(with) vs \(without) lit pixels")
        }
        let s = PlanetSystem.plutoCharon
        let bc = try #require(s.barycentres.first { $0.parentId == nil })
        let path = SystemLayout.orbitPath(ofId: bc.id, in: s, years: 0, segments: 512)
        #expect(path.count == 513)
        for t in [0.0, 3.7, 120.0] {
            let p = SystemLayout.displayPosition(ofId: bc.id, in: s, years: t)
            let step = zip(path, path.dropFirst()).map { simd_distance($0, $1) }.max() ?? 0
            let d = path.map { simd_distance($0, p) }.min() ?? .infinity
            #expect(d <= step * 0.51 + 1e-6, "barycentre at \(t) is \(d) off its ring")
        }
    }

    @Test func plutoCharonRendersAroundItsBarycentre() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let r = try SystemRenderer(device: device, system: .plutoCharon, mapWidth: 64)
        r.years = 0.004
        let p = try #require(r.position(ofBody: 0)), c = try #require(r.position(ofBody: 1))
        let bary = SystemLayout.displayPosition(ofId: "pluto-charon", in: r.system, years: r.years)
        // Mass-weighted centre of the two display positions is the barycentre.
        let m1 = 1.3025e22, m2 = 1.5897e21
        #expect(simd_distance((p * m1 + c * m2) / (m1 + m2), bary) < 1e-6)
        r.focus(on: 0, distance: 6)
        r.advance(dt: 1)
        if let dir = ProcessInfo.processInfo.environment["PLANETKIT_SNAPSHOT_DIR"] {
            r.focus(on: 0, distance: 9)
            r.camera.pitch = 0.9
            r.advance(dt: 1)
            try r.capturePNG(to: URL(fileURLWithPath: dir).appendingPathComponent("pluto-charon.png"), width: 1280, height: 800)
            // The pair's own ring around the Sun, seen from above.
            r.focus(on: nil)
            r.camera.pitch = 1.2
            r.advance(dt: 0.1)
            try r.capturePNG(to: URL(fileURLWithPath: dir).appendingPathComponent("pluto-charon-orbit.png"), width: 1280, height: 800)
        }
    }

    /// #56: the camera holds on the barycentre, frames both components, and
    /// a click on the pair's centre selects it.
    @Test func focusOnBarycentre() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let r = try SystemRenderer(device: device, system: .plutoCharon, mapWidth: 64)
        r.focus(on: .barycentre("pluto-charon"))
        #expect(r.focusTarget == .barycentre("pluto-charon") && r.focus == nil)
        for _ in 0..<40 { r.advance(dt: 0.1) }
        let bary = SystemLayout.displayPosition(ofId: "pluto-charon", in: r.system, years: r.years)
        #expect(simd_distance(r.camera.target, bary) < 1e-6, "camera stays on the barycentre")
        // Both components inside the frame, neither at the very edge.
        let size = CGSize(width: 1280, height: 800)
        let vp = r.viewProjection(size: size)
        for i in 0..<2 {
            let c = vp * SIMD4<Float>(SIMD3<Float>(try #require(r.position(ofBody: i))), 1)
            #expect(c.w > 0 && abs(c.x / c.w) < 0.8 && abs(c.y / c.w) < 0.8, "component \(i) in view")
        }
        #expect(r.barycentre(at: CGPoint(x: 640, y: 400), viewSize: size) == "pluto-charon")
        #expect(r.barycentre(at: CGPoint(x: 20, y: 20), viewSize: size) == nil)
        // A body focus replaces it; unknown ids frame the system.
        r.focus(on: .body(1))
        #expect(r.focusTarget == .body(1))
        r.focus(on: .barycentre("nope"))
        #expect(r.focusTarget == nil)
    }

    /// #37: rendered in isolation, the small moons show no blue ocean pixels.
    @Test(arguments: ["Styx", "Nix", "Kerberos", "Hydra"])
    func smallMoonsHaveNoOceans(name: String) throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let spec = try #require(PlanetSystem.plutoCharon.bodies.first { $0.spec.name == name }).spec
        let r = try PlanetRenderer(device: device, spec: spec)
        try r.prepareOffscreen()
        let img = try r.captureImage(width: 256, height: 160, maxFrames: 8)
        let px = try rgba(img)
        var blue = 0
        for i in stride(from: 0, to: px.count, by: 4) {
            let (cr, cg, cb) = (Int(px[i]), Int(px[i + 1]), Int(px[i + 2]))
            if cb > 40 && cb > cr + 25 && cb > cg + 10 { blue += 1 }
        }
        #expect(blue < px.count / 4 / 200, "\(name): \(blue) ocean-blue pixels")
    }

    /// #36: tiny bodies get screen-space marker rings; large ones do not.
    @Test func tinyBodiesGetMarkers() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let r = try SystemRenderer(device: device, system: .plutoCharon, mapWidth: 64)
        r.focus(on: 0, distance: 9)
        r.advance(dt: 1)
        let rings = r.markerRings(size: CGSize(width: 1280, height: 800)).count / 3 / (r.markerSegments + 1)
        #expect(rings >= 1 && rings <= 4)
    }

    /// #107: hosts can turn the marker rings off; tiny bodies stay pickable
    /// and are drawn at least `smallBodyMinPixels` in radius.
    @Test func markersCanBeTurnedOff() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let r = try SystemRenderer(device: device, system: .sol, mapWidth: 64)
        let size = CGSize(width: 1280, height: 800)
        r.camera.distance *= 8   // far out, so some bodies fall below the minimum
        #expect(!r.markerRings(size: size).isEmpty)
        let before = r.bodyUniforms(size: size).map(\.radius)
        r.showsSmallBodyMarkers = false
        #expect(r.markerRings(size: size).isEmpty)
        let after = r.bodyUniforms(size: size)
        #expect(zip(before, after).allSatisfy { $0 <= $1.radius })
        #expect(zip(before, after).contains { $0 < $1.radius }, "a tiny body should be enlarged")
        let vp = r.viewProjection(size: size)
        for (i, u) in after.enumerated() {
            let w = (vp * SIMD4<Float>(u.centre, 1)).w
            guard w > 0 else { continue }
            #expect(Double(u.radius / w) * size.height * 1.2 >= r.smallBodyMinPixels - 1e-3)
            // Picking at the body's screen position still finds it.
            let c = vp * SIMD4<Float>(u.centre, 1)
            let pt = CGPoint(x: (Double(c.x / c.w) * 0.5 + 0.5) * size.width, y: (0.5 - Double(c.y / c.w) * 0.5) * size.height)
            #expect(r.body(at: pt, viewSize: size) != nil, "body \(i) not pickable")
        }
    }

    private func rgba(_ img: CGImage) throws -> [UInt8] {
        var px = [UInt8](repeating: 0, count: img.width * img.height * 4)
        let ctx = try #require(CGContext(data: &px, width: img.width, height: img.height, bitsPerComponent: 8,
                                         bytesPerRow: img.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        return px
    }
}
