import Foundation

/// Surface activity of a star for close-up rendering (#47): granulation,
/// sunspots and faculae, differential rotation, prominences, chromosphere and
/// corona. Display values, derived from the effective temperature by
/// `StarSurface.typical(temperatureK:)` when a catalogue gives nothing else.
public struct StarSurface: Codable, Sendable, Equatable {
    /// Magnetic activity, 0 (quiet) … 1 (very active): spot coverage,
    /// prominence count and flare rate.
    public var activity: Double
    /// Phase in the activity cycle, 0 … 1 (0 = minimum). Spots start at high
    /// latitude early in the cycle and drift toward the equator (Spörer's law).
    public var cyclePhase: Double
    /// Equatorial rotation period in display seconds.
    public var rotationPeriodSeconds: Double
    /// Differential rotation: Ω(φ) = Ω_eq (1 − k sin²φ). The Sun has k ≈ 0.2.
    public var differentialRotation: Double
    /// Convective envelope, so granulation and sunspots (cool stars, ≲ 7000 K).
    public var convective: Bool
    /// Granulation cell size relative to the solar value (larger in giants,
    /// up to `maxGranulationScale`).
    public var granulationScale: Double
    /// Flares per display minute.
    public var flareRate: Double
    /// Pattern seed (spot and prominence placement).
    public var seed: UInt64
    /// Spin as a share of break-up angular velocity, 0 … 0.95 (#112). Fast
    /// rotators (Vega ≈ 0.9, Altair ≈ 0.9, Regulus ≈ 0.96 → 0.95) are
    /// flattened (Roche model) and gravity-darkened: hot, bright poles and a
    /// cooler, darker equator. 0 = round (default, older files).
    public var rotationFraction: Double = 0

    /// A surface; the defaults are a quiet Sun-like star.
    public init(activity: Double = 0.5, cyclePhase: Double = 0.35, rotationPeriodSeconds: Double = 60,
                differentialRotation: Double = 0.2, convective: Bool = true, granulationScale: Double = 1,
                flareRate: Double = 0.5, seed: UInt64 = 1, rotationFraction: Double = 0) {
        self.rotationFraction = min(max(rotationFraction, 0), Self.maxRotationFraction)
        self.activity = min(max(activity, 0), 1)
        self.cyclePhase = cyclePhase - cyclePhase.rounded(.down)
        self.rotationPeriodSeconds = max(rotationPeriodSeconds, 1)
        self.differentialRotation = min(max(differentialRotation, 0), 0.6)
        self.convective = convective
        self.granulationScale = min(max(granulationScale, 0.2), Self.maxGranulationScale)
        self.flareRate = max(flareRate, 0)
        self.seed = seed
    }

    /// Typical surface for a main-sequence star of `temperatureK`:
    /// - M dwarfs (< 3900 K): very active, large spots, frequent flares.
    /// - K and G (3900–6000 K): moderate, Sun-like cycle.
    /// - F (6000–7000 K): weak spots, thin convection zone.
    /// - A and hotter (> 7000 K): radiative envelope, no granulation or spots;
    ///   fast rotation, weak corona.
    public static func typical(temperatureK t: Float, radiusSolar: Double = 1, seed: UInt64 = 1) -> StarSurface {
        var s = mainSequence(temperatureK: t, scale: giantGranulationScale(radiusSolar: radiusSolar), seed: seed)
        // Giants (#112): slow, quiet envelopes; few spots, no flares.
        if radiusSolar > 5 {
            s.activity *= 0.4
            s.flareRate = 0
            s.rotationPeriodSeconds *= 3
            s.differentialRotation = min(s.differentialRotation, 0.1)
        }
        return s
    }

    /// Largest granulation scale: red supergiants show only a handful of
    /// convection cells across the disc (Betelgeuse, Chiavassa et al. 2010).
    public static let maxGranulationScale = 30.0

    /// Cell size relative to the Sun for a star of `radiusSolar`: 1 up to
    /// 5 R☉, then growing with the radius (cells scale with the pressure
    /// scale height, ∝ R²/M), so Arcturus (25 R☉) gets about 11 and stars
    /// above ~66 R☉ the maximum of 30.
    public static func giantGranulationScale(radiusSolar r: Double) -> Double {
        r > 5 ? min(max(1, r / 2.2), maxGranulationScale) : 1
    }

    static func mainSequence(temperatureK t: Float, scale: Double, seed: UInt64) -> StarSurface {
        switch t {
        case ..<3900:
            return StarSurface(activity: 0.85, cyclePhase: 0.5, rotationPeriodSeconds: 40, differentialRotation: 0.05,
                               convective: true, granulationScale: scale, flareRate: 3, seed: seed)
        case ..<6000:
            return StarSurface(activity: t < 5200 ? 0.6 : 0.5, cyclePhase: 0.35, rotationPeriodSeconds: 60,
                               differentialRotation: 0.2, convective: true, granulationScale: scale,
                               flareRate: 0.5, seed: seed)
        case ..<7000:
            return StarSurface(activity: 0.25, cyclePhase: 0.35, rotationPeriodSeconds: 30, differentialRotation: 0.25,
                               convective: true, granulationScale: scale, flareRate: 0.2, seed: seed)
        default:
            return StarSurface(activity: 0.05, cyclePhase: 0, rotationPeriodSeconds: 15, differentialRotation: 0.05,
                               convective: false, granulationScale: scale, flareRate: 0, seed: seed)
        }
    }

    /// Mean latitude (radians) of the spot belts at the current cycle phase:
    /// about 30° at the start of a cycle, 8° at its end (Spörer).
    public var spotLatitudeRadians: Double {
        (30 - 22 * cyclePhase) * .pi / 180
    }

    /// Angular velocity at `latitude` relative to the equator (Ω/Ω_eq).
    public func rotationRate(latitude: Double) -> Double {
        let s = sin(latitude)
        return 1 - differentialRotation * s * s
    }

    /// Number of spot groups drawn: none on radiative stars, up to about 14 on
    /// very active ones; the cycle modulates it (few at minimum).
    public var spotGroupCount: Int {
        guard convective else { return 0 }
        let cycle = 0.25 + 0.75 * sin(.pi * cyclePhase)
        return Int((activity * 14 * cycle).rounded())
    }

    /// Prominence loops anchored on the surface (up to 10, about half of
    /// them on the far side at any time).
    public var prominenceCount: Int {
        Int((activity * 10).rounded())
    }
}
