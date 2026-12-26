import CoreGraphics
import Foundation
import Metal
import PlanetCore
@_spi(Diagnostics) @testable import PlanetRender
import Testing

/// Non-blocking setup (#12): opening a planet does not run the global-layer
/// simulation on the caller, and refinement replaces the patch cache cleanly.
@MainActor struct NonBlockingSetupTests {
    func spec() throws -> PlanetSpec {
        // The Galaxy Simulator world from #12.
        var s = PlanetSpec.preset(try FABCode.parse("FGA").get(), seed: 4306945256961219174)
        s.radiusKm = 4362.07
        s.axialTiltDeg = -32.31
        s.starTemperatureK = 2500
        s.insolation = 0.984
        s.starAngularDiameterDeg = 2.817
        return s
    }

    @Test func asyncInitReturnsBeforeTheGlobalLayer() async throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let r = try PlanetRenderer(device: device, spec: try spec(), globalFieldResolution: 64,
                                   globalLayerSynchronous: false)
        #expect(!r.globalLayerSynchronous)
        #expect(r.globalFields == nil)
        #expect(r.isGlobalLayerPending)
        var calls = 0
        r.onGlobalLayerReady = { _ in calls += 1 }
        for _ in 0..<500 where r.isGlobalLayerPending { try await Task.sleep(for: .milliseconds(20)) }
        #expect(!r.isGlobalLayerPending)
        #expect(r.globalFields != nil)
        #expect(calls == 1)
    }

    @Test func syncInitStillComputesTheLayer() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let r = try PlanetRenderer(device: device, spec: try spec(), globalFieldResolution: 64)
        #expect(r.globalLayerSynchronous)
        #expect(r.globalFields != nil)
        #expect(!r.isGlobalLayerPending)
    }

    /// Async refinement while host frames are in flight converges to the same
    /// image as the synchronous path.
    @Test func asyncRefinementMatchesSync() async throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let sync = try PlanetRenderer(device: device, spec: try spec(), globalFieldResolution: 64)
        try sync.prepareOffscreen()
        let reference = try sync.captureImage(width: 160, height: 100)

        let r = try PlanetRenderer(device: device, spec: try spec(), globalFieldResolution: 64,
                                   globalLayerSynchronous: false)
        try r.prepareOffscreen()
        // Frames while the simulation runs: patches are generated against the empty field.
        _ = try r.captureImage(width: 160, height: 100, maxFrames: 4)
        for _ in 0..<500 where r.isGlobalLayerPending { try await Task.sleep(for: .milliseconds(20)) }
        let refined = try r.captureImage(width: 160, height: 100)
        // The simulated layer is deterministic: identical to the sync one.
        #expect(r.globalFields?.heights == sync.globalFields?.heights)
        #expect(r.globalFields?.biomes == sync.globalFields?.biomes)
        // The image converges to the sync image. Not pixel-exact: under parallel
        // test load patch generation may settle at slightly different detail.
        let a = pixels(refined), b = pixels(reference)
        let diff = zip(a, b).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(a.count)
        #expect(diff < 1.0, "mean abs diff \(diff)")
    }

    func pixels(_ img: CGImage) -> [UInt8] {
        let w = img.width, h = img.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        return px
    }
}
