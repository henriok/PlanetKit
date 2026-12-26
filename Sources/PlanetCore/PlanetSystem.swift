import Foundation
import simd

/// One star and its planets, as the galaxy simulator hands them over.
/// Orbits are circular (enough for a view); sizes and distances are real
/// values, compressed for display by `SystemLayout`.
public struct PlanetSystem: Codable, Sendable, Equatable {
    /// Display name.
    public var name: String
    /// Stable catalogue id of the star (for example "Sol" or a Gaia id).
    /// Seeds of bodies without their own derive from it (`PlanetSeed`).
    public var starId: String?
    /// Star surface temperature in kelvin (colour and the planets' light).
    public var starTemperatureK: Float
    /// Star radius in solar radii.
    public var starRadiusSolar: Double
    /// Star luminosity in solar luminosities (planet insolation).
    public var starLuminositySolar: Double
    /// Star mass in solar masses (orbital periods).
    public var starMassSolar: Double
    /// Spectral class for display, e.g. "M8V". Not used for rendering.
    public var spectralClass: String?
    /// How the star values were obtained (`nil`: catalogue values as stored). See `StarProvenance`.
    public var starProvenance: StarProvenance?
    /// Planets, moons and other rendered bodies.
    public var bodies: [SystemBody]
    /// Non-rendered reference nodes for moons and binary pairs (#26).
    public var barycentres: [Barycentre] = []
    /// Set when the system's primary is a black hole (#39). The star fields
    /// then describe the hole's visible companion, as in Galaxy Simulator's
    /// `black-holes` pack; render it with `BlackHoleRenderer`.
    public var blackHole: BlackHoleSystem?
    /// Neutron star or pulsar at the centre (#75); the star fields then
    /// describe it for orbits (mass) and light (luminosity, usually tiny).
    public var neutronStar: NeutronStarSystem?
    /// Close binary with Roche-distorted stars at the centre (#113).
    public var closeBinary: CloseBinary?
    /// Planetary nebula or supernova remnant round the centre (#73, #111).
    public var nebula: Nebula?
    /// Supergiant dust, Wolf-Rayet and LBV winds (#112).
    public var starWind: StarWind?
    /// Young star's protoplanetary disk (#114).
    public var protoplanetaryDisk: ProtoplanetaryDisk?
    /// Comets on eccentric orbits (#115).
    public var comets: [Comet] = []
    /// Asteroid belts, Kuiper belts and debris disks (#46). Additive: readers
    /// before 0.12 ignore the key and show the planets without belts.
    public var belts: [AsteroidBelt] = []
    /// Variable star (#51); nil for a steady star. Additive key like `belts`.
    public var variability: StarVariability?
    /// Stable, language-neutral id of the system ("sol"), shared across apps (#94).
    public var id: String?
    /// Display name of the star ("Solen"); `name` stays the system's name.
    public var starName: String?
    /// The star's spin pole on the sky (J2000).
    public var starNorthPole: CelestialPole?
    /// App-private state, written back unchanged. Nothing describing an object goes here.
    public var extensions: [String: JSONValue] = [:]

    /// A system; star values are stored as given.
    public init(name: String, starId: String? = nil, starTemperatureK: Float = 5772, starRadiusSolar: Double = 1,
                starLuminositySolar: Double = 1, starMassSolar: Double = 1, spectralClass: String? = nil,
                starProvenance: StarProvenance? = nil, bodies: [SystemBody]) {
        self.starProvenance = starProvenance
        self.name = name
        self.starId = starId
        self.starTemperatureK = starTemperatureK
        self.starRadiusSolar = starRadiusSolar
        self.starLuminositySolar = starLuminositySolar
        self.starMassSolar = starMassSolar
        self.spectralClass = spectralClass
        self.bodies = bodies
    }

    enum CodingKeys: String, CodingKey {
        case name, starId, starTemperatureK, starRadiusSolar, starLuminositySolar, starMassSolar, spectralClass, starProvenance, bodies, barycentres, blackHole, neutronStar, closeBinary, nebula, starWind, protoplanetaryDisk, comets, belts, variability
        case id, starName, starNorthPole, extensions
    }

