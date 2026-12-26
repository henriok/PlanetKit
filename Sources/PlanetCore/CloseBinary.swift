import Foundation
import simd

/// A close binary where the stars change each other's shape (#113): both
/// lie on equipotentials of the Roche potential. Detached pairs are two
/// distorted stars, semi-detached ones (Algol, β Lyrae) have one star
/// filling its Roche lobe and feeding a stream (and optionally a disk) onto
/// the other, contact binaries (W UMa) share one peanut-shaped envelope.
///
/// Frame: separation a = 1, primary (mass 1) at the origin, secondary
/// (mass q) at +x, orbit in the x–y plane, rotation about +z.
public struct CloseBinary: Codable, Sendable, Hashable {
    /// New cases may be added in minor releases; switch with `@unknown default`
    /// or show `displayName`.
    public enum Kind: String, Codable, Sendable, CaseIterable {
        /// Both stars inside their Roche lobes (Spica).
        case detached
        /// One star fills its lobe and feeds the other through L1 (Algol, β Lyrae).
        case semiDetached
        /// Both overfill their lobes and share one envelope (W UMa).
        case contact
    }

    /// Detached, semi-detached or contact.
    public var kind: Kind
    /// Mass ratio q = M₂ / M₁ (0.05 … 1 with the primary the heavier star).
    public var massRatio: Double
    /// Primary size as a share of its Roche lobe (detached and
    /// semi-detached; 1 = filling). Ignored for contact binaries.
    public var primaryFill: Double
    /// Secondary size as a share of its lobe; semi-detached pairs use 1.
    public var secondaryFill: Double
    /// Contact fill-out factor 0 … 1: 0 = touching at L1, 1 = reaching L2.
    public var contactFill: Double
    /// Primary effective temperature, K.
    public var primaryTemperatureK: Double
    /// Secondary effective temperature, K.
    public var secondaryTemperatureK: Double
    /// Orbit inclination to the line of sight (90° = edge-on).
    public var inclinationDeg: Double
    /// Real orbital period in days (W UMa 0.33 d, β Lyrae 12.9 d).
    public var periodDays: Double
    /// Wall seconds per orbit on screen.
    public var displayCycleSeconds: Double
    /// Semi-detached: draw the stream from L1 and the disk round the gainer.
    public var showsStream: Bool
    /// Semi-detached: draw the accretion disk round the gainer.
    public var showsDisk: Bool

    /// A close binary; the defaults are a W UMa-like contact pair.
    public init(kind: Kind = .contact, massRatio: Double = 0.5, primaryFill: Double = 0.8, secondaryFill: Double = 0.8,
                contactFill: Double = 0.2, primaryTemperatureK: Double = 6000, secondaryTemperatureK: Double = 5800,
                inclinationDeg: Double = 80, periodDays: Double = 0.33, displayCycleSeconds: Double = 8,
                showsStream: Bool = false, showsDisk: Bool = false) {
        self.kind = kind
        self.massRatio = min(max(massRatio, 0.05), 1)
        self.primaryFill = min(max(primaryFill, 0.2), 1)
        self.secondaryFill = min(max(secondaryFill, 0.2), 1)
        self.contactFill = min(max(contactFill, 0), 1)
        self.primaryTemperatureK = min(max(primaryTemperatureK, 2000), 60_000)
        self.secondaryTemperatureK = min(max(secondaryTemperatureK, 2000), 60_000)
        self.inclinationDeg = min(max(inclinationDeg, 0), 180)
        self.periodDays = max(periodDays, 0.01)
        self.displayCycleSeconds = max(displayCycleSeconds, 0.5)
        self.showsStream = showsStream
        self.showsDisk = showsDisk
    }
}

public extension CloseBinary {
    /// Dimensionless Roche potential (Kopal): Ω = 1/r₁ + q(1/r₂ − x) + ½(1+q)(x²+y²).
    /// Larger Ω is deeper inside a star.
    package func potential(_ p: SIMD3<Double>) -> Double {
        let q = massRatio
        let r1 = max(simd_length(p), 1e-9)
        let r2 = max(simd_length(p - SIMD3(1, 0, 0)), 1e-9)
        return 1 / r1 + q * (1 / r2 - p.x) + 0.5 * (1 + q) * (p.x * p.x + p.y * p.y)
    }

    /// ∇Ω; its length is the local effective gravity (for gravity darkening).
    package func potentialGradient(_ p: SIMD3<Double>) -> SIMD3<Double> {
        let q = massRatio
        let d1 = p, d2 = p - SIMD3(1, 0, 0)
        let r1 = max(simd_length(d1), 1e-9), r2 = max(simd_length(d2), 1e-9)
        var g = -d1 / (r1 * r1 * r1) - q * d2 / (r2 * r2 * r2)
        g.x += -q + (1 + q) * p.x
        g.y += (1 + q) * p.y
        return g
    }

    /// x of a Lagrange point on the axis: L1 between the stars, L2 behind
    /// the secondary, L3 behind the primary. Bisection on ∂Ω/∂x.
    package func lagrangeX(_ point: Int) -> Double {
        let (lo0, hi0): (Double, Double) = point == 1 ? (1e-4, 1 - 1e-4) : point == 2 ? (1 + 1e-4, 3) : (-3, -1e-4)
        var lo = lo0, hi = hi0
        func f(_ x: Double) -> Double { potentialGradient(SIMD3(x, 0, 0)).x }
        let sLo = f(lo) > 0
        for _ in 0..<80 {
            let m = (lo + hi) / 2
            if (f(m) > 0) == sLo { lo = m } else { hi = m }
        }
        return (lo + hi) / 2
    }

    /// Ω at L1 (the critical Roche lobe) and at L2 (the outer contact limit).
    package var potentialL1: Double { potential(SIMD3(lagrangeX(1), 0, 0)) }
    /// Ω at L2, the outer contact limit.
    package var potentialL2: Double { potential(SIMD3(lagrangeX(2), 0, 0)) }

    /// Volume-equivalent Roche lobe radii (Eggleton 1983), in units of a.
    package var primaryLobeRadius: Double { Self.eggleton(1 / massRatio) }
    /// Volume-equivalent Roche lobe radius of the secondary, separations.
    package var secondaryLobeRadius: Double { Self.eggleton(massRatio) }

    /// Eggleton (1983): r_L / a for the star of mass ratio q = M_this / M_other.
    package static func eggleton(_ q: Double) -> Double {
        let c = pow(q, 1.0 / 3)
        return 0.49 * c * c / (0.6 * c * c + log(1 + c))
    }
}

extension CloseBinary.Kind {
    /// English name for labels; covers every case, so hosts need no switch.
    public var displayName: String {
        switch self {
        case .detached: "Detached"
        case .semiDetached: "Semi-detached"
        case .contact: "Contact"
        }
    }
}
