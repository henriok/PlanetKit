import Foundation

/// Named bodies with their FAB codes, from the FAB document's calibration
/// table (Sol) and illustrative protoplanets. Used for tests and presets.
public struct CatalogueEntry: Hashable, Sendable {
    /// Body name.
    public let name: String
    /// System the body belongs to ("Sol").
    public let system: String
    /// Its FAB code from the calibration table.
    public let code: FABCode
    /// `*` in the document: lore too thin to lock A/B; F is reliable.
    public let uncertain: Bool
    /// Free-text note from the table.
    public let note: String
    /// Overrides on top of the FAB preset (illustrative examples only).
    public var radiusKm: Double? = nil
    /// Adds a debris ring (illustrative protoplanets).
    public var debrisRing: Bool = false

    /// An entry; register extra ones with `Catalogue`.
    public init(name: String, system: String, code: FABCode, uncertain: Bool = false, note: String = "",
                radiusKm: Double? = nil, debrisRing: Bool = false) {
        self.name = name; self.system = system; self.code = code
        self.uncertain = uncertain; self.note = note
        self.radiusKm = radiusKm; self.debrisRing = debrisRing
    }

    /// Stable id of the catalogue system's star: `"Sol"` for Sol (the shared,
    /// language-neutral catalogue id), else a slug of the system name.
    public var starId: String { system == "Sol" ? PlanetSystem.solStarId : SystemBody.slug(system) }

    /// Stable body id: a slug of the name ("Moon" → "moon").
    public var bodyId: String { SystemBody.slug(name) }

    /// The body's seed, derived like any other body's: `PlanetSeed.derive(starId:bodyId:)`.
    public var seed: UInt64 { PlanetSeed.derive(starId: starId, bodyId: bodyId) }

    /// The preset for this body with its overrides applied, with its own
    /// derived seed unless one is given.
    public func spec(seed: UInt64? = nil) -> PlanetSpec {
        var s = PlanetSpec.preset(code, seed: seed ?? self.seed)
        s.name = name
        if let r = radiusKm { s.radiusKm = r }
        if debrisRing { s.hasRings = true }
        Self.bodyOverrides[name]?(&s)
        return s
    }
}

extension CatalogueEntry {
    /// Real-body look for well-known Sol bodies on top of the FAB preset:
    /// the FAB class says what kind of world it is, these say what it looks like.
    static let bodyOverrides: [String: @Sendable (inout PlanetSpec) -> Void] = [
        "Mars": { s in
            s.radiusKm = 3_390; s.rockColor = [0.50, 0.26, 0.14]; s.atmosphereDensity = 0.12
            s.atmosphereColor = [0.85, 0.6, 0.45]; s.cloudCoverage = 0.04; s.iceCoverage = 0.04
            s.plateCount = 7; s.mountainHeightKm = 21; s.craterDensity = 0.35; s.vegetation = 0
            s.axialTiltDeg = 25.2; s.aurora = 0
        },
        "Venus": { s in
            s.radiusKm = 6_052; s.cloudCoverage = 1; s.cloudColor = [1.0, 0.92, 0.70]
            s.atmosphereColor = [0.95, 0.80, 0.50]; s.haze = 0.4; s.axialTiltDeg = 177; s.aurora = 0
        },
        "Titan": { s in
            s.radiusKm = 2_575; s.cloudCoverage = 0.3; s.cloudColor = [0.88, 0.46, 0.16]
            s.atmosphereColor = [0.90, 0.50, 0.20]; s.atmosphereDensity = 1.5; s.haze = 0.9
            s.waterCoverage = 0.05; s.oceanColor = [0.04, 0.03, 0.02]; s.aurora = 0
        },
        "Europa": { s in
            // Young ice shell: few craters; long ridge belts and broad
            // plates instead (tectonic-like ice), smooth between them.
            s.radiusKm = 1_561; s.craterDensity = 0.06; s.plateCount = 12; s.mountainHeightKm = 2.5
            s.rockColor = [0.80, 0.76, 0.70]
        },
        "Io": { s in
            s.radiusKm = 1_822; s.craterDensity = 0; s.volcanism = 0.85; s.plateCount = 0
            s.mountainHeightKm = 10; s.rockColor = [0.78, 0.68, 0.30]; s.iceCoverage = 0
            s.atmosphereDensity = 0.01
        },
        "Moon": { s in s.radiusKm = 1_737 },
        "Mercury": { s in
            // Moon-like cratered rock, a touch warmer and brighter; almost no axial tilt.
            s.radiusKm = 2_440; s.rockColor = [0.21, 0.195, 0.175]; s.axialTiltDeg = 0.03
        },
        "Uranus": { s in
            // Nearly featureless pale cyan haze; rolls on its side (97.8°); narrow dark rings.
            s.radiusKm = 25_559; s.axialTiltDeg = 97.8
            s.bandColorA = [0.66, 0.86, 0.89]; s.bandColorB = [0.58, 0.80, 0.85]
            s.hasRings = true; s.ringInnerRadii = 1.64; s.ringOuterRadii = 2.0
        },
        "Neptune": { s in s.radiusKm = 24_622; s.axialTiltDeg = 28.3 },
        "Saturn": { s in s.axialTiltDeg = 26.7; s.ringInnerRadii = 1.24; s.ringOuterRadii = 2.27 }
    ]
}

