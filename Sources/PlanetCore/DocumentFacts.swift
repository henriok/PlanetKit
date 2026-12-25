import Foundation

/// What a `.planet` or `.planetsystem` file holds, for previews (Quick Look,
/// file browsers, share sheets). Decodes either format by its `format` field,
/// so a host can hand over any file and branch on the result.
public enum PlanetFileContent: Sendable, Equatable {
    case planet(PlanetSpec)
    case system(PlanetSystem)

    public enum LoadError: Error, Equatable, CustomStringConvertible {
        case unknownFormat(String)
        public var description: String {
            switch self {
            case .unknownFormat(let f): "Not a PlanetKit file (format \"\(f)\")."
            }
        }
    }

    /// Decodes a `.planet` or `.planetsystem` file (any supported version).
    public static func decode(_ data: Data) throws -> PlanetFileContent {
        struct Header: Decodable { let format: String? }
        let format = (try? JSONDecoder().decode(Header.self, from: data))?.format ?? "missing"
        if format == PlanetDocument.formatIdentifier || PlanetDocument.legacyFormatIdentifiers.contains(format) {
            return .planet(try PlanetDocument.decode(data).spec)
        }
        if format == PlanetSystemDocument.formatIdentifier {
            return .system(try PlanetSystemDocument.decode(data).system)
        }
        throw LoadError.unknownFormat(format)
    }

    public static func read(from url: URL) throws -> PlanetFileContent { try decode(Data(contentsOf: url)) }

    /// Display name: the planet's or the system's name.
    public var name: String {
        switch self {
        case .planet(let s): s.name
        case .system(let s): s.name
        }
    }

    /// Key facts as label/value rows, in display order (English, units included).
    public var facts: [DocumentFact] {
        switch self {
        case .planet(let s): DocumentFact.rows(for: s)
        case .system(let s): DocumentFact.rows(for: s)
        }
    }
}

/// One label/value row of a preview's fact table.
public struct DocumentFact: Sendable, Equatable, Hashable {
    public var label: String
    public var value: String
    public init(_ label: String, _ value: String) { self.label = label; self.value = value }
}

public extension DocumentFact {
    /// Key facts for one planet: size, seed, star, tilt, then surface or giant
    /// properties, atmosphere and optional effects.
    static func rows(for s: PlanetSpec) -> [DocumentFact] {
        var out: [DocumentFact] = []
        out.append(.init("Class", "\(s.fab.description) · \(kindName(s.fab.kind))"))
        out.append(.init("Radius", "\(grouped(Int(s.radiusKm))) km (\(String(format: "%.2f", s.radiusKm / 6_371)) R⊕)"))
        out.append(.init("Seed", "0x" + String(s.seed, radix: 16, uppercase: true)))
        out.append(.init("Star", "\(Int(s.starTemperatureK)) K"))
        out.append(.init("Axial tilt", String(format: "%.1f°", s.axialTiltDeg)))
        if s.fab.isGiant {
            if s.hasRings { out.append(.init("Rings", String(format: "%.2f–%.2f radii", s.ringInnerRadii, s.ringOuterRadii))) }
        } else {
            out.append(.init("Water", percent(s.waterCoverage)))
            out.append(.init("Vegetation", percent(s.vegetation)))
            out.append(.init("Ice caps", percent(s.iceCoverage)))
            out.append(.init("Mountains", String(format: "%.1f km", s.mountainHeightKm)))
            out.append(.init("Plates", "\(s.plateCount)"))
            out.append(.init("Craters", percent(s.craterDensity)))
            if s.volcanism > 0 { out.append(.init("Volcanism", percent(s.volcanism))) }
            if s.population > 0 {
                out.append(.init("Population", percent(s.population)))
                out.append(.init("Tech level", percent(s.techLevel)))
            }
            if s.hasRings { out.append(.init("Debris ring", String(format: "%.2f–%.2f radii", s.ringInnerRadii, s.ringOuterRadii))) }
        }
        out.append(.init("Atmosphere", String(format: "%.2f × Earth", s.atmosphereDensity)))
        // Formation heat, not starlight, sets a magma ocean's surface (#105).
        if s.fab.physical == "N" { out.append(.init("Surface", "Magma ocean, 300–1 250 °C")) }
        if !s.fab.isGiant { out.append(.init("Clouds", percent(s.cloudCoverage))) }
        if s.haze > 0 { out.append(.init("Haze", percent(s.haze))) }
        if s.aurora > 0 { out.append(.init("Aurora", percent(s.aurora))) }
        if !s.features.isEmpty { out.append(.init("Features", "\(s.features.count)")) }
        return out
    }

