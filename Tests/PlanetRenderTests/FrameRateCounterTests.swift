@testable import PlanetRender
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
}
