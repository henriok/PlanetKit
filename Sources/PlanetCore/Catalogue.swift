import Foundation

/// Named bodies with their FAB codes, from the FAB document's calibration
/// table (Sol) and the Koïnon catalogue. Used for tests and presets.
public struct CatalogueEntry: Hashable, Sendable {
    public let name: String
    public let system: String
    public let code: FABCode
    /// `*` in the document: lore too thin to lock A/B; F is reliable.
    public let uncertain: Bool
    public let note: String
    /// Overrides on top of the FAB preset (illustrative examples only).
    public var radiusKm: Double? = nil
    public var debrisRing: Bool = false

    /// The preset for this body with its overrides applied.
    public func spec(seed: UInt64 = PlanetSpec.defaultSeed) -> PlanetSpec {
        var s = PlanetSpec.preset(code, seed: seed)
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
        "Neptune": { s in s.radiusKm = 24_622 },
        "Saturn": { s in s.ringInnerRadii = 1.24; s.ringOuterRadii = 2.27 }
    ]
}

public enum Catalogue {
    public static let entries: [CatalogueEntry] = raw.map { row in
        let text = row.code.replacingOccurrences(of: "*", with: "")
        guard let code = FABCode(text) else { preconditionFailure("Catalogue code \(row.code) for \(row.name) is malformed") }
        return CatalogueEntry(name: row.name, system: row.system, code: code, uncertain: row.code.hasSuffix("*"), note: row.note)
    } + protoplanets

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

