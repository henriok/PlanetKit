import CoreGraphics
import Metal
@testable import PlanetRender
import PlanetCore
import Testing

/// #149: fps is frames counted over their time, not an average of 1/dt.
struct FrameRateCounterTests {
    @Test func jitteryFramesGiveTheTrueRate() {
        var c = FrameRateCounter()
        // 8 ms and 25 ms alternating: 2 frames per 33 ms, about 60 fps.
        // Averaging 1/dt would give about 82.
        for i in 0..<60 { _ = c.add(i.isMultiple(of: 2) ? 0.008 : 0.025) }
        #expect(abs(c.rate - 2 / 0.033) < 0.5)
    }

    @Test func keepsOnlyTheWindow() {
        var c = FrameRateCounter(window: 10)
        for _ in 0..<10 { _ = c.add(0.1) }
        for _ in 0..<10 { _ = c.add(1.0 / 60) }
        #expect(abs(c.rate - 60) < 0.01)
    }

    @Test func ignoresInvalidFrames() {
        var c = FrameRateCounter()
        #expect(c.add(0) == 0)
        _ = c.add(0.02)
        #expect(c.add(.nan) == 50)
    }

    /// #153: host mode counts by wall clock between encode calls.
    @Test func tickCountsHostFramesAndRestartsAfterAPause() {
        var c = FrameRateCounter()
        var t = 100.0
        #expect(c.tick(now: t) == 0)            // first call only starts the clock
        for _ in 0..<30 { t += 1.0 / 60; _ = c.tick(now: t) }
        #expect(abs(c.rate - 60) < 0.01)
        t += 5                                  // host paused
        #expect(c.tick(now: t) == 0)
        for _ in 0..<10 { t += 1.0 / 30; _ = c.tick(now: t) }
        #expect(abs(c.rate - 30) < 0.01)
    }

    /// #153: every renderer's `fps` moves in host mode (GalaxySimulator
    /// drives `PlanetRenderer` through `encode(into:pass:size:options:)`).
    @MainActor @Test func hostEncodeUpdatesFps() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let queue = try device.makeQueue()
        let renderers: [any PlanetKitRenderer] = [
            try PlanetRenderer(device: device, spec: PlanetSpec.preset(try FABCode.parse("FGA").get(), seed: 1),
                               globalFieldResolution: 64),
            try SystemRenderer(device: device, system: PlanetSystem(name: "empty", bodies: [])),
            try StarSurfaceRenderer(device: device), try BlackHoleRenderer(device: device),
            try NeutronStarRenderer(device: device), try CloseBinaryRenderer(device: device),
            try NebulaRenderer(device: device), try ProtoplanetaryDiskRenderer(device: device),
        ]
        for r in renderers {
            try r.prepareHost(format: .standard)
            for _ in 0..<4 {
                _ = try captureFrames(device: device, queue: queue, width: 64, height: 64) { cmd, pass in
                    try r.encode(into: cmd, pass: pass, size: CGSize(width: 64, height: 64))
                }
            }
            #expect(r.fps > 0, "\(type(of: r)) fps stays 0 in host mode")
        }
    }
}
