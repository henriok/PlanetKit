import Foundation

/// Which member of a binary pair a body is (#26).
public enum PairComponent: String, Codable, Sendable {
    /// The heavier member; the pair orbit is the secondary around it.
    case primary
    /// The lighter member.
    case secondary
}

/// The relative orbit of a binary pair: the secondary around the primary,
/// in the system reference frame (same elements and conventions as `Orbit`).
public struct PairOrbit: Codable, Sendable, Equatable {
    /// Relative semi-major axis in km.
    public var separationKm: Double
    /// Mean anomaly at time 0, radians.
    public var phase: Double
    /// Inclination to the system plane, degrees.
    public var inclinationDeg: Double
    /// Eccentricity, 0 ≤ e < 1.
    public var eccentricity: Double
    /// Argument of periapsis, degrees.
    public var argumentOfPeriapsisDeg: Double
    /// Longitude of the ascending node, degrees.
    public var longitudeOfAscendingNodeDeg: Double

    /// A relative orbit; defaults are circular and in the system plane.
    public init(separationKm: Double, phase: Double = 0, inclinationDeg: Double = 0, eccentricity: Double = 0,
                argumentOfPeriapsisDeg: Double = 0, longitudeOfAscendingNodeDeg: Double = 0) {
        self.separationKm = separationKm; self.phase = phase; self.inclinationDeg = inclinationDeg
        self.eccentricity = eccentricity; self.argumentOfPeriapsisDeg = argumentOfPeriapsisDeg
        self.longitudeOfAscendingNodeDeg = longitudeOfAscendingNodeDeg
    }
}

/// A non-rendered reference node (#26): the centre of mass of everything
/// whose `parentId` is this id. It has its own orbit (around the star in AU,
/// or around another node in km) and never a `PlanetSpec` or seed. Its mass
/// is never stored; see `PlanetSystem.enclosedMassKg(of:)`.
public struct Barycentre: Codable, Sendable, Equatable {
    public var id: String
    /// Display name.
    public var name: String
    /// Barycentre or body this orbits; nil orbits the star.
    public var parentId: String?
    /// Exactly one of `orbitAU` (around the star) or `orbitKm` (around a node).
    public var orbitAU: Double?
    /// Semi-major axis around the parent node, km.
    public var orbitKm: Double?
    /// Mean anomaly at time 0, radians.
    public var phase: Double
    /// Inclination to the system plane, degrees.
    public var inclinationDeg: Double
    /// Eccentricity, 0 ≤ e < 1.
    public var eccentricity: Double
    /// Argument of periapsis, degrees.
    public var argumentOfPeriapsisDeg: Double
    /// Longitude of the ascending node, degrees.
    public var longitudeOfAscendingNodeDeg: Double
    /// Set when two children are pair components.
    public var pairOrbit: PairOrbit?

    /// A barycentre; set exactly one of `orbitAU` and `orbitKm`, unless it is a pair component.
    public init(id: String, name: String, parentId: String? = nil, orbitAU: Double? = nil, orbitKm: Double? = nil,
                phase: Double = 0, inclinationDeg: Double = 0, eccentricity: Double = 0,
                argumentOfPeriapsisDeg: Double = 0, longitudeOfAscendingNodeDeg: Double = 0, pairOrbit: PairOrbit? = nil) {
        self.id = id; self.name = name; self.parentId = parentId; self.orbitAU = orbitAU; self.orbitKm = orbitKm
        self.phase = phase; self.inclinationDeg = inclinationDeg; self.eccentricity = eccentricity
        self.argumentOfPeriapsisDeg = argumentOfPeriapsisDeg; self.longitudeOfAscendingNodeDeg = longitudeOfAscendingNodeDeg
        self.pairOrbit = pairOrbit
    }
}

/// A rejected hierarchy, naming the offending id.
public enum HierarchyError: Error, Equatable, Sendable {
    /// Two nodes share this id.
    case duplicateId(String)
    /// `id` names a parent that does not exist.
    case missingParent(id: String, parentId: String)
    /// Following parents from this id returns to it.
    case cycle(String)
    /// Neither or both of the AU/km distances on an orbit-bearing node.
    case orbitDistance(String)
    /// A pair component has its own distance (its position comes from `pairOrbit`).
    case componentHasDistance(String)
    /// A body needs a mass for the orbit and has none.
    case missingMass(String)
    /// A mass is zero, negative or not finite.
    case invalidMass(String)
    /// An orbit distance is zero, negative or not finite.
    case invalidDistance(String)
    /// An eccentricity is outside 0 ≤ e < 1.
    case invalidEccentricity(String)
    /// A barycentre with a `pairOrbit` needs exactly one primary and one secondary.
    case pairComponents(String)
    /// Components without a parent barycentre that has a `pairOrbit`.
    case componentOutsidePair(String)

    /// Stable code for fixtures and UI, e.g. "missingMass.charon".
    public var code: String {
        switch self {
        case let .duplicateId(i): "duplicateId.\(i)"
        case let .missingParent(i, _): "missingParent.\(i)"
        case let .cycle(i): "cycle.\(i)"
        case let .orbitDistance(i): "orbitDistance.\(i)"
        case let .componentHasDistance(i): "componentHasDistance.\(i)"
        case let .missingMass(i): "missingMass.\(i)"
        case let .invalidMass(i): "invalidMass.\(i)"
        case let .invalidDistance(i): "invalidDistance.\(i)"
        case let .invalidEccentricity(i): "invalidEccentricity.\(i)"
        case let .pairComponents(i): "pairComponents.\(i)"
        case let .componentOutsidePair(i): "componentOutsidePair.\(i)"
        }
    }
}

/// Mass and distance units.
public enum Units {
    /// Kilometres per astronomical unit (IAU 2012).
    public static let kmPerAU = 149_597_870.7
    /// Earth mass, kg.
    public static let earthMassKg = 5.9722e24
    /// Solar mass, kg.
    public static let solarMassKg = 1.98847e30
    /// Gravitational constant, m³ kg⁻¹ s⁻².
    public static let G = 6.674_30e-11
    /// Seconds per Julian year.
    public static let secondsPerYear = 365.25 * 86_400
}
