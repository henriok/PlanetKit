import Foundation

/// Circumstellar habitable zone ("livszonen") after Kopparapu et al. (2014),
/// for an Earth-mass planet: the range of distances where liquid surface
/// water is possible for a rocky planet with an Earth-like atmosphere.
///
/// Each limit is an effective stellar flux S_eff(T_eff) relative to Earth's,
/// a 4th-order polynomial in T* = T_eff − 5780 K (valid 2600–7200 K; clamped
/// outside). The distance is d = √(L / S_eff) AU.
///
/// - Optimistic inner: *recent Venus* (Venus had no surface water ~1 Gyr ago).
/// - Conservative inner: *runaway greenhouse* (oceans evaporate).
/// - Conservative outer: *maximum greenhouse* (CO₂ clouds stop warming).
/// - Optimistic outer: *early Mars* (Mars had liquid water ~3.8 Gyr ago).
public struct HabitableZone: Sendable, Equatable {
    /// Recent-Venus limit, AU.
    public var optimisticInnerAU: Double
    /// Runaway-greenhouse limit, AU.
    public var conservativeInnerAU: Double
    /// Maximum-greenhouse limit, AU.
    public var conservativeOuterAU: Double
    /// Early-Mars limit, AU.
    public var optimisticOuterAU: Double

    /// One of the four Kopparapu limits.
    public enum Limit: CaseIterable, Sendable {
        /// Optimistic inner edge: Venus may have had water until about 1 billion years ago.
        case recentVenus
        /// Conservative inner edge: oceans evaporate.
        case runawayGreenhouse
        /// Conservative outer edge: CO₂ can no longer keep the surface warm.
        case maximumGreenhouse
        /// Optimistic outer edge: early Mars may have had liquid water.
        case earlyMars
        /// (S_eff☉, a, b, c, d) from Kopparapu et al. 2014, table 1 (1 M⊕).
        var coefficients: (Double, Double, Double, Double, Double) {
            switch self {
            case .recentVenus: return (1.776, 2.136e-4, 2.533e-8, -1.332e-11, -3.097e-15)
            case .runawayGreenhouse: return (1.107, 1.332e-4, 1.580e-8, -8.308e-12, -1.931e-15)
            case .maximumGreenhouse: return (0.356, 6.171e-5, 1.698e-9, -3.198e-12, -5.575e-16)
            case .earlyMars: return (0.320, 5.547e-5, 1.526e-9, -2.874e-12, -5.011e-16)
            }
        }
    }

    /// Effective flux (Earth = 1) at which `limit` applies for a star of `temperatureK`.
    public static func effectiveFlux(_ limit: Limit, temperatureK: Double) -> Double {
        let t = min(max(temperatureK, 2600), 7200) - 5780
        let (s, a, b, c, d) = limit.coefficients
        return s + a * t + b * t * t + c * t * t * t + d * t * t * t * t
    }

    /// The zone for a star of luminosity `l` (L☉) and effective temperature `t` (K).
    public init(luminositySolar l: Double, temperatureK t: Double) {
        func d(_ limit: Limit) -> Double { (max(l, 0) / Self.effectiveFlux(limit, temperatureK: t)).squareRoot() }
        optimisticInnerAU = d(.recentVenus)
        conservativeInnerAU = d(.runawayGreenhouse)
        conservativeOuterAU = d(.maximumGreenhouse)
        optimisticOuterAU = d(.earlyMars)
    }

    /// 0 outside, 0.5 in the optimistic margins, 1 in the conservative zone.
    public func habitability(au: Double) -> Double {
        if au >= conservativeInnerAU && au <= conservativeOuterAU { return 1 }
        if au >= optimisticInnerAU && au <= optimisticOuterAU { return 0.5 }
        return 0
    }
}

public extension PlanetSystem {
    /// Habitable zone of this system's star.
    var habitableZone: HabitableZone {
        HabitableZone(luminositySolar: starLuminositySolar, temperatureK: Double(starTemperatureK))
    }

    /// Habitability (0, 0.5, 1) of a body by its distance from the star;
    /// moons and pair members use their top-level ancestor's orbit.
    func habitability(of body: SystemBody) -> Double {
        habitableZone.habitability(au: heliocentricAU(of: body))
    }
}

public extension SystemLayout {
    /// Inverse of `orbitRadius(au:)`: AU for a display radius.
    static func au(displayRadius r: Double) -> Double {
        max(0, (pow(2, (r - 4) / 9) - 1) / 2)
    }
}
