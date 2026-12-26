import Foundation

/// Golden fixtures for the stellar model (#27): inputs and the values every
/// host must resolve. PlanetKit's tests check them; PlanetGen and Galaxy
/// Simulator can run `StellarFixtures.check(try .bundled)` in their tests.
public struct StellarFixtures: Codable, Sendable, Equatable {
    /// `StellarModel.version` the fixtures were made with.
    public var modelVersion: Int
    /// The cases.
    public var cases: [Case]

    /// One expected resolution. `error` is set instead of the values when the
    /// input must be rejected.
    public struct Case: Codable, Sendable, Equatable {
        /// Case name.
        public var name: String
        /// Stage passed to the model.
        public var stage: StellarStage
        /// Input passed to the model.
        public var input: StellarInput
        /// Expected temperature, K.
        public var temperatureK: Double?
        /// Expected radius, R☉.
        public var radiusSolar: Double?
        /// Expected luminosity, L☉.
        public var luminositySolar: Double?
        /// Expected mass, M☉.
        public var massSolar: Double?
        /// Expected temperature class.
        public var temperatureClass: String?
        /// Fields expected to be derived.
        public var derived: [StellarField]?
        /// Downstream values for a body at 1 AU: insolation (Earth = 1),
        /// star angular diameter in degrees, orbital period in years.
        public var insolationAt1AU: Double?
        /// Star angular diameter at 1 AU, degrees.
        public var angularDiameterDegAt1AU: Double?
        /// Orbital period at 1 AU, years.
        public var periodYearsAt1AU: Double?
        /// `StellarModelError.code` when the input must be rejected.
        public var error: String?

        /// A case; leave the values nil when `error` is set.
        public init(name: String, stage: StellarStage, input: StellarInput, temperatureK: Double? = nil,
                    radiusSolar: Double? = nil, luminositySolar: Double? = nil, massSolar: Double? = nil,
                    temperatureClass: String? = nil, derived: [StellarField]? = nil, insolationAt1AU: Double? = nil,
                    angularDiameterDegAt1AU: Double? = nil, periodYearsAt1AU: Double? = nil, error: String? = nil) {
            self.name = name; self.stage = stage; self.input = input; self.temperatureK = temperatureK
            self.radiusSolar = radiusSolar; self.luminositySolar = luminositySolar; self.massSolar = massSolar
            self.temperatureClass = temperatureClass; self.derived = derived; self.insolationAt1AU = insolationAt1AU
            self.angularDiameterDegAt1AU = angularDiameterDegAt1AU; self.periodYearsAt1AU = periodYearsAt1AU; self.error = error
        }
    }

    /// A fixture set.
    public init(modelVersion: Int, cases: [Case]) { self.modelVersion = modelVersion; self.cases = cases }

    /// The fixtures shipped with PlanetKit.
    public static var bundled: StellarFixtures {
        get throws {
            guard let url = Bundle.module.url(forResource: "stellar-model", withExtension: "json", subdirectory: "Fixtures") else {
                throw CocoaError(.fileNoSuchFile)
            }
            return try JSONDecoder().decode(StellarFixtures.self, from: Data(contentsOf: url))
        }
    }

    /// What this build resolves for `name`, `stage` and `input`.
    public static func make(_ name: String, _ stage: StellarStage, _ input: StellarInput) -> Case {
        do {
            let s = try StellarModel.resolve(stage: stage, input: input)
            let sys = PlanetSystem(name: name, starTemperatureK: Float(s.temperatureK), starRadiusSolar: s.radiusSolar,
                                   starLuminositySolar: s.luminositySolar, starMassSolar: s.massSolar, bodies: [])
            let body = SystemBody(spec: .preset(FABCode("FAC")!), orbitAU: 1)
            return Case(name: name, stage: stage, input: input, temperatureK: s.temperatureK, radiusSolar: s.radiusSolar,
                        luminositySolar: s.luminositySolar, massSolar: s.massSolar,
                        temperatureClass: s.temperatureClass?.description,
                        derived: s.derived.sorted { $0.rawValue < $1.rawValue },
                        insolationAt1AU: sys.insolation(of: body),
                        angularDiameterDegAt1AU: sys.starAngularDiameter(of: body) * 180 / .pi,
                        periodYearsAt1AU: sys.periodYears(of: body), error: nil)
        } catch let e as StellarModelError {
            return Case(name: name, stage: stage, input: input, error: e.code)
        } catch {
            return Case(name: name, stage: stage, input: input, error: "unknown")
        }
    }

