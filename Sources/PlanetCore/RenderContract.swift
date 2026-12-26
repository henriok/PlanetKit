import Foundation

/// The shared render contract: the one way PlanetKit, PlanetGen and Galaxy
/// Simulator turn a star and a body into a `PlanetSpec`.
///
/// Hosts describe *facts* (FAB code, size, orbit, tilt, rings) in a
/// `BodyFacts` and the star in the `PlanetSystem`; they never patch the
/// resulting spec. Same input, same spec, in every app (checked by the
/// golden fixtures in `RenderContractFixtures`).
///
/// Rules:
/// - **Seed:** `facts.seed`, else `PlanetSeed.derive(starId:bodyId:)` for
///   every body, Sol's planets included (star id `"Sol"`).
/// - **Look:** a catalogue body (Sol, matching name and FAB code) starts from
///   its catalogue spec; any other body from `PlanetSpec.preset`.
/// - **Civilisation:** only catalogue bodies keep the preset's population
///   and tech level (Earth's cities). Every other body has none unless the
///   host sets `civilisation`.
/// - **Axial tilt:** degrees, 0…180, measured from the orbit normal, with
///   values above 90 meaning retrograde rotation (Venus 177, Uranus 97.8).
///   PlanetKit applies it as a rotation of +tilt about the orbit-frame z
///   axis. A host whose frame tilts the other way passes its value as is
///   and converts only its own frame (Galaxy Simulator used to negate).
/// - **Rings:** `facts.rings` when given; `nil` keeps the look's rings
///   (Saturn, Uranus, debris rings of protoplanets).
/// - **Star:** temperature, insolation and star disc always come from the
///   system and the orbit (`PlanetSystem.spec(of:)`).
public struct BodyFacts: Sendable, Equatable, Codable {
    /// Stable id within the system; also the seed's `bodyId`.
    public var id: String
    /// Display name.
    public var name: String
    /// FAB code; picks the look.
    public var fab: FABCode
    /// Semi-major axis in AU.
    public var orbitAU: Double
    /// Radius in km; nil keeps the look's radius.
    public var radiusKm: Double?
    /// Axial tilt in degrees (see the type documentation); nil keeps the look's tilt.
    public var axialTiltDeg: Double?
    /// Ring extent in planet radii; nil keeps the look's rings, `.none` removes them.
    public var rings: Rings?
    /// Explicit seed (for example from `PlanetForge`); nil derives one.
    public var seed: UInt64?
    /// Settlements and night lights; nil follows the rule above.
    public var civilisation: Bool?
    /// Mean anomaly at time 0, radians.
    public var phase: Double
    /// Inclination to the system plane, degrees.
    public var inclinationDeg: Double
    /// Eccentricity.
    public var eccentricity: Double
    /// Argument of periapsis, degrees.
    public var argumentOfPeriapsisDeg: Double
    /// Longitude of the ascending node, degrees.
    public var longitudeOfAscendingNodeDeg: Double

    /// Ring override.
    public enum Rings: Sendable, Equatable, Codable {
        /// No rings.
        case none
        /// Rings between `inner` and `outer` planet radii.
        case radii(inner: Float, outer: Float)
    }

    /// `phase` is the mean anomaly at time 0 in radians; angles otherwise in
    /// degrees (see `Orbit` for the frame).
    public init(id: String, name: String, fab: FABCode, orbitAU: Double, radiusKm: Double? = nil,
                axialTiltDeg: Double? = nil, rings: Rings? = nil, seed: UInt64? = nil, civilisation: Bool? = nil,
                phase: Double = 0, inclinationDeg: Double = 0, eccentricity: Double = 0,
                argumentOfPeriapsisDeg: Double = 0, longitudeOfAscendingNodeDeg: Double = 0) {
        self.id = id; self.name = name; self.fab = fab; self.orbitAU = orbitAU
        self.radiusKm = radiusKm; self.axialTiltDeg = axialTiltDeg; self.rings = rings
        self.seed = seed; self.civilisation = civilisation
        self.phase = phase; self.inclinationDeg = inclinationDeg; self.eccentricity = eccentricity
        self.argumentOfPeriapsisDeg = argumentOfPeriapsisDeg; self.longitudeOfAscendingNodeDeg = longitudeOfAscendingNodeDeg
    }

    enum CodingKeys: String, CodingKey {
        case id, name, fab, orbitAU, radiusKm, axialTiltDeg, rings, seed, civilisation, phase, inclinationDeg
        case eccentricity, argumentOfPeriapsisDeg, longitudeOfAscendingNodeDeg
    }

