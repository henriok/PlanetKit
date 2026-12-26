import Foundation

/// Golden fixtures for the render contract: reference stars and bodies with
/// the spec values every host must produce. PlanetKit's tests check them;
/// PlanetGen and Galaxy Simulator can run `RenderContractFixtures.check()`
/// (or compare their own pipeline against `bundled.bodies`) in their tests.
public struct RenderContractFixtures: Codable, Sendable, Equatable {
    /// `RenderContract.version` the fixtures were made with.
    public var contractVersion: Int
    /// Bodies and the spec values they must produce.
    public var bodies: [BodyCase]
    /// Stars and the planets `PlanetForge` must forge for them.
    public var forged: [ForgeCase]

    /// A reference star.
    public struct Star: Codable, Sendable, Equatable {
        public var id: String
        /// Display name.
        public var name: String
        /// Effective temperature, K.
        public var teffK: Double
        /// Radius, R☉.
        public var radiusSolar: Double
        /// Luminosity, L☉.
        public var luminositySolar: Double
        /// Mass, M☉.
        public var massSolar: Double
        /// Spectral type, if known.
        public var spectralClass: String?

        /// A reference star.
        public init(id: String, name: String, teffK: Double, radiusSolar: Double, luminositySolar: Double,
                    massSolar: Double, spectralClass: String? = nil) {
            self.id = id; self.name = name; self.teffK = teffK; self.radiusSolar = radiusSolar
            self.luminositySolar = luminositySolar; self.massSolar = massSolar; self.spectralClass = spectralClass
        }
    }

    /// Key spec values; floats are compared with a small tolerance.
    public struct Expected: Codable, Sendable, Equatable {
        /// FAB code.
        public var fab: String
        /// Seed.
        public var seed: UInt64
        /// Radius, km.
        public var radiusKm: Double
        /// Axial tilt, degrees.
        public var axialTiltDeg: Float
        /// Whether the spec has rings.
        public var hasRings: Bool
        /// Civilisation population.
        public var population: Float
        /// Star temperature applied to the spec, K.
        public var starTemperatureK: Float
        /// Insolation, Earth = 1.
        public var insolation: Float
        /// Star disc seen from the body, degrees.
        public var starAngularDiameterDeg: Float

        /// The key values of `s`.
        public init(_ s: PlanetSpec) {
            fab = s.fab.description; seed = s.seed; radiusKm = s.radiusKm; axialTiltDeg = s.axialTiltDeg
            hasRings = s.hasRings; population = s.population; starTemperatureK = s.starTemperatureK
            insolation = s.insolation; starAngularDiameterDeg = s.starAngularDiameterDeg
        }

        /// Differences from `other`, empty when they match.
        public func differences(from other: Expected) -> [String] {
            var out: [String] = []
            func close(_ a: Double, _ b: Double) -> Bool { abs(a - b) <= max(1e-4, abs(b) * 1e-4) }
            if fab != other.fab { out.append("fab \(fab) ≠ \(other.fab)") }
            if seed != other.seed { out.append("seed \(seed) ≠ \(other.seed)") }
            if hasRings != other.hasRings { out.append("hasRings \(hasRings) ≠ \(other.hasRings)") }
            for (name, a, b) in [("radiusKm", radiusKm, other.radiusKm),
                                 ("axialTiltDeg", Double(axialTiltDeg), Double(other.axialTiltDeg)),
                                 ("population", Double(population), Double(other.population)),
                                 ("starTemperatureK", Double(starTemperatureK), Double(other.starTemperatureK)),
                                 ("insolation", Double(insolation), Double(other.insolation)),
                                 ("starAngularDiameterDeg", Double(starAngularDiameterDeg), Double(other.starAngularDiameterDeg))]
            where !close(a, b) { out.append("\(name) \(a) ≠ \(b)") }
            return out
        }
    }

    /// A star, a body's facts and the spec values they must give.
    public struct BodyCase: Codable, Sendable, Equatable {
        /// The star.
        public var star: Star
        /// The body as a host describes it.
        public var facts: BodyFacts
        /// What `RenderContract` must produce.
        public var expected: Expected
        /// A body case.
        public init(star: Star, facts: BodyFacts, expected: Expected) { self.star = star; self.facts = facts; self.expected = expected }
    }

    /// Expected `PlanetForge` output for a star (checked in PlanetForge's tests).
    public struct ForgeCase: Codable, Sendable, Equatable {
        /// The star.
        public var star: Star
        /// Expected planets from the star outwards.
        public var planets: [ForgedBody]
        /// A forge case.
        public init(star: Star, planets: [ForgedBody]) { self.star = star; self.planets = planets }
    }

    /// One expected forged planet.
    public struct ForgedBody: Codable, Sendable, Equatable {
        public var id: String
        /// FAB code.
        public var fab: String
        /// Seed.
        public var seed: UInt64
        /// Semi-major axis, AU.
        public var orbitAU: Double
        /// An expected forged planet.
        public init(id: String, fab: String, seed: UInt64, orbitAU: Double) { self.id = id; self.fab = fab; self.seed = seed; self.orbitAU = orbitAU }
    }

    /// A fixture set.
    public init(contractVersion: Int, bodies: [BodyCase], forged: [ForgeCase]) {
        self.contractVersion = contractVersion; self.bodies = bodies; self.forged = forged
    }

    /// The fixtures shipped with PlanetKit.
    public static var bundled: RenderContractFixtures {
        get throws {
            guard let url = Bundle.module.url(forResource: "render-contract", withExtension: "json", subdirectory: "Fixtures") else {
                throw CocoaError(.fileNoSuchFile)
            }
            return try JSONDecoder().decode(RenderContractFixtures.self, from: Data(contentsOf: url))
        }
    }

    /// The system a body case renders in.
    public static func system(for star: Star) -> PlanetSystem {
        PlanetSystem(name: star.name, starId: star.id, starTemperatureK: Float(star.teffK), starRadiusSolar: star.radiusSolar,
                     starLuminositySolar: star.luminositySolar, starMassSolar: star.massSolar,
                     spectralClass: star.spectralClass, bodies: [])
    }

    /// What this PlanetKit build produces for a body case.
    public static func actual(_ c: BodyCase) -> Expected {
        Expected(RenderContract.spec(c.facts, in: system(for: c.star)))
    }

    /// Mismatches between this build and the fixtures, one line per field
    /// ("Earth: seed … ≠ …"). Empty means the host renders the same bodies.
    public static func check(_ fixtures: RenderContractFixtures) -> [String] {
        fixtures.bodies.flatMap { c in actual(c).differences(from: c.expected).map { "\(c.facts.name): \($0)" } }
    }
}