/// The named bodies PlanetKit knows, for presets and tests.
public enum Catalogue {
    /// Built-in bodies (Sol and protoplanets) followed by any registered at runtime.
    public static var entries: [CatalogueEntry] { builtIn + registry.entries }

    /// Bodies shipped with PlanetKit: Sol calibration bodies and protoplanet examples.
    public static let builtIn: [CatalogueEntry] = raw.map { row in
        let text = row.code.replacingOccurrences(of: "*", with: "")
        guard let code = FABCode(text) else { preconditionFailure("Catalogue code \(row.code) for \(row.name) is malformed") }
        return CatalogueEntry(name: row.name, system: row.system, code: code, uncertain: row.code.hasSuffix("*"), note: row.note)
    } + protoplanets

    /// Adds bodies from the app (for example a private world-building catalogue).
    /// An entry with the same name as an existing one replaces it.
    public static func register(_ new: [CatalogueEntry]) { registry.add(new) }

    /// Removes every registered body; the built-in ones stay.
    public static func removeRegistered() { registry.clear() }

    /// Reads a JSON catalogue and registers its bodies; returns them.
    /// Format: an array of `{ "system", "name", "fab", "uncertain"?, "note"?, "radiusKm"?, "debrisRing"? }`.
    /// `fab` may end in `*` (uncertain), and `name` may list several bodies ("Pa, Ti").
    @discardableResult
    public static func load(from url: URL) throws -> [CatalogueEntry] {
        let list = try decode(Data(contentsOf: url))
        register(list)
        return list
    }

    /// Registers every `*.json` catalogue in a folder (for example a private
    /// world-building folder outside the repository); returns the bodies.
    @discardableResult
    public static func load(directory: URL) throws -> [CatalogueEntry] {
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension.lowercased() == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        return try files.flatMap { try load(from: $0) }
    }

    /// Parses a JSON catalogue without registering it.
    public static func decode(_ data: Data) throws -> [CatalogueEntry] {
        struct Row: Decodable {
            var system: String, name: String, fab: String
            var uncertain: Bool?, note: String?, radiusKm: Double?, debrisRing: Bool?
        }
        return try JSONDecoder().decode([Row].self, from: data).flatMap { row -> [CatalogueEntry] in
            let text = row.fab.replacingOccurrences(of: "*", with: "")
            guard let code = FABCode(text) else {
                throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Invalid FAB code \(row.fab) for \(row.name)"))
            }
            return row.name.split(separator: ",").map {
                CatalogueEntry(name: $0.trimmingCharacters(in: .whitespaces), system: row.system, code: code,
                               uncertain: row.uncertain ?? row.fab.hasSuffix("*"), note: row.note ?? "",
                               radiusKm: row.radiusKm, debrisRing: row.debrisRing ?? false)
            }
        }
    }

    private static let registry = Registry()