    /// Mismatches between this build and the fixtures, one line per field.
    /// Empty means the host resolves the same stars.
    public static func check(_ f: StellarFixtures) -> [String] {
        var out: [String] = []
        if f.modelVersion != StellarModel.version { out.append("modelVersion \(f.modelVersion) ≠ \(StellarModel.version)") }
        for c in f.cases {
            let a = make(c.name, c.stage, c.input)
            func cmp(_ field: String, _ x: Double?, _ y: Double?) {
                switch (x, y) {
                case let (x?, y?) where abs(x - y) <= max(1e-12, abs(y) * 1e-9): break
                case (nil, nil): break
                default: out.append("\(c.name): \(field) \(x.map { "\($0)" } ?? "nil") ≠ \(y.map { "\($0)" } ?? "nil")")
                }
            }
            if a.error != c.error { out.append("\(c.name): error \(a.error ?? "nil") ≠ \(c.error ?? "nil")") }
            if a.temperatureClass != c.temperatureClass { out.append("\(c.name): class \(a.temperatureClass ?? "nil") ≠ \(c.temperatureClass ?? "nil")") }
            if a.derived != c.derived { out.append("\(c.name): derived differs") }
            cmp("temperatureK", a.temperatureK, c.temperatureK)
            cmp("radiusSolar", a.radiusSolar, c.radiusSolar)
            cmp("luminositySolar", a.luminositySolar, c.luminositySolar)
            cmp("massSolar", a.massSolar, c.massSolar)
            cmp("insolationAt1AU", a.insolationAt1AU, c.insolationAt1AU)
            cmp("angularDiameterDegAt1AU", a.angularDiameterDegAt1AU, c.angularDiameterDegAt1AU)
            cmp("periodYearsAt1AU", a.periodYearsAt1AU, c.periodYearsAt1AU)
        }
        return out
    }

    /// The reference cases (used to write the bundled file).
    public static var referenceCases: [Case] {
        [make("Sun (main sequence, mass)", .mainSequence, .mainSequenceMass(massSolar: 1)),
         make("Red dwarf 0.2 M☉", .mainSequence, .mainSequenceMass(massSolar: 0.2)),
         make("A star 2 M☉", .mainSequence, .mainSequenceMass(massSolar: 2)),
         make("B star 10 M☉", .mainSequence, .mainSequenceMass(massSolar: 10)),
         make("TRAPPIST-1 (T, R)", .mainSequence, .radiative(.temperatureRadius, first: 2566, second: 0.114, massSolar: 0.09)),
         make("Sun (T, L)", .mainSequence, .radiative(.temperatureLuminosity, first: 5772, second: 1, massSolar: 1)),
         make("Arcturus (T, R)", .giant, .radiative(.temperatureRadius, first: 4286, second: 25.4, massSolar: 1.08)),
         make("Giant (R, L)", .giant, .radiative(.radiusLuminosity, first: 10, second: 50, massSolar: 2)),
         make("Sirius B (mass, T)", .whiteDwarf, .whiteDwarfMass(massSolar: 1.02, temperatureK: 25_000)),
         make("White dwarf (T, R)", .whiteDwarf, .radiative(.temperatureRadius, first: 8000, second: 0.013, massSolar: 0.6)),
         make("Rejected: 30 M☉ main sequence", .mainSequence, .mainSequenceMass(massSolar: 30)),
         make("Rejected: giant from mass", .giant, .mainSequenceMass(massSolar: 1)),
         make("Rejected: 1.4 M☉ white dwarf", .whiteDwarf, .whiteDwarfMass(massSolar: 1.4, temperatureK: 10_000)),
         make("Rejected: zero radius", .mainSequence, .radiative(.temperatureRadius, first: 5772, second: 0, massSolar: 1))]
    }
}