    /// Key facts for a star system: the star (or black hole), counts of
    /// bodies, moons, pairs and belts, the habitable zone and variability.
    static func rows(for s: PlanetSystem) -> [DocumentFact] {
        var out: [DocumentFact] = []
        if let star = s.starName, star != s.name { out.append(.init("Star", star)) }
        let cls = s.spectralClass.map { "\($0) · " } ?? ""
        out.append(.init("Star type", "\(cls)\(Int(s.starTemperatureK)) K"))
        out.append(.init("Star size", String(format: "%.2f R☉ · %.2f L☉ · %.2f M☉",
                                              s.starRadiusSolar, s.starLuminositySolar, s.starMassSolar)))
        if let v = s.variability {
            out.append(.init("Variable", "\(variableName(v.kind)), " + String(format: "%.3g d, %.2f mag", v.periodDays, v.amplitudeMag)))
        }
        if let bh = s.blackHole {
            var text = String(format: "%.1f M☉", bh.massSolar)
            if bh.showAccretionDisk { text += ", accretion disk" }
            out.append(.init("Black hole", text))
            if let c = bh.companion, c.enabled {
                out.append(.init("Companion", String(format: "%.2f M☉, %d K", c.massSolar, Int(c.temperatureK))))
            }
        }
        if let ns = s.neutronStar {
            let kind = ["pulsar": "Pulsar", "magnetar": "Magnetar", "millisecond": "Millisecond pulsar"][ns.kind.rawValue] ?? "Neutron star"
            let period = ns.spinPeriodSeconds < 1 ? String(format: "%.1f ms", ns.spinPeriodSeconds * 1000)
                                                  : String(format: "%.2f s", ns.spinPeriodSeconds)
            out.append(.init(kind, String(format: "%.2f M☉, %.0f km, ", ns.massSolar, ns.radiusKm) + period))
            if let c = ns.companion, c.enabled {
                out.append(.init("Companion", String(format: "%.2f M☉, %d K", c.massSolar, Int(c.temperatureK))))
            }
        }
        if let cb = s.closeBinary {
            let kind = ["detached": "Detached", "semiDetached": "Semi-detached", "contact": "Contact"][cb.kind.rawValue] ?? ""
            out.append(.init("Close binary", String(format: "%@, q = %.2f, %.3g d", kind, cb.massRatio, cb.periodDays)))
            out.append(.init("Companion", String(format: "%d K", Int(cb.secondaryTemperatureK))))
        }
        for c in s.comets {
            out.append(.init("Comet", String(format: "%@, q %.3g AU, e %.3g", c.name, c.perihelionAU, c.eccentricity)))
        }
        if let d = s.protoplanetaryDisk {
            out.append(.init("Disk", String(format: "%.0f–%.0f AU, %d gaps", d.innerAU, d.outerAU, d.gaps.count)
                             + (d.jets ? ", jets" : "")))
        }
        if let w = s.starWind {
            let kind = ["redSupergiant": "Red supergiant", "blueSupergiant": "Blue supergiant",
                        "wolfRayet": "Wolf-Rayet", "luminousBlueVariable": "Luminous blue variable"][w.kind.rawValue] ?? "Wind"
            out.append(.init("Wind", "\(kind), \(Int(w.terminalVelocityKmS).formatted()) km/s"
                             + (w.pinwheel ? ", dust pinwheel" : "")))
        }
        if let n = s.nebula {
            let shape = ["shell": "Shell", "ring": "Ring", "bipolar": "Bipolar", "filaments": "Filaments",
                         "windNebula": "Pulsar wind nebula"][n.shape.rawValue] ?? "Nebula"
            out.append(.init("Nebula", String(format: "%@, %.2g ly, %@ yr", shape, n.radiusLy * 2,
                                               Int(n.ageYears).formatted())))
        }
        let top = s.bodies.filter { body in
            body.parentId == nil || s.barycentres.contains { $0.id == body.parentId && $0.parentId == nil }
        }
        let moons = s.bodies.count - top.count
        if !s.bodies.isEmpty {
            out.append(.init("Planets", "\(top.count)"))
            if moons > 0 { out.append(.init("Moons", "\(moons)")) }
        }
        let pairs = s.barycentres.filter { b in s.bodies.contains { $0.parentId == b.id && $0.component != nil } }
        if !pairs.isEmpty { out.append(.init("Pairs", pairs.map(\.name).joined(separator: ", "))) }
        if !s.belts.isEmpty {
            out.append(.init("Belts", s.belts.map { String(format: "%@ (%.1f–%.1f AU)", $0.name, $0.innerAU, $0.outerAU) }
                .joined(separator: ", ")))
        }
        if s.starLuminositySolar > 0 {
            let hz = s.habitableZone
            out.append(.init("Habitable zone", String(format: "%.2f–%.2f AU", hz.conservativeInnerAU, hz.conservativeOuterAU)))
            let inside = s.bodies.filter { s.habitability(of: $0) > 0.5 }.map(\.spec.name)
            if !inside.isEmpty { out.append(.init("In the zone", inside.joined(separator: ", "))) }
        }
        return out
    }