    /// Orbital elements are optional in JSON (0 = circular, in the plane).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(String.self, forKey: .id), name: try c.decode(String.self, forKey: .name),
                  fab: try c.decode(FABCode.self, forKey: .fab), orbitAU: try c.decode(Double.self, forKey: .orbitAU),
                  radiusKm: try c.decodeIfPresent(Double.self, forKey: .radiusKm),
                  axialTiltDeg: try c.decodeIfPresent(Double.self, forKey: .axialTiltDeg),
                  rings: try c.decodeIfPresent(Rings.self, forKey: .rings),
                  seed: try c.decodeIfPresent(UInt64.self, forKey: .seed),
                  civilisation: try c.decodeIfPresent(Bool.self, forKey: .civilisation),
                  phase: try c.decodeIfPresent(Double.self, forKey: .phase) ?? 0,
                  inclinationDeg: try c.decodeIfPresent(Double.self, forKey: .inclinationDeg) ?? 0,
                  eccentricity: try c.decodeIfPresent(Double.self, forKey: .eccentricity) ?? 0,
                  argumentOfPeriapsisDeg: try c.decodeIfPresent(Double.self, forKey: .argumentOfPeriapsisDeg) ?? 0,
                  longitudeOfAscendingNodeDeg: try c.decodeIfPresent(Double.self, forKey: .longitudeOfAscendingNodeDeg) ?? 0)
    }
}

/// The contract version and the facts-to-spec function shared by all hosts.
public enum RenderContract {
    /// Bumped when the same facts start producing a different spec, or the
    /// same spec a different render. Version 2 (#94 step 2): the generator
    /// draws authored `features`, band palettes, ring colours and gaps,
    /// highland colours and authored ice caps. A spec without them renders
    /// as in version 1.
    public static let version = 2

    /// The catalogue entry a body inherits its look from: a Sol body whose
    /// name (or id) and FAB code match the catalogue. Only the star id `"Sol"`
    /// is Sol (exact case).
    public static func catalogueEntry(for facts: BodyFacts, starId: String?) -> CatalogueEntry? {
        guard starId == PlanetSystem.solStarId else { return nil }
        let e = Catalogue.entry(named: facts.name) ?? Catalogue.entry(named: facts.id)
        guard let e, e.system == "Sol", e.code == facts.fab else { return nil }
        return e
    }

    /// The body's spec without the star applied.
    public static func bodySpec(_ facts: BodyFacts, starId: String?) -> PlanetSpec {
        var s: PlanetSpec
        if let entry = catalogueEntry(for: facts, starId: starId) {
            s = entry.spec(seed: facts.seed ?? PlanetSeed.derive(starId: starId ?? "", bodyId: facts.id))
            if facts.civilisation == false { s.population = 0; s.techLevel = 0 }
        } else {
            let seed = facts.seed ?? PlanetSeed.derive(starId: starId ?? "", bodyId: facts.id)
            s = PlanetSpec.preset(facts.fab, seed: seed, civilisation: facts.civilisation ?? false)
        }
        s.name = facts.name
        if let r = facts.radiusKm { s.radiusKm = r }
        if let t = facts.axialTiltDeg { s.axialTiltDeg = Float(min(180, max(0, t))) }
        switch facts.rings {
        case .none?: s.hasRings = false
        case .radii(let inner, let outer)?: s.hasRings = true; s.ringInnerRadii = inner; s.ringOuterRadii = outer
        case nil: break
        }
        return s
    }

    /// A system body from facts.
    public static func body(_ facts: BodyFacts, starId: String?) -> SystemBody {
        SystemBody(id: facts.id, spec: bodySpec(facts, starId: starId), orbitAU: facts.orbitAU,
                   phase: facts.phase, inclinationDeg: facts.inclinationDeg, eccentricity: facts.eccentricity,
                   argumentOfPeriapsisDeg: facts.argumentOfPeriapsisDeg,
                   longitudeOfAscendingNodeDeg: facts.longitudeOfAscendingNodeDeg)
    }

    /// The full render spec: body facts plus the star (temperature, insolation, star disc).
    public static func spec(_ facts: BodyFacts, in system: PlanetSystem) -> PlanetSpec {
        system.spec(of: body(facts, starId: system.starId))
    }
}

public extension PlanetSystem {
    /// A system from a star and body facts, following `RenderContract`.
    init(name: String, starId: String?, starTemperatureK: Float, starRadiusSolar: Double,
         starLuminositySolar: Double, starMassSolar: Double, spectralClass: String? = nil, facts: [BodyFacts]) {
        self.init(name: name, starId: starId, starTemperatureK: starTemperatureK, starRadiusSolar: starRadiusSolar,
                  starLuminositySolar: starLuminositySolar, starMassSolar: starMassSolar, spectralClass: spectralClass,
                  bodies: facts.map { RenderContract.body($0, starId: starId) })
    }
}