    /// Older files without luminosity or mass get one solar unit.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        starId = try c.decodeIfPresent(String.self, forKey: .starId)
        starTemperatureK = try c.decodeIfPresent(Float.self, forKey: .starTemperatureK) ?? 5772
        starRadiusSolar = try c.decodeIfPresent(Double.self, forKey: .starRadiusSolar) ?? 1
        starLuminositySolar = try c.decodeIfPresent(Double.self, forKey: .starLuminositySolar) ?? 1
        starMassSolar = try c.decodeIfPresent(Double.self, forKey: .starMassSolar) ?? 1
        spectralClass = try c.decodeIfPresent(String.self, forKey: .spectralClass)
        // Provenance from a newer PlanetKit (unknown mode, stage or input case)
        // must not block loading: it reads as absent (catalogue, as stored).
        starProvenance = (try? c.decodeIfPresent(StarProvenance.self, forKey: .starProvenance)) ?? nil
        bodies = try c.decode([SystemBody].self, forKey: .bodies)
        barycentres = try c.decodeIfPresent([Barycentre].self, forKey: .barycentres) ?? []
        blackHole = try c.decodeIfPresent(BlackHoleSystem.self, forKey: .blackHole)
        neutronStar = try c.decodeIfPresent(NeutronStarSystem.self, forKey: .neutronStar)
        closeBinary = try c.decodeIfPresent(CloseBinary.self, forKey: .closeBinary)
        nebula = try c.decodeIfPresent(Nebula.self, forKey: .nebula)
        starWind = try c.decodeIfPresent(StarWind.self, forKey: .starWind)
        protoplanetaryDisk = try c.decodeIfPresent(ProtoplanetaryDisk.self, forKey: .protoplanetaryDisk)
        belts = try c.decodeIfPresent([AsteroidBelt].self, forKey: .belts) ?? []
        comets = try c.decodeIfPresent([Comet].self, forKey: .comets) ?? []
        // A kind from a newer PlanetKit reads as a steady star rather than failing.
        variability = (try? c.decodeIfPresent(StarVariability.self, forKey: .variability)) ?? nil
        id = try c.decodeIfPresent(String.self, forKey: .id)
        starName = try c.decodeIfPresent(String.self, forKey: .starName)
        starNorthPole = try c.decodeIfPresent(CelestialPole.self, forKey: .starNorthPole)
        extensions = try c.decodeIfPresent([String: JSONValue].self, forKey: .extensions) ?? [:]
    }

    /// Flat systems write no hierarchy keys, so their JSON is unchanged.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(starId, forKey: .starId)
        try c.encode(starTemperatureK, forKey: .starTemperatureK)
        try c.encode(starRadiusSolar, forKey: .starRadiusSolar)
        try c.encode(starLuminositySolar, forKey: .starLuminositySolar)
        try c.encode(starMassSolar, forKey: .starMassSolar)
        try c.encodeIfPresent(spectralClass, forKey: .spectralClass)
        try c.encodeIfPresent(starProvenance, forKey: .starProvenance)
        try c.encode(bodies, forKey: .bodies)
        if !barycentres.isEmpty { try c.encode(barycentres, forKey: .barycentres) }
        try c.encodeIfPresent(blackHole, forKey: .blackHole)
        try c.encodeIfPresent(neutronStar, forKey: .neutronStar)
        try c.encodeIfPresent(closeBinary, forKey: .closeBinary)
        try c.encodeIfPresent(nebula, forKey: .nebula)
        try c.encodeIfPresent(starWind, forKey: .starWind)
        try c.encodeIfPresent(protoplanetaryDisk, forKey: .protoplanetaryDisk)
        if !belts.isEmpty { try c.encode(belts, forKey: .belts) }
        if !comets.isEmpty { try c.encode(comets, forKey: .comets) }
        try c.encodeIfPresent(variability, forKey: .variability)
        try c.encodeIfPresent(id, forKey: .id)
        try c.encodeIfPresent(starName, forKey: .starName)
        try c.encodeIfPresent(starNorthPole, forKey: .starNorthPole)
        if !extensions.isEmpty { try c.encode(extensions, forKey: .extensions) }
    }

    /// Whether the system uses moons or pairs (needs `.planetsystem` version 2).
    public var isHierarchical: Bool { !barycentres.isEmpty || bodies.contains { $0.parentId != nil } }

    /// Orbital period of a body around this star, in years (Kepler III, P = sqrt(a³ / M)).
    public func periodYears(of body: SystemBody) -> Double {
        (pow(max(body.orbitAU, 1e-4), 3) / max(starMassSolar, 1e-3)).squareRoot()
    }

    /// Stellar flux at a body relative to Earth's (L / a²). Moons and pair
    /// members use the semi-major axis of their top-level ancestor around the
    /// star, never the local km separation.
    public func insolation(of body: SystemBody) -> Double {
        starLuminositySolar / pow(max(heliocentricAU(of: body), 1e-4), 2)
    }

    /// Angular diameter of the star seen from a body, in radians: 2·atan(R / a).
    public func starAngularDiameter(of body: SystemBody) -> Double {
        2 * atan(starRadiusSolar * Self.solarRadiusAU / max(heliocentricAU(of: body), 1e-6))
    }

    /// Semi-major axis around the star in AU: the body's own, or that of the
    /// top-level body or barycentre it belongs to.
    public func heliocentricAU(of body: SystemBody) -> Double {
        guard body.parentId != nil else { return body.orbitAU }
        var id = body.parentId, steps = 0
        while let cur = id, steps <= bodies.count + barycentres.count {
            steps += 1
            if let b = bodies.first(where: { $0.id == cur }) {
                if b.parentId == nil { return b.orbitAU }
                id = b.parentId
            } else if let c = barycentres.first(where: { $0.id == cur }) {
                if c.parentId == nil { return c.orbitAU ?? 0 }
                id = c.parentId
            } else { break }
        }
        return body.orbitAU
    }

    /// One solar radius in AU.
    public static let solarRadiusAU = 0.00465047

    /// The body's spec with the star applied (temperature, insolation, star size),
    /// for a `PlanetRenderer` of that body.
    public func spec(of body: SystemBody) -> PlanetSpec {
        var s = body.spec
        s.starTemperatureK = starTemperatureK
        s.insolation = Float(insolation(of: body))
        s.starAngularDiameterDeg = Float(starAngularDiameter(of: body) * 180 / .pi)
        return s
    }

    /// Bodies with the star applied to their specs (see `spec(of:)`).
    public var bodiesWithStar: [SystemBody] {
        bodies.map { var b = $0; b.spec = spec(of: $0); return b }
    }
}

