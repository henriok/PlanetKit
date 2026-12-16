import Foundation

/// Which member of a binary pair a body is (#26).
public enum PairComponent: String, Codable, Sendable {
    case primary, secondary
}

/// The relative orbit of a binary pair: the secondary around the primary,
/// in the system reference frame (same elements and conventions as `Orbit`).
public struct PairOrbit: Codable, Sendable, Equatable {
    /// Relative semi-major axis in km.
    public var separationKm: Double
    public var phase: Double
    public var inclinationDeg: Double
    public var eccentricity: Double
    public var argumentOfPeriapsisDeg: Double
    public var longitudeOfAscendingNodeDeg: Double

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
    public var name: String
    /// Barycentre or body this orbits; nil orbits the star.
    public var parentId: String?
    /// Exactly one of `orbitAU` (around the star) or `orbitKm` (around a node).
    public var orbitAU: Double?
    public var orbitKm: Double?
    public var phase: Double
    public var inclinationDeg: Double
    public var eccentricity: Double
    public var argumentOfPeriapsisDeg: Double
    public var longitudeOfAscendingNodeDeg: Double
    /// Set when two children are pair components.
    public var pairOrbit: PairOrbit?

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
    case duplicateId(String)
    case missingParent(id: String, parentId: String)
    case cycle(String)
    /// Neither or both of the AU/km distances on an orbit-bearing node.
    case orbitDistance(String)
    /// A pair component has its own distance (its position comes from `pairOrbit`).
    case componentHasDistance(String)
    case missingMass(String)
    case invalidMass(String)
    case invalidDistance(String)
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
    public static let kmPerAU = 149_597_870.7
    public static let earthMassKg = 5.9722e24
    public static let solarMassKg = 1.98847e30
    /// Gravitational constant, m³ kg⁻¹ s⁻².
    public static let G = 6.674_30e-11
    public static let secondsPerYear = 365.25 * 86_400
}
