import Foundation
import PlanetCore

/// Bump when the generator changes in a way that alters existing systems.
public let planetForgeVersion: UInt64 = 1

/// FNV-1a 64-bit hash (same as `PlanetSeed.fnv1a`).
public func fnv1a(_ text: String) -> UInt64 { PlanetSeed.fnv1a(text) }

/// Seed for a star's system: hash of the stable catalog id plus the generator version.
public func systemSeed(starId: String, version: UInt64 = planetForgeVersion) -> UInt64 {
    PlanetSeed.system(starId: starId, version: version)
}

/// SplitMix64: small, fast, deterministic.
public struct SplitMix64: Sendable {
    private var state: UInt64
    /// A generator starting from `seed`.
    public init(_ seed: UInt64) { state = seed }

    /// The next 64 random bits.
    public mutating func nextUInt64() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// Uniform in [0, 1).
    public mutating func next() -> Double { Double(nextUInt64() >> 11) / Double(1 << 53) }
    /// A uniform value in `low..<high`.
    public mutating func range(_ low: Double, _ high: Double) -> Double { low + (high - low) * next() }
    /// `true` with probability `p`.
    public mutating func chance(_ p: Double) -> Bool { next() < p }
    /// Log-uniform in [low, high].
    public mutating func logRange(_ low: Double, _ high: Double) -> Double { exp(range(log(low), log(high))) }
    /// Approximately normal (sum of uniforms).
    public mutating func normal(_ mean: Double = 0, _ sd: Double = 1) -> Double {
        var s = 0.0
        for _ in 0..<6 { s += next() }
        return mean + (s - 3) * sd / 0.7071
    }
    /// Independent child stream, e.g. one per planet.
    public func child(_ index: Int) -> SplitMix64 {
        var copy = self
        return SplitMix64(copy.nextUInt64() ^ (UInt64(index) &* 0xD6E8_FEB8_6659_FD93))
    }
}