/// One rendered body in a system, with its orbit.
public struct SystemBody: Codable, Sendable, Equatable {
    /// Stable id within the system (for example "earth" or "f2"). Hosts use it
    /// to refer to the same body across apps and file round trips; it is also
    /// the `bodyId` of `PlanetSeed.derive`.
    public var id: String
    /// How the body looks; the star values are applied by `PlanetSystem.spec(of:)`.
    public var spec: PlanetSpec
    /// Semi-major axis in AU.
    public var orbitAU: Double
    /// Mean anomaly at time 0, radians (the position on the orbit; for a
    /// circular orbit, the angle from the periapsis direction).
    public var phase: Double
    /// Orbit inclination to the system plane, degrees.
    public var inclinationDeg: Double
    /// Orbital eccentricity, 0 (circle) ≤ e < 1.
    public var eccentricity: Double
    /// Argument of periapsis ω, degrees: from the ascending node to the periapsis.
    public var argumentOfPeriapsisDeg: Double
    /// Longitude of the ascending node Ω, degrees, from the system's +x axis.
    public var longitudeOfAscendingNodeDeg: Double
    /// Id of the barycentre or body this orbits; nil orbits the star (#26).
    public var parentId: String?
    /// Set for the two members of a binary pair; their positions come from
    /// the parent barycentre's `pairOrbit`, so they carry no orbit distance.
    public var component: PairComponent?
    /// Semi-major axis in km, for orbits around a body or barycentre. Exactly
    /// one of `orbitAU` (around the star) and `orbitKm` is used; see `parentId`.
    public var orbitKm: Double?
    /// Mass in kg; needed only where dynamics uses it (pair components, hosts of orbits).
    public var massKg: Double?
    /// Spin pole on the sky (J2000), as catalogues give it (#94).
    public var northPole: CelestialPole?
    /// Prose about the body, any language.
    public var description: String?
    /// Sidereal rotation period in hours; negative = retrograde. Nil: the view's default spin.
    public var rotationHours: Double?
    /// App-private state, written back unchanged. Nothing describing an object goes here.
    public var extensions: [String: JSONValue] = [:]
    /// `id` defaults to a slug of the spec name ("Proxima b" → "proxima-b").
    public init(id: String? = nil, spec: PlanetSpec, orbitAU: Double, phase: Double = 0, inclinationDeg: Double = 0,
                eccentricity: Double = 0, argumentOfPeriapsisDeg: Double = 0, longitudeOfAscendingNodeDeg: Double = 0) {
        self.id = id ?? Self.slug(spec.name)
        self.spec = spec
        self.orbitAU = orbitAU
        self.phase = phase
        self.inclinationDeg = inclinationDeg
        self.eccentricity = min(max(eccentricity, 0), 0.99)
        self.argumentOfPeriapsisDeg = argumentOfPeriapsisDeg
        self.longitudeOfAscendingNodeDeg = longitudeOfAscendingNodeDeg
    }

