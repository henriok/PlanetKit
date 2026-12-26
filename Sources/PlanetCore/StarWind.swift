import Foundation

/// Stellar winds and envelopes of the most massive stars (#112): red
/// supergiant dust, hot supergiant winds, Wolf-Rayet stars hidden in their
/// own wind, the WR 104 dust pinwheel and luminous blue variable outbursts.
/// Carried in `PlanetSystem.starWind`; drawn by `StarSurfaceRenderer`.
public struct StarWind: Codable, Sendable, Equatable {
    /// New cases may be added in minor releases; switch with `@unknown default`
    /// or show `displayName`.
    public enum Kind: String, Codable, Sendable, CaseIterable {
        /// Red supergiant (Betelgeuse, Antares): faint dust envelope, lumpy limb.
        case redSupergiant
        /// Blue supergiant (Rigel): hot surface, strong wind glow.
        case blueSupergiant
        /// Wolf-Rayet star: core inside an optically thick wind, no sharp edge.
        case wolfRayet
        /// Luminous blue variable (Eta Carinae): dense wind, irregular outbursts.
        case luminousBlueVariable
    }

    /// Which kind of massive-star wind.
    public var kind: Kind
    /// Wind optical depth at the surface, 0 … 3 (> 1 hides the photosphere).
    public var density: Double
    /// Extent of the visible wind or dust in star radii.
    public var extentRadii: Double
    /// Terminal wind speed in km/s (shown in facts; sets the flow speed).
    public var terminalVelocityKmS: Double
    /// Dust envelope or pinwheel strength 0 … 1.
    public var dust: Double
    /// WR 104-like spiral of dust from colliding winds in a binary.
    public var pinwheel: Bool
    /// Pinwheel turn period in display seconds.
    public var pinwheelPeriodSeconds: Double
    /// LBV outbursts per display minute (0 = none).
    public var outburstRate: Double
    /// Seed for the clumps and outbursts.
    public var seed: UInt64

    /// A wind; see the properties for units.
    public init(kind: Kind, density: Double = 0.3, extentRadii: Double = 3, terminalVelocityKmS: Double = 1000,
                dust: Double = 0, pinwheel: Bool = false, pinwheelPeriodSeconds: Double = 20,
                outburstRate: Double = 0, seed: UInt64 = 1) {
        self.kind = kind
        self.density = min(max(density, 0), 3)
        self.extentRadii = min(max(extentRadii, 1.05), 40)
        self.terminalVelocityKmS = max(terminalVelocityKmS, 0)
        self.dust = min(max(dust, 0), 1)
        self.pinwheel = pinwheel
        self.pinwheelPeriodSeconds = max(pinwheelPeriodSeconds, 1)
        self.outburstRate = max(outburstRate, 0)
        self.seed = seed
    }

    /// Whether the photosphere is hidden (soft glow instead of an edge).
    public var hidesSurface: Bool { density >= 1 }

    /// Outburst brightness 0 … 1 at display `seconds`: one irregular event
    /// per 60 / rate seconds, slow rise (3 s) and long fade (8 s).
    public func outburst(seconds: Double) -> Double {
        guard outburstRate > 0 else { return 0 }
        let period = 60 / outburstRate
        let k = (seconds / period).rounded(.down)
        let h = Self.hash(k, seed)
        let start = h * max(period - 12, 0)
        let t = seconds - k * period - start
        guard t > 0, t < 14 else { return 0 }
        return t < 3 ? t / 3 : exp(-(t - 3) / 4)
    }

    /// Brightness factor on the star billboard and surface.
    public func fluxFactor(seconds: Double) -> Double { 1 + 1.5 * outburst(seconds: seconds) }

    static func hash(_ k: Double, _ seed: UInt64) -> Double {
        let x = sin(k * 12.9898 + Double(seed % 1000) * 78.233) * 43758.5453
        return x - x.rounded(.down)
    }

    enum CodingKeys: String, CodingKey {
        case kind, density, extentRadii, terminalVelocityKmS, dust, pinwheel, pinwheelPeriodSeconds, outburstRate, seed
    }

    /// Only `kind` is required; an unknown kind reads as a blue supergiant wind.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let k = (try? c.decodeIfPresent(Kind.self, forKey: .kind)) ?? .blueSupergiant
        func v<T: Decodable>(_ key: CodingKeys, _ d: T) throws -> T { try c.decodeIfPresent(T.self, forKey: key) ?? d }
        self.init(kind: k, density: try v(.density, 0.3), extentRadii: try v(.extentRadii, 3),
                  terminalVelocityKmS: try v(.terminalVelocityKmS, 1000), dust: try v(.dust, 0),
                  pinwheel: try v(.pinwheel, false), pinwheelPeriodSeconds: try v(.pinwheelPeriodSeconds, 20),
                  outburstRate: try v(.outburstRate, 0), seed: try v(.seed, 1))
    }
}

extension StarWind.Kind {
    /// English name for labels; covers every case, so hosts need no switch.
    public var displayName: String {
        switch self {
        case .redSupergiant: "Red supergiant"
        case .blueSupergiant: "Blue supergiant"
        case .wolfRayet: "Wolf-Rayet"
        case .luminousBlueVariable: "Luminous blue variable"
        }
    }
}
