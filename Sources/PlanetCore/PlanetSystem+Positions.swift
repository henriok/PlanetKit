import Foundation
import simd

/// Physical positions in a hierarchy (#26). All results are in the system
/// frame (y up, star at the origin); units are in the function names.
public extension PlanetSystem {
    /// Position of a body or barycentre relative to the star, in AU, at `years`.
    /// Flat bodies give exactly `Orbit.positionAU(of:in:years:)`.
    func positionAU(ofId id: String, years: Double) throws -> SIMD3<Double> {
        guard let n = node(id) else { throw HierarchyError.missingParent(id: id, parentId: id) }
        let local = try localOffsetKm(of: n, years: years) / Units.kmPerAU
        if let p = n.parentId { return try positionAU(ofId: p, years: years) + local }
        // Around the star.
        switch n {
        case let .body(b): return Orbit.positionAU(of: b, in: self, years: years)
        case let .barycentre(c):
            let el = Self.elements(c, au: c.orbitAU ?? 0)
            return Orbit.positionAU(of: el, meanAnomaly: c.phase + 2 * .pi * years / periodYears(of: el))
        }
    }

    /// Position relative to an ancestor (`relativeTo`, nil: the star), in km.
    func localPositionKm(ofId id: String, relativeTo ancestor: String?, years: Double) throws -> SIMD3<Double> {
        let a = try ancestor.map { try positionAU(ofId: $0, years: years) } ?? .zero
        return (try positionAU(ofId: id, years: years) - a) * Units.kmPerAU
    }

    /// Orbital period in years of a body or barycentre around its parent, using
    /// the enclosed mass (pair members: the pair's period). `usesTestParticle`
    /// is true for an ordinary moon without a mass (period from the host alone).
    func orbitPeriodYears(ofId id: String) throws -> (years: Double, usesTestParticle: Bool) {
        guard let n = node(id) else { throw HierarchyError.missingParent(id: id, parentId: id) }
        guard let p = n.parentId else {
            switch n {
            case let .body(b): return (periodYears(of: b), false)
            case let .barycentre(c): return (periodYears(of: Self.elements(c, au: c.orbitAU ?? 0)), false)
            }
        }
        if case let .body(b) = n, b.component != nil, case let .barycentre(c)? = node(p), let pair = c.pairOrbit {
            return (Self.kepler(km: pair.separationKm, massKg: try enclosedMassKg(of: c.id)), false)
        }
        // Host mass: the parent's subtree without this node's own subtree.
        let own = try enclosedMassKg(of: id)
        let host = try enclosedMassKg(of: p) - own
        let km: Double = switch n {
        case let .body(b): b.orbitKm ?? 0
        case let .barycentre(c): c.orbitKm ?? 0
        }
        let testParticle: Bool = if case let .body(b) = n { b.massKg == nil } else { false }
        return (Self.kepler(km: km, massKg: host + own), testParticle)
    }

    // MARK: Helpers

    /// Offset from the parent, in km (zero for nodes orbiting the star).
    internal func localOffsetKm(of n: Node, years: Double) throws -> SIMD3<Double> {
        guard let p = n.parentId else { return .zero }
        switch n {
        case let .body(b):
            if let comp = b.component, case let .barycentre(c)? = node(p), let pair = c.pairOrbit {
                // One relative vector r (secondary − primary), split by mass.
                let m = bodies.filter { $0.parentId == c.id && $0.component != nil }
                let m1 = m.first { $0.component == .primary }?.massKg ?? 1
                let m2 = m.first { $0.component == .secondary }?.massKg ?? 1
                let total = try enclosedMassKg(of: c.id)
                let el = SystemBody(spec: b.spec, orbitAU: pair.separationKm, phase: pair.phase, inclinationDeg: pair.inclinationDeg,
                                    eccentricity: pair.eccentricity, argumentOfPeriapsisDeg: pair.argumentOfPeriapsisDeg,
                                    longitudeOfAscendingNodeDeg: pair.longitudeOfAscendingNodeDeg)
                let period = Self.kepler(km: pair.separationKm, massKg: total)
                let r = Orbit.positionAU(of: el, meanAnomaly: pair.phase + 2 * .pi * years / period)
                return comp == .primary ? -r * (m2 / (m1 + m2)) : r * (m1 / (m1 + m2))
            }
            var el = b; el.orbitAU = b.orbitKm ?? 0
            let period = try orbitPeriodYears(ofId: b.id).years
            return Orbit.positionAU(of: el, meanAnomaly: b.phase + 2 * .pi * years / period)
        case let .barycentre(c):
            let el = Self.elements(c, au: c.orbitKm ?? 0)
            let period = try orbitPeriodYears(ofId: c.id).years
            return Orbit.positionAU(of: el, meanAnomaly: c.phase + 2 * .pi * years / period)
        }
    }

    /// Kepler III in years for a semi-major axis in km around a total mass in kg.
    internal static func kepler(km: Double, massKg: Double) -> Double {
        let a = km * 1000
        return 2 * .pi * (a * a * a / (Units.G * max(massKg, 1))).squareRoot() / Units.secondsPerYear
    }

    /// A barycentre's orbit as `SystemBody` elements (the distance in whichever unit is passed).
    internal static func elements(_ c: Barycentre, au: Double) -> SystemBody {
        SystemBody(id: c.id, spec: .preset(FABCode("FAC")!), orbitAU: au, phase: c.phase, inclinationDeg: c.inclinationDeg,
                   eccentricity: c.eccentricity, argumentOfPeriapsisDeg: c.argumentOfPeriapsisDeg,
                   longitudeOfAscendingNodeDeg: c.longitudeOfAscendingNodeDeg)
    }
}