    enum CodingKeys: String, CodingKey {
        case id, spec, orbitAU, phase, inclinationDeg, eccentricity, argumentOfPeriapsisDeg, longitudeOfAscendingNodeDeg
        case parentId, component, orbitKm, massKg
        case northPole, description, rotationHours, extensions
    }

    /// Files without `id` (0.5.x) get the slug of the spec name; missing
    /// orbital elements are 0 (a circular orbit).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        spec = try c.decode(PlanetSpec.self, forKey: .spec)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? Self.slug(spec.name)
        parentId = try c.decodeIfPresent(String.self, forKey: .parentId)
        component = try c.decodeIfPresent(PairComponent.self, forKey: .component)
        orbitKm = try c.decodeIfPresent(Double.self, forKey: .orbitKm)
        massKg = try c.decodeIfPresent(Double.self, forKey: .massKg)
        // Components and km orbits have no AU distance; it reads as 0 then.
        orbitAU = try c.decodeIfPresent(Double.self, forKey: .orbitAU) ?? 0
        phase = try c.decodeIfPresent(Double.self, forKey: .phase) ?? 0
        inclinationDeg = try c.decodeIfPresent(Double.self, forKey: .inclinationDeg) ?? 0
        eccentricity = min(max(try c.decodeIfPresent(Double.self, forKey: .eccentricity) ?? 0, 0), 0.99)
        argumentOfPeriapsisDeg = try c.decodeIfPresent(Double.self, forKey: .argumentOfPeriapsisDeg) ?? 0
        longitudeOfAscendingNodeDeg = try c.decodeIfPresent(Double.self, forKey: .longitudeOfAscendingNodeDeg) ?? 0
        northPole = try c.decodeIfPresent(CelestialPole.self, forKey: .northPole)
        description = try c.decodeIfPresent(String.self, forKey: .description)
        rotationHours = try c.decodeIfPresent(Double.self, forKey: .rotationHours)
        extensions = try c.decodeIfPresent([String: JSONValue].self, forKey: .extensions) ?? [:]
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(spec, forKey: .spec)
        if component == nil && orbitKm == nil { try c.encode(orbitAU, forKey: .orbitAU) }
        try c.encode(phase, forKey: .phase)
        try c.encode(inclinationDeg, forKey: .inclinationDeg)
        try c.encode(eccentricity, forKey: .eccentricity)
        try c.encode(argumentOfPeriapsisDeg, forKey: .argumentOfPeriapsisDeg)
        try c.encode(longitudeOfAscendingNodeDeg, forKey: .longitudeOfAscendingNodeDeg)
        try c.encodeIfPresent(parentId, forKey: .parentId)
        try c.encodeIfPresent(component, forKey: .component)
        try c.encodeIfPresent(orbitKm, forKey: .orbitKm)
        try c.encodeIfPresent(massKg, forKey: .massKg)
        try c.encodeIfPresent(northPole, forKey: .northPole)
        try c.encodeIfPresent(description, forKey: .description)
        try c.encodeIfPresent(rotationHours, forKey: .rotationHours)
        if !extensions.isEmpty { try c.encode(extensions, forKey: .extensions) }
    }

    /// Lower-case ASCII letters and digits, other runs replaced by "-".
    public static func slug(_ name: String) -> String {
        var out = "", dash = false
        for ch in name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased() {
            if ch.isASCII && (ch.isLetter || ch.isNumber) { out.append(ch); dash = false }
            else if !out.isEmpty && !dash { out.append("-"); dash = true }
        }
        if dash { out.removeLast() }
        return out.isEmpty ? "body" : out
    }

    /// Orbital period in years for a star of one solar mass (Kepler III).
    /// Use `PlanetSystem.periodYears(of:)` for other stars.
    public var periodYears: Double { pow(max(orbitAU, 1e-4), 1.5) }
}