    public static func entry(named name: String) -> CatalogueEntry? {
        entries.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    public static var systems: [String] {
        var seen = Set<String>()
        return entries.map(\.system).filter { seen.insert($0).inserted }
    }

    // Name groups ("Pa, Ti, Po") are expanded to one row per body.
    private static let raw: [(system: String, name: String, code: String, note: String)] = expand([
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
        ("Sol", "Neptune", "QFA", ""),

        ("Tharam", "Thau", "ACA", "Hot mini rock, airless."),
        ("Tharam", "Oru", "ACA", "Hot mini rock."),
        ("Tharam", "Koru", "ACA", "Hot mini rock; 0.55 R⊕."),
        ("Tharam", "Torum", "FAC", "1.8 bar, seasonal ice, sea and forest."),
        ("Tharam", "Aui", "ABA", "Mini rock, Mars-thin CO₂, sterile surface."),
        ("Tharam", "Thul", "ACA", "Cold mini rock."),
        ("Tharam", "Rau", "BCA", "Mini rock and ice."),
        ("Tharam", "Ormu", "QFA", "Cold ice giant."),
        ("Tharam", "Iru", "CBA", "Mini subsurface ocean, thin N₂."),
        ("Tharam", "Pa, Ti, Po, Ki, Om", "MCA", "Shepherds / ice rocks."),
        ("Tharam", "Arum, Korum, Ulum", "DCA", "Outer ice dwarfs."),

        ("Ak'dor", "Ak'dor-1", "ACA", "Hot, tidally locked, airless."),
        ("Ak'dor", "Ak'dor-2", "EBA", "Mars class, thin CO₂, subsurface ice."),
        ("Ak'dor", "Kyron", "FAC", "Home world."),
        ("Ak'dor", "Kuron", "ACA*", "Large moon; surface not described."),
        ("Ak'dor", "Dormek", "FAF", "Habitable; ecosystem managed by the Kyrosin."),
        ("Ak'dor", "Lenik-Un", "TFA", "Jupiter with rings."),
        ("Ak'dor", "Ak'dor-6", "QFA", "Metallic-coloured cold ice giant."),

        ("Niva", "Elira", "VFA", "2.5 MJ at 0.7 AU around an A star; hot super-giant."),
        ("Niva", "Shil'Nara", "VFA", "1.8 MJ, still hot."),
        ("Niva", "Thaan", "ECA", "Cold Mars mass."),
        ("Niva", "Rilani", "FAC", "Velari home world."),
        ("Niva", "Ilora", "ACA*", "Large mini moon."),
        ("Niva", "Renai", "ACA*", "Mini moon."),
        ("Niva", "Morian-Lei", "ECA", "Cold mid rock."),
        ("Niva", "Morian-Den", "ACA*", "Mini moon."),
        ("Niva", "Ruë", "QFA", "Cold ice giant."),
        ("Niva", "Mire", "QFA", "Cold ice giant."),

        ("Vitas", "Vardis", "VFA", "Jupiter mass at 0.5 AU; hot."),
        ("Vitas", "Mitla, Keua, Teska", "ACA*", "Mini, lunar mass."),
        ("Vitas", "Mesa", "JDC", "Super, land and sea, thick air."),
        ("Vitas", "Karnis", "HBG", "Cold mid, thin air, frozen ancient life."),
        ("Vitas", "Serran", "KDB", "Super, subsurface ocean, dense air, subglacial ecology."),
        ("Vitas", "Olmatzu, Neko", "ACA*", "Mini."),
        ("Vitas", "Keldum", "QFA", "Cold ice giant."),

        ("Karga Vagga", "Grunn", "UFA", "Cold super-Jupiter (~5 MJ); internal heat."),
        ("Karga Vagga", "Rok", "EBC", "No surface sea; cold thin air; radiation flora, complex cave biosphere."),
        ("Karga Vagga", "KV-2", "SFA", "Cold Saturn class."),
        ("Karga Vagga", "KV-3", "QFA", "Cold ice giant."),

        ("Selyx 3", "Zol", "ACA", "Hot mini, tidally locked, near vacuum."),
        ("Selyx 3", "Tov", "EEA", "Mid, dense toxic sulphur/metal air."),
        ("Selyx 3", "Sha", "ECA", "Mars mass, volcanic, negligible air."),
        ("Selyx 3", "Rel, Sen", "MCA", "Irregular small moons."),
        ("Selyx 3", "Sa-i", "FAG", "Terran, O₂ restored, collapsed megafauna."),
        ("Selyx 3", "Nyrn", "GDD", "Ocean/wetland, thick fog, hyper-rich ecology."),
        ("Selyx 3", "Ka-ir", "BCA", "Round belt dwarf."),
        ("Selyx 3", "Sa-e, Neh", "MCA", "Irregular."),
        ("Selyx 3", "Onet", "CCA", "Round, cryovolcanism."),
        ("Selyx 3", "The-en", "BCA", "Round, surface organics."),
        ("Selyx 3", "Vol", "UFA", "3 MJ, cold orbit."),
        ("Selyx 3", "Minar", "ACA", "Tidally heated mini moon."),
        ("Selyx 3", "Ha-e, Ku-e", "ACA*", "Small round ice moons."),
        ("Selyx 3", "Muël, Mo-e", "CCA", "Mini ice pair, cryovolcanism."),
        ("Selyx 3", "Yem", "DCA", "Mini ice dwarf, methane ice."),
        ("Selyx 3", "Ren", "DCA", "Companion to Yem."),

        ("Tal'Ashan", "Ketharis", "GAC", "Sea-island world, 0.8 g, temperate rainforest on islands and atolls."),
        ("Tal'Ashan", "Ish'qen, Sair'vesh", "MCA", "Two inner irregular moons."),
        ("Tal'Ashan", "Zhel'esk", "MCA", "Outer; a dead rock seen from the Zeltron base."),

        ("Herisson's star", "Si-sila", "FAD", "Limestone islands, sinkholes, shallow water, hyper-rich jungle.")
    ])

    private static func expand(_ rows: [(String, String, String, String)]) -> [(system: String, name: String, code: String, note: String)] {
        rows.flatMap { system, names, code, note in
            names.split(separator: ",").map { (system, $0.trimmingCharacters(in: .whitespaces), code, note) }
        }
    }
}
