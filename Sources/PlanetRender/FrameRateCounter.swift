import Foundation

/// Frame rate over the last frames: frames counted divided by the time they
/// took. Averaging 1/dt instead reads high when frame times jitter (#149).
struct FrameRateCounter {
    private var times: [Double] = []
    private var sum = 0.0
    let window: Int

    init(window: Int = 60) { self.window = window }

    /// Adds one frame of `dt` seconds and returns the current rate in frames per second.
    mutating func add(_ dt: Double) -> Double {
        guard dt > 0, dt.isFinite else { return rate }
        times.append(dt)
        sum += dt
        if times.count > window { sum -= times.removeFirst() }
        return rate
    }

    var rate: Double { times.isEmpty ? 0 : Double(times.count) / max(sum, 1e-6) }
}