/// Display scale: logarithmic distances so inner and outer planets both fit,
/// planet sizes by the square root of the radius (giants bigger, but small
/// bodies stay visible). All values in scene units.
public enum SystemLayout {
    /// Scene radius of an orbit of `au`.
    public static func orbitRadius(au: Double) -> Double { 4.0 + 9.0 * log2(1 + au * 2) }
    /// Scene radius of a body of `km`.
    public static func planetRadius(km: Double) -> Double { min(2.2, max(0.16, 0.42 * (km / 6371).squareRoot())) }
    /// Scene radius of a star of `solar` R☉.
    public static func starRadius(solar: Double) -> Double { min(3.0, max(0.6, 1.6 * solar.squareRoot())) }

    /// Position on the orbit at `years` around a one-solar-mass star, in scene
    /// units (y up, star at the origin).
    public static func position(of b: SystemBody, years: Double) -> SIMD3<Double> {
        position(of: b, years: years, periodYears: b.periodYears)
    }

    /// Position on the orbit at `years` around the system's star.
    public static func position(of b: SystemBody, in system: PlanetSystem, years: Double) -> SIMD3<Double> {
        position(of: b, years: years, periodYears: system.periodYears(of: b))
    }

    /// Display position: the true direction from the star, with the distance
    /// compressed by `orbitRadius(au:)`. Circular orbits keep their radius.
    static func position(of b: SystemBody, years: Double, periodYears: Double) -> SIMD3<Double> {
        let p = Orbit.positionAU(of: b, meanAnomaly: b.phase + 2 * .pi * years / periodYears)
        let d = simd_length(p)
        return d > 0 ? p / d * orbitRadius(au: d) : p
    }

    // MARK: Hierarchies (#26)

    /// Display position of any body or barycentre. Top-level nodes use the
    /// compressed AU layout above; children sit at their parent's display
    /// position plus `localOffset(ofId:in:years:)`. Flat bodies give exactly
    /// `position(of:in:years:)`.
    public static func displayPosition(ofId id: String, in s: PlanetSystem, years: Double) -> SIMD3<Double> {
        guard let n = s.node(id) else { return .zero }
        guard let p = n.parentId else {
            switch n {
            case let .body(b): return position(of: b, in: s, years: years)
            case let .barycentre(c):
                let el = PlanetSystem.elements(c, au: c.orbitAU ?? 0)
                return position(of: el, years: years, periodYears: s.periodYears(of: el))
            }
        }
        return displayPosition(ofId: p, in: s, years: years) + localOffset(ofId: id, in: s, years: years)
    }

    /// Visual sphere radius of a body in scene units, consistent with the local
    /// scale its subsystem is laid out with (#36). Top-level bodies use
    /// `planetRadius(km:)`. Members of a subsystem are sized relative to the
    /// subsystem's reference body by the same square-root law, without the
    /// global 0.16 floor, so pair components keep a meaningful size ratio and
    /// small moons stay clearly smaller. Tiny bodies stay visible through
    /// screen-space markers and picking tolerance in the renderer, not by
    /// inflating the sphere. Physical `radiusKm` is never changed.
    public static func displayRadius(ofId id: String, in s: PlanetSystem) -> Double {
        guard case let .body(b)? = s.node(id) else { return 0 }
        guard let p = b.parentId else { return planetRadius(km: b.spec.radiusKm) }
        let refKm = hostRadiusKm(p, in: s)
        let ratio = min(1, max(b.spec.radiusKm, 0.01) / refKm)
        return referenceRadius(p, in: s) * ratio.squareRoot()
    }

    /// Visual radius of the size a subsystem is scaled to: the host body's own
    /// display radius, or for a barycentre its largest direct member as a host.
    static func referenceRadius(_ id: String, in s: PlanetSystem) -> Double {
        if case .body? = s.node(id) { return displayRadius(ofId: id, in: s) }
        return planetRadius(km: hostRadiusKm(id, in: s))
    }

    /// Offset from the parent in display units. A subsystem gets its own scale
    /// referenced to the host's size: distances are compressed logarithmically
    /// in multiples of the host radius, so moons clear the host's sphere. Pair
    /// members share one linear factor for the relative orbit, which keeps the
    /// barycentre at its true mass-weighted fraction of the separation.
    public static func localOffset(ofId id: String, in s: PlanetSystem, years: Double) -> SIMD3<Double> {
        guard let n = s.node(id), let p = n.parentId,
              let off = try? s.localOffsetKm(of: n, years: years) else { return .zero }
        let refKm = hostRadiusKm(p, in: s)
        let refVisual = referenceRadius(p, in: s)
        // Log-compressed in host radii, then squeezed so the outermost child
        // stays inside `subsystemReach` (well clear of the neighbouring orbits).
        let (base, k) = subsystemSpread(p, in: s)
        func scaled(_ km: Double) -> Double { refVisual * (base + 1.2 * k * log2(1 + km / refKm / 4)) }
        if case let .body(b) = n, b.component != nil, case let .barycentre(c)? = s.node(p), let pair = c.pairOrbit {
            return off * (scaled(pair.separationKm) / pair.separationKm)
        }
        let d = simd_length(off)
        return d > 0 ? off / d * scaled(d) : off
    }

