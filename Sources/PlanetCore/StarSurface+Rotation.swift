import Foundation

/// Fast rotators (#112): Roche-model shape and gravity darkening, and coding
/// that keeps older files (no `rotationFraction`) loading as round stars.
public extension StarSurface {
    /// Highest spin share drawn; at 1 the equator would shed mass.
    static let maxRotationFraction = 0.95

    /// Equatorial over polar radius of a rigidly rotating Roche star spinning
    /// at `rotationFraction` ω of break-up. Solves the equipotential
    /// 1/x + (4/27) ω² x² = 1 for the equator (Collins 1963), so 1 at ω = 0
    /// and 1.5 at break-up. Vega (ω ≈ 0.9) gets about 1.23.
    var oblateness: Double { Self.oblateness(rotationFraction) }

    /// Equatorial over polar radius at `omega` of break-up (see `oblateness`).
    static func oblateness(_ omega: Double) -> Double {
        let w2 = min(max(omega, 0), 1) * min(max(omega, 0), 1)
        guard w2 > 0 else { return 1 }
        // Newton on f(x) = 1/x + (4/27) w² x² − 1, starting at the round star.
        var x = 1.0
        for _ in 0..<40 {
            let f = 1 / x + 4 / 27 * w2 * x * x - 1
            let d = -1 / (x * x) + 8 / 27 * w2 * x
            guard abs(d) > 1e-12 else { break }
            let n = min(max(x - f / d, 1), 1.5)
            if abs(n - x) < 1e-12 { x = n; break }
            x = n
        }
        return x
    }

    /// Effective temperature at `latitude` relative to the pole, von Zeipel
    /// (T⁴ ∝ g_eff) with β = 0.25 for radiative envelopes. 1 at the poles,
    /// lower towards the equator on a fast rotator (Vega's equator ~0.75).
    func gravityDarkening(latitude: Double) -> Double {
        let w = min(max(rotationFraction, 0), Self.maxRotationFraction)
        guard w > 0 else { return 1 }
        let re = oblateness
        let c = cos(latitude), s = sin(latitude)
        // Radius along the Roche surface, interpolated in the ellipse that
        // matches the polar (1) and equatorial (re) radii.
        let r = 1 / ((c * c) / (re * re) + s * s).squareRoot()
        // Effective gravity in units of GM/Rp²: gravity minus centrifugal.
        let omega2 = 8 / 27 * w * w   // Ω² Rp³ / GM at break-up scaling
        let gr = -1 / (r * r) + omega2 * r * c * c
        let gt = omega2 * r * s * c
        let g = (gr * gr + gt * gt).squareRoot()
        return pow(g, 0.25)
    }

    /// Area-weighted mean of `gravityDarkening` over the surface, the
    /// reference that keeps a fast rotator's overall brightness.
    var meanGravityDarkening: Double {
        guard rotationFraction > 0 else { return 1 }
        var sum = 0.0, weight = 0.0
        for k in 0..<64 {
            let lat = (Double(k) + 0.5) / 64 * .pi - .pi / 2
            sum += gravityDarkening(latitude: lat) * cos(lat)
            weight += cos(lat)
        }
        return sum / weight
    }
}

extension StarSurface {
    /// Measured fast rotators (#112), as share of break-up ω (interferometry:
    /// Aufdenberg et al. 2006, Monnier et al. 2007, Che et al. 2011). Vega
    /// is seen almost pole-on, so its flattening hardly shows from Earth.
    public static var vega: StarSurface { fastRotator(0.9, seed: 1) }
    /// Altair at 0.92 of break-up.
    public static var altair: StarSurface { fastRotator(0.92, seed: 2) }
    /// Regulus, close to break-up.
    public static var regulus: StarSurface { fastRotator(maxRotationFraction, seed: 3) }

    static func fastRotator(_ w: Double, seed: UInt64) -> StarSurface {
        StarSurface(activity: 0.05, cyclePhase: 0, rotationPeriodSeconds: 10, differentialRotation: 0.05,
                    convective: false, granulationScale: 1, flareRate: 0, seed: seed, rotationFraction: w)
    }

    enum CodingKeys: String, CodingKey {
        case activity, cyclePhase, rotationPeriodSeconds, differentialRotation, convective, granulationScale,
             flareRate, seed, rotationFraction
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(activity: try c.decode(Double.self, forKey: .activity),
                  cyclePhase: try c.decode(Double.self, forKey: .cyclePhase),
                  rotationPeriodSeconds: try c.decode(Double.self, forKey: .rotationPeriodSeconds),
                  differentialRotation: try c.decode(Double.self, forKey: .differentialRotation),
                  convective: try c.decode(Bool.self, forKey: .convective),
                  granulationScale: try c.decode(Double.self, forKey: .granulationScale),
                  flareRate: try c.decode(Double.self, forKey: .flareRate),
                  seed: try c.decode(UInt64.self, forKey: .seed),
                  rotationFraction: try c.decodeIfPresent(Double.self, forKey: .rotationFraction) ?? 0)
    }

    /// Round stars write no `rotationFraction`, so their JSON is unchanged.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(activity, forKey: .activity)
        try c.encode(cyclePhase, forKey: .cyclePhase)
        try c.encode(rotationPeriodSeconds, forKey: .rotationPeriodSeconds)
        try c.encode(differentialRotation, forKey: .differentialRotation)
        try c.encode(convective, forKey: .convective)
        try c.encode(granulationScale, forKey: .granulationScale)
        try c.encode(flareRate, forKey: .flareRate)
        try c.encode(seed, forKey: .seed)
        if rotationFraction > 0 { try c.encode(rotationFraction, forKey: .rotationFraction) }
    }
}
