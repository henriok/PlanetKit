import Foundation
import simd

// Storms on gas and ice giants, shared by the shader and the hosts.
//
// `storms(for:)` is the single source of truth: `PlanetRenderer` uploads it
// to the patch shader, and PlanetGen places markers from the same list.

/// How a giant storm looks.
/// New cases may be added in minor releases; switch with `@unknown default`
/// or show `displayName`.
public enum GiantStormStyle: Int32, Sendable, Codable, CaseIterable {
    /// Bright oval with a swirl (Jupiter's white ovals, Saturn's white spots).
    case oval = 0
    /// Dark spot with bright companion clouds (Neptune's Great Dark Spot).
    case darkSpot = 1
}

/// One storm on a giant, in the planet frame (see `GeoCoordinate`).
public struct GiantStorm: Sendable, Equatable {
    /// Unit vector to the storm's centre, planet frame.
    public var direction: SIMD3<Double>
    /// Angular radius in radians (half the storm's east-west extent).
    public var size: Double
    /// Main storm colour at the swirl minimum (linear RGB).
    public var color: SIMD3<Float>
    /// Colour at the swirl maximum; when equal to `color`, the storm is flat.
    public var colorHi: SIMD3<Float>
    /// Bright oval or dark spot.
    public var style: GiantStormStyle
    /// The planet's great storm (Great Red Spot).
    public var isGreat: Bool

    /// The centre as latitude and longitude.
    public var coordinate: GeoCoordinate { GeoCoordinate(direction: direction) }
}

/// The storms of a giant planet, derived from its spec.
public enum GiantStorms {
    /// Most storms a giant gets.
    public static let maxCount = 5

    /// Procedural storms for a giant spec, including placement and colours.
    public static func storms(for spec: PlanetSpec) -> [GiantStorm] {
        guard spec.fab.isGiant else { return [] }
        let gc = giantClass(spec)
        let offset = seedOffset(seed: spec.seed)
        let sd = UInt32(offset.x * 10)
        var n = proceduralCount(giantClass: gc)
        if let cap = spec.stormCount { n = min(max(cap, 0), maxCount) }
        guard n > 0 else { return [] }

        var out: [GiantStorm] = []
        out.reserveCapacity(n)
        // Authored storms (feature kind `storm`) come first, at their stored
        // place and size; procedural ones fill the remaining slots, without a
        // second great storm.
        let authored = spec.features.filter { $0.kind == .storm }
        for f in authored.prefix(maxCount) {
            guard let c = f.shape.center, c.count >= 2 else { continue }
            let dir = GeoCoordinate(latitudeDeg: c[0], longitudeDeg: c[1]).direction
            let size = (f.shape.extentDeg ?? 10) / 2 * .pi / 180
            let base = f.color ?? spec.stormColor
            let dark = gc <= 1
            out.append(GiantStorm(direction: dir, size: size, color: dark ? base * 0.85 : base,
                                  colorHi: brighten(base, dark ? 1.2 : 1.35),
                                  style: dark ? .darkSpot : .oval, isGreat: !dark && out.isEmpty))
        }
        let pinGreat = spec.hasGreatStorm && out.isEmpty
        for i in 0..<n where out.count < maxCount {
            let h = hash3(SIMD3(Int32(sd) + Int32(i), 3, 9))
            var sLat = (Double(h & 255) / 255 - 0.5) * 1.1
            let isGreat = pinGreat && gc == 3 && i == 0
            if !authored.isEmpty && i == 0 { continue }
            if isGreat { sLat = -0.36 }
            let sLon = Double((h >> 8) & 1023) / 1023 * Double.pi * 2
            let cosLat = sqrt(max(1 - sLat * sLat, 0))
            let dir = SIMD3<Double>(cos(sLon) * cosLat, sLat, sin(sLon) * cosLat)
            var size = (i == 0 ? 0.11 : 0.035 + 0.03 * Double((h >> 20) & 15) / 15)
            if isGreat { size *= 1.2 }
            let (lo, hi, style) = stormColours(spec: spec, giantClass: gc, index: i, isGreat: isGreat)
            out.append(GiantStorm(direction: dir, size: size, color: lo, colorHi: hi, style: style, isGreat: isGreat))
        }
        return out
    }

    /// Matches `PlanetRenderer.params` / `giantColor` (`0…6` = Q…W, else T).
    static func giantClass(_ spec: PlanetSpec) -> Int {
        if spec.fab.physical == "O" { return 4 }
        guard spec.fab.isGiant, let i = Array("QRSTUVW").firstIndex(of: spec.fab.physical) else { return 3 }
        return i
    }

    /// First `SplitMix` draws after `seed`, same as `PlanetRenderer.params`.
    static func seedOffset(seed: UInt64) -> SIMD3<Float> {
        var rng = StormRNG(seed: seed)
        return SIMD3(Float(rng.unit() * 200), Float(rng.unit() * 200), Float(rng.unit() * 200))
    }

    private static func proceduralCount(giantClass gc: Int) -> Int {
        gc <= 1 ? 2 : (gc == 5 ? 1 : 5)
    }

    private static func stormColours(spec: PlanetSpec, giantClass gc: Int, index i: Int, isGreat: Bool)
        -> (SIMD3<Float>, SIMD3<Float>, GiantStormStyle) {
        if gc <= 1 {
            if simd_length(spec.stormColor) > 1e-4 {
                return (spec.stormColor * 0.85, brighten(spec.stormColor, 1.2), .darkSpot)
            }
            return (spec.bandColorB * 0.45, spec.bandColorB * 0.7, .darkSpot)
        }
        if isGreat {
            let lo = spec.stormColor
            let hi = brighten(spec.stormColor, 1.35)
            return (lo, hi, .oval)
        }
        let lo = simd_mix(spec.bandColorA * 1.1, spec.ovalColor, SIMD3(repeating: 0.35))
        let hi = spec.ovalColor
        return (lo, hi, .oval)
    }

    private static func brighten(_ c: SIMD3<Float>, _ f: Float) -> SIMD3<Float> {
        SIMD3(min(c.x * f, 1), min(c.y * f, 1), min(c.z * f, 1))
    }

    /// PCG-like hash, bit-identical to `hash3` in `00_Common.metal`.
    static func hash3(_ p: SIMD3<Int32>) -> UInt32 {
        var h = UInt32(bitPattern: p.x) &* 0x8da6b343 ^ UInt32(bitPattern: p.y) &* 0xd8163841 ^ UInt32(bitPattern: p.z) &* 0xcb1ab31f
        h ^= h >> 16; h &*= 0x7feb352d; h ^= h >> 15; h &*= 0x846ca68b; h ^= h >> 16
        return h
    }
}

private struct StormRNG {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
}

extension GiantStormStyle {
    /// English name for labels; covers every case, so hosts need no switch.
    public var displayName: String {
        switch self {
        case .oval: "Oval"
        case .darkSpot: "Dark spot"
        }
    }
}