    /// Display distance a subsystem's children may reach from their top-level
    /// ancestor: two fifths of the gap to the nearest neighbouring orbit, so a
    /// moon never crosses another planet's path (the Moon around Earth stays
    /// between Venus and Mars). Infinite for a lone top-level node.
    public static func subsystemReach(_ id: String, in s: PlanetSystem) -> Double {
        var top = id, steps = 0
        while let p = s.parent(of: top), steps < 64 { top = p; steps += 1 }
        func radius(_ n: PlanetSystem.Node) -> Double {
            switch n {
            case let .body(b): orbitRadius(au: b.orbitAU)
            case let .barycentre(c): orbitRadius(au: c.orbitAU ?? 0)
            }
        }
        guard let me = s.node(top) else { return .infinity }
        let r = radius(me)
        let others = s.children(of: nil).filter { $0 != top }.compactMap { s.node($0) }.map(radius)
        let gaps = others.map { abs($0 - r) }.filter { $0 > 1e-6 } + [r - starRadius(solar: 1) * 2]
        return max(gaps.min() ?? .infinity, 0.5) / 2.5
    }

    /// Local layout of a subsystem in host radii: `base` is where the
    /// innermost orbit could start (clear of the host and its rings), `k` ≤ 1
    /// compresses the log spread so the outermost child stays inside
    /// `subsystemReach`. Order and relative spacing of the moons are kept.
    static func subsystemSpread(_ id: String, in s: PlanetSystem) -> (base: Double, k: Double) {
        let refKm = hostRadiusKm(id, in: s)
        let refVisual = referenceRadius(id, in: s)
        var base = 1.5
        if case let .body(h)? = s.node(id), h.spec.hasRings { base = max(base, Double(h.spec.ringOuterRadii) + 0.3) }
        let kids = s.bodies.filter { $0.parentId == id && $0.component == nil }
        let pair: Double = if case let .barycentre(c)? = s.node(id), let po = c.pairOrbit { po.separationKm } else { 0 }
        let maxKm = max(kids.map { ($0.orbitKm ?? 0) * (1 + $0.eccentricity) }.max() ?? 0, pair)
        let spread = 1.2 * log2(1 + maxKm / refKm / 4)
        guard spread > 0 else { return (base, 1) }
        let room = subsystemReach(id, in: s) / refVisual - base
        return (base, min(1, max(room / spread, 0.2)))
    }

    /// Size the local scale is referenced to: a host body's radius, or the
    /// largest body directly in a barycentre.
    static func hostRadiusKm(_ id: String, in s: PlanetSystem) -> Double {
        if case let .body(b)? = s.node(id) { return max(b.spec.radiusKm, 1) }
        return max(s.bodies.filter { $0.parentId == id }.map(\.spec.radiusKm).max() ?? 1000, 1)
    }

    /// One orbit path in display units: for a top-level body the fixed ellipse
    /// around the star; for a child, its local path over one period placed at
    /// the parent's current display position.
    public static func orbitPath(ofId id: String, in s: PlanetSystem, years: Double, segments: Int) -> [SIMD3<Double>] {
        guard let n = s.node(id) else { return [] }
        guard let p = n.parentId else {
            switch n {
            case var .body(b):
                return (0...segments).map { k in
                    b.phase = Double(k) / Double(segments) * 2 * .pi
                    return position(of: b, years: 0)
                }
            case let .barycentre(c):
                // A pair or subsystem around the star: the ellipse its centre traces.
                var el = PlanetSystem.elements(c, au: c.orbitAU ?? 0)
                return (0...segments).map { k in
                    el.phase = Double(k) / Double(segments) * 2 * .pi
                    return position(of: el, years: 0, periodYears: 1)
                }
            }
        }
        let centre = displayPosition(ofId: p, in: s, years: years)
        let period = (try? s.orbitPeriodYears(ofId: id).years) ?? 1
        return (0...segments).map { k in
            centre + localOffset(ofId: id, in: s, years: years + Double(k) / Double(segments) * period)
        }
    }
}

