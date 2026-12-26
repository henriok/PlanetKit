import Foundation
import simd

/// A comet on an eccentric orbit (#115): a nucleus, a coma and two tails
/// that grow near perihelion. The dust tail is curved, yellowish and lags
/// along the orbit; the ion tail is straight, blue and points directly
/// away from the star. Carried in `PlanetSystem.comets`.
public struct Comet: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    /// Display name.
    public var name: String
    /// Perihelion distance in AU.
    public var perihelionAU: Double
    /// Eccentricity, 0.5 … 0.999 (long-period comets near 1).
    public var eccentricity: Double
    /// Inclination to the system plane, degrees.
    public var inclinationDeg: Double
    /// Longitude of the ascending node, degrees.
    public var longitudeOfAscendingNodeDeg: Double
    /// Argument of perihelion, degrees.
    public var argumentOfPeriapsisDeg: Double
    /// Mean anomaly at years = 0 (radians).
    public var phase: Double
    /// Nucleus radius in km (Halley ≈ 5.5).
    public var nucleusKm: Double
    /// Gas and dust production 0 … 2 (1 = Halley-like).
    public var activity: Double
    /// Seed for the nucleus and jets.
    public var seed: UInt64

    /// A comet on a Kepler orbit; see the properties for units.
    public init(id: String, name: String, perihelionAU: Double, eccentricity: Double, inclinationDeg: Double = 10,
                longitudeOfAscendingNodeDeg: Double = 0, argumentOfPeriapsisDeg: Double = 0, phase: Double = 0,
                nucleusKm: Double = 5, activity: Double = 1, seed: UInt64 = 1) {
        self.id = id
        self.name = name
        self.perihelionAU = max(perihelionAU, 0.003)
        self.eccentricity = min(max(eccentricity, 0), 0.999)
        self.inclinationDeg = inclinationDeg
        self.longitudeOfAscendingNodeDeg = longitudeOfAscendingNodeDeg
        self.argumentOfPeriapsisDeg = argumentOfPeriapsisDeg
        self.phase = phase
        self.nucleusKm = max(nucleusKm, 0.05)
        self.activity = min(max(activity, 0), 2)
        self.seed = seed
    }

    /// Semi-major axis, AU.
    public var semiMajorAxisAU: Double { perihelionAU / (1 - eccentricity) }
    /// Aphelion distance, AU.
    public var aphelionAU: Double { semiMajorAxisAU * (1 + eccentricity) }

    /// The orbit as a body, so the shared Kepler code places it.
    public var orbitBody: SystemBody {
        SystemBody(id: id, spec: PlanetSpec.preset(FABCode("DAA")!, seed: seed), orbitAU: semiMajorAxisAU, phase: phase, inclinationDeg: inclinationDeg,
                   eccentricity: eccentricity, argumentOfPeriapsisDeg: argumentOfPeriapsisDeg,
                   longitudeOfAscendingNodeDeg: longitudeOfAscendingNodeDeg)
    }

    /// Position in AU (same frame as `Orbit.positionAU`) at `years`.
    public func positionAU(years: Double, starMassSolar: Double = 1) -> SIMD3<Double> {
        let period = (pow(semiMajorAxisAU, 3) / max(starMassSolar, 1e-3)).squareRoot()
        return Orbit.positionAU(of: orbitBody, meanAnomaly: phase + 2 * .pi * years / period)
    }

    /// Velocity direction (unit) at `years`.
    public func velocityDirection(years: Double, starMassSolar: Double = 1) -> SIMD3<Double> {
        let period = (pow(semiMajorAxisAU, 3) / max(starMassSolar, 1e-3)).squareRoot()
        let dt = period * 1e-4
        let d = positionAU(years: years + dt, starMassSolar: starMassSolar)
            - positionAU(years: years - dt, starMassSolar: starMassSolar)
        let l = simd_length(d)
        return l > 0 ? d / l : SIMD3(1, 0, 0)
    }

    /// Tail and coma strength 0 … ~2 at distance `au` from a star of
    /// `luminositySolar`: sublimation switches on inside ~3 AU (scaled by
    /// √L), growing ∝ r⁻² towards perihelion.
    public func activity(au r: Double, luminositySolar: Double = 1) -> Double {
        let onset = 3 * max(luminositySolar, 1e-4).squareRoot()
        let x = r / onset
        guard x < 1.6 else { return 0 }
        let fade = x < 1 ? 1 : max(0, 1 - (x - 1) / 0.6)
        return min(activity * fade / max(x * x, 0.04), 2.5) / 2.5 * 2
    }

    /// Display tail length as a share of the comet's display distance from
    /// the star (ion tail; the dust tail is ~0.6 of it).
    public func tailLength(au r: Double, luminositySolar: Double = 1) -> Double {
        0.5 * min(activity(au: r, luminositySolar: luminositySolar), 2) / 2
    }
}

public extension Comet {
    /// 1P/Halley: q = 0.586 AU, e = 0.967, i = 162° (retrograde), 76 yr.
    static let halley = Comet(id: "halley", name: "1P/Halley", perihelionAU: 0.586, eccentricity: 0.967,
                              inclinationDeg: 162.2, longitudeOfAscendingNodeDeg: 59.4, argumentOfPeriapsisDeg: 112.0,
                              phase: -0.12, nucleusKm: 5.5, activity: 1, seed: 1)
    /// A Kreutz sungrazer: q ≈ 0.005 AU, e ≈ 0.9999 → 0.999 here.
    static let sungrazer = Comet(id: "sungrazer", name: "Kreutz sungrazer", perihelionAU: 0.006, eccentricity: 0.999,
                                 inclinationDeg: 144, longitudeOfAscendingNodeDeg: 0, argumentOfPeriapsisDeg: 80,
                                 phase: -0.002, nucleusKm: 1, activity: 1.6, seed: 2)
    /// Hale–Bopp (C/1995 O1): long period, q = 0.914 AU, very active.
    static let haleBopp = Comet(id: "hale-bopp", name: "C/1995 O1 Hale–Bopp", perihelionAU: 0.914, eccentricity: 0.995,
                                inclinationDeg: 89.4, longitudeOfAscendingNodeDeg: 282.5, argumentOfPeriapsisDeg: 130.6,
                                phase: -0.0006, nucleusKm: 30, activity: 2, seed: 3)
}

public extension PlanetSystem {
    /// Sol with Halley, Hale–Bopp and a sungrazer (#115).
    static var solWithComets: PlanetSystem {
        var s = sol
        s.comets = [.halley, .haleBopp, .sungrazer]
        return s
    }
}