    /// One line per body for a system preview: name, class and orbit, moons
    /// indented under their host. Order follows `bodies`.
    static func bodyList(for s: PlanetSystem) -> [DocumentFact] {
        s.bodies.map { b in
            let depth = depthOf(b.id, in: s)
            let orbit = b.parentId == nil ? String(format: "%.2f AU", b.orbitAU)
                : b.orbitKm.map { "\(grouped(Int($0))) km" } ?? String(format: "%.2f AU", s.heliocentricAU(of: b))
            return DocumentFact(String(repeating: "  ", count: depth) + b.spec.name, "\(b.spec.fab.description) · \(orbit)")
        }
    }

    private static func depthOf(_ id: String, in s: PlanetSystem) -> Int {
        var d = 0, cur = s.parent(of: id)
        while let p = cur, d < 16 {
            if s.bodies.contains(where: { $0.id == p }) { d += 1 }
            cur = s.parent(of: p)
        }
        return d
    }

    private static func kindName(_ k: FABCode.BodyKind) -> String {
        switch k {
        case .micro: "minor body"
        case .solid: "rocky planet"
        case .iceGiant: "ice giant"
        case .gasGiant: "gas giant"
        case .brownDwarf: "brown dwarf"
        }
    }

    private static func variableName(_ k: StarVariability.Kind) -> String {
        switch k {
        case .cepheid: "Cepheid"
        case .rrLyrae: "RR Lyrae"
        case .mira: "Mira"
        case .semiRegular: "semi-regular"
        case .eclipsing: "eclipsing binary"
        }
    }

    private static func percent(_ v: Float) -> String { "\(Int((v * 100).rounded())) %" }
    private static func grouped(_ v: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "en_US_POSIX")
        f.groupingSeparator = " "
        f.usesGroupingSeparator = true
        return f.string(from: NSNumber(value: v)) ?? "\(v)"
    }
}