    /// Registered entries, guarded by a lock (read from any thread).
    private final class Registry: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [CatalogueEntry] = []
        var entries: [CatalogueEntry] { lock.lock(); defer { lock.unlock() }; return list }
        func add(_ new: [CatalogueEntry]) {
            lock.lock(); defer { lock.unlock() }
            let names = Set(new.map { $0.name.lowercased() })
            list = list.filter { !names.contains($0.name.lowercased()) } + new
        }
        func clear() { lock.lock(); list = []; lock.unlock() }
    }

    /// Illustrative protoplanets (F:N, F:O): the document's calibration
    /// bodies plus examples across sizes and atmospheres.
    private static let protoplanets: [CatalogueEntry] = [
        .init(name: "Proto-Earth", system: "Protoplanets", code: FABCode("NEA")!, uncertain: false,
              note: "Earth just after the Theia impact (~4.5 Ga): steam over a magma ocean, debris ring. → F.",
              radiusKm: 6_371, debrisRing: true),
        .init(name: "Proto-Venus", system: "Protoplanets", code: FABCode("NGA")!, uncertain: false,
              note: "Young Venus: rock vapour and CO₂ over a cooling magma ocean. → E.", radiusKm: 6_052),
        .init(name: "Proto-Mars", system: "Protoplanets", code: FABCode("NEA")!, uncertain: false,
              note: "Mars-sized embryo, steam atmosphere, crust forming quickly. → E.", radiusKm: 3_390),
        .init(name: "Hot planetesimal", system: "Protoplanets", code: FABCode("NCA")!, uncertain: false,
              note: "Mini body, magma ocean in near vacuum; outgassing lost to space. → A.", radiusKm: 1_200),
        .init(name: "Proto-super-Earth", system: "Protoplanets", code: FABCode("NGA")!, uncertain: false,
              note: "Super-Earth embryo after a giant collision, thick rock vapour, wide debris ring. → J.",
              radiusKm: 10_500, debrisRing: true),
        .init(name: "Proto-Jupiter", system: "Protoplanets", code: FABCode("OFA")!, uncertain: false,
              note: "Jupiter during accretion: swollen, glowing H/He envelope. → T.", radiusKm: 140_000),
        .init(name: "Proto-Saturn", system: "Protoplanets", code: FABCode("OFA")!, uncertain: false,
              note: "Smaller accreting giant, cooler glow. → S.", radiusKm: 95_000),
        .init(name: "Proto-super-Jupiter", system: "Protoplanets", code: FABCode("OFA")!, uncertain: false,
              note: "Massive accreting giant, about 3 RJ, bright formation heat. → U.", radiusKm: 210_000)
    ]

    /// The entry called `name`, or nil.
    public static func entry(named name: String) -> CatalogueEntry? {
        // Registered bodies win over built-in ones with the same name.
        let all = entries
        return all.last { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// Names of all systems with entries.
    public static var systems: [String] {
        var seen = Set<String>()
        return entries.map(\.system).filter { seen.insert($0).inserted }
    }

    // Name groups ("Pa, Ti, Po") are expanded to one row per body.
    private static let raw: [(system: String, name: String, code: String, note: String)] = expand([
        ("Sol", "Mercury", "ACA", ""),
        ("Sol", "Earth", "FAC", ""),
        ("Sol", "Moon", "ACA", ""),
        ("Sol", "Mars", "EBA", ""),
        ("Sol", "Venus", "EEA", ""),
        ("Sol", "Europa", "CCA", ""),
        ("Sol", "Io", "ACA", "Most volcanic body known: sulphur plains, lava lakes, plumes."),
        ("Sol", "Titan", "BGA", ""),
        ("Sol", "Phobos", "MCA", ""),
        ("Sol", "Jupiter", "TFA", ""),
        ("Sol", "Saturn", "SFA", ""),
        ("Sol", "Uranus", "QFA", ""),
        ("Sol", "Neptune", "QFA", "")
    ])

    private static func expand(_ rows: [(String, String, String, String)]) -> [(system: String, name: String, code: String, note: String)] {
        rows.flatMap { system, names, code, note in
            names.split(separator: ",").map { (system, $0.trimmingCharacters(in: .whitespaces), code, note) }
        }
    }
}