/// Keplerian orbits in the system frame (y up, star at the origin, AU).
///
/// Frame: right-handed, +y is the system's north (the side planets orbit
/// counter-clockwise around, like they spin). The reference plane is x–z.
/// Standard ecliptic coordinates (X, Y, Z) map to (X, Z, −Y): with
/// Ω = ω = 0 the periapsis lies on +x and bodies move from +x towards −z.
/// Ω is measured from +x towards −z; inclination tilts the orbit about the
/// line of nodes, the body rising to +y after the ascending node.
public enum Orbit {
    /// Eccentric anomaly E from mean anomaly M (radians), Newton's method.
    public static func eccentricAnomaly(meanAnomaly m: Double, eccentricity e: Double) -> Double {
        let M = m.truncatingRemainder(dividingBy: 2 * .pi)
        var E = e < 0.8 ? M : .pi
        for _ in 0..<12 {
            let step = (E - e * sin(E) - M) / (1 - e * cos(E))
            E -= step
            if abs(step) < 1e-12 { break }
        }
        return E
    }

    /// Position at mean anomaly `meanAnomaly` (radians), in AU.
    public static func positionAU(of b: SystemBody, meanAnomaly: Double) -> SIMD3<Double> {
        let e = b.eccentricity, a = b.orbitAU
        let E = eccentricAnomaly(meanAnomaly: meanAnomaly, eccentricity: e)
        // Perifocal plane: periapsis on +p, motion towards +q.
        let p = a * (cos(E) - e), q = a * (1 - e * e).squareRoot() * sin(E)
        let w = b.argumentOfPeriapsisDeg * .pi / 180
        let u = p * cos(w) - q * sin(w), v = p * sin(w) + q * cos(w)
        let inc = b.inclinationDeg * .pi / 180, node = b.longitudeOfAscendingNodeDeg * .pi / 180
        // Ecliptic X, Y, Z (Z north).
        let X = u * cos(node) - v * cos(inc) * sin(node)
        let Y = u * sin(node) + v * cos(inc) * cos(node)
        let Z = v * sin(inc)
        return SIMD3(X, Z, -Y)
    }

    /// Position at `years` around the system's star, in AU.
    public static func positionAU(of b: SystemBody, in system: PlanetSystem, years: Double) -> SIMD3<Double> {
        positionAU(of: b, meanAnomaly: b.phase + 2 * .pi * years / system.periodYears(of: b))
    }

    /// Distance from the star at `years`, in AU (for insolation along an eccentric orbit).
    public static func distanceAU(of b: SystemBody, in system: PlanetSystem, years: Double) -> Double {
        simd_length(positionAU(of: b, in: system, years: years))
    }
}

public extension PlanetSystem {
    /// Gaia BH1 (#39): the visible G dwarf as the star, the ~9.6 M☉ dormant
    /// hole in `blackHole`, no planets. Star values from El-Badry et al. (2023).
    static var gaiaBH1: PlanetSystem {
        var s = PlanetSystem(name: "Gaia BH1", starId: "Gaia DR3 4373465352415301632", starTemperatureK: 5850,
                             starRadiusSolar: 0.99, starLuminositySolar: 1.06, starMassSolar: 0.93,
                             spectralClass: "G", bodies: [])
        s.blackHole = .gaiaBH1Like
        return s
    }

    /// Star id of Sol: the language-neutral catalogue name `"Sol"` (exact case),
    /// shared with PlanetGen and Galaxy Simulator (#23). No other id (such as the
    /// former `"sun"`) is treated as Sol. Seeds stored in existing documents are
    /// never re-derived.
    static let solStarId = "Sol"

    /// Sol with the eight planets and their real J2000 orbital elements
    /// (semi-major axis, eccentricity, inclination to the ecliptic, node,
    /// argument of perihelion, mean anomaly). Moons are left out of the orbits.
    static var sol: PlanetSystem {
        // name, a (AU), e, i, Ω, ω, M (degrees)
        func body(_ name: String, _ au: Double, _ e: Double, _ inc: Double, _ node: Double, _ peri: Double,
                  _ mean: Double) -> SystemBody? {
            guard let entry = Catalogue.entry(named: name) else { return nil }
            return SystemBody(spec: entry.spec(), orbitAU: au, phase: mean * .pi / 180, inclinationDeg: inc,
                              eccentricity: e, argumentOfPeriapsisDeg: peri, longitudeOfAscendingNodeDeg: node)
        }
        let list = [body("Mercury", 0.387, 0.2056, 7.00, 48.33, 29.12, 174.79),
                    body("Venus", 0.723, 0.0068, 3.39, 76.68, 54.85, 50.45),
                    body("Earth", 1.0, 0.0167, 0, 0, 102.95, 357.51),
                    body("Mars", 1.524, 0.0934, 1.85, 49.56, 286.50, 19.41),
                    body("Jupiter", 5.203, 0.0484, 1.30, 100.46, 274.29, 19.65),
                    body("Saturn", 9.537, 0.0539, 2.49, 113.67, 338.76, 317.51),
                    body("Uranus", 19.19, 0.0473, 0.77, 74.02, 96.94, 142.27),
                    body("Neptune", 30.07, 0.0086, 1.77, 131.78, 273.19, 259.91)]
        return PlanetSystem(name: "Sol", starId: solStarId, spectralClass: "G2V", bodies: list.compactMap { $0 })
    }

    /// Pluto–Charon (#26): the binary pair around its barycentre, plus the four
    /// circumbinary moons as test particles (masses not well known). Sources:
    /// heliocentric J2000 elements (JPL Horizons/SSD approximate elements);
    /// pair separation, masses and moon semi-major axes from JPL SSD satellite
    /// elements and Brozović et al. (2015). The pair's plane comes from the
    /// IAU pole of Pluto (RA 132.993°, Dec −6.163°): i = 112.9°, Ω = 227.4° to
    /// the ecliptic, i.e. retrograde (Pluto's rotation is retrograde too).
    static var plutoCharon: PlanetSystem {
        func spec(_ name: String, _ code: String, km: Double) -> PlanetSpec {
            var s = PlanetSpec.preset(FABCode(code)!, seed: PlanetSeed.derive(starId: solStarId, bodyId: SystemBody.slug(name)))
            s.name = name; s.radiusKm = km
            return s
        }
        let i = 112.9, node = 227.4
        var pluto = SystemBody(spec: spec("Pluto", "DCA", km: 1188.3), orbitAU: 0)
        pluto.spec.applyPlutoLook()
        pluto.parentId = "pluto-charon"; pluto.component = .primary; pluto.massKg = 1.3025e22
        var charon = SystemBody(spec: spec("Charon", "DCA", km: 606), orbitAU: 0)
        charon.spec.applyCharonLook()
        charon.parentId = "pluto-charon"; charon.component = .secondary; charon.massKg = 1.5897e21
        func moon(_ name: String, km: Double, a: Double, phaseDeg: Double) -> SystemBody {
            // Small irregular moons: airless, cratered water-ice and dark rock,
            // no seas, clouds or civilisation; relief scaled to a few-km body (#37).
            var sp = spec(name, "MCA", km: km)
            sp.waterCoverage = 0; sp.vegetation = 0; sp.cloudCoverage = 0; sp.atmosphereDensity = 0
            sp.population = 0; sp.plateCount = 0; sp.aurora = 0; sp.haze = 0
            sp.iceCoverage = 0.6; sp.craterDensity = 0.9; sp.mountainHeightKm = Float(km * 0.15)
            sp.rockColor = [0.62, 0.61, 0.60]
            var m = SystemBody(spec: sp, orbitAU: 0, phase: phaseDeg * .pi / 180,
                               inclinationDeg: i, longitudeOfAscendingNodeDeg: node)
            m.parentId = "pluto-charon"; m.orbitKm = a
            return m
        }
        let bary = Barycentre(id: "pluto-charon", name: "Pluto–Charon", orbitAU: 39.482, phase: 14.53 * .pi / 180,
                              inclinationDeg: 17.16, eccentricity: 0.2488, argumentOfPeriapsisDeg: 113.83,
                              longitudeOfAscendingNodeDeg: 110.30,
                              pairOrbit: PairOrbit(separationKm: 19_596, inclinationDeg: i, eccentricity: 0.0002,
                                                   longitudeOfAscendingNodeDeg: node))
        var s = PlanetSystem(name: "Pluto–Charon", starId: solStarId, spectralClass: "G2V",
                             bodies: [pluto, charon,
                                      moon("Styx", km: 8, a: 42_656, phaseDeg: 0),
                                      moon("Nix", km: 19, a: 48_694, phaseDeg: 95),
                                      moon("Kerberos", km: 6, a: 57_783, phaseDeg: 200),
                                      moon("Hydra", km: 19, a: 64_738, phaseDeg: 290)])
        s.barycentres = [bary]
        return s
    }
}
