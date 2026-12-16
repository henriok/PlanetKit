import Foundation
import simd

/// One star and its planets, as the galaxy simulator hands them over.
/// Orbits are circular (enough for a view); sizes and distances are real
/// values, compressed for display by `SystemLayout`.
public struct PlanetSystem: Codable, Sendable, Equatable {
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
    public var bodies: [SystemBody]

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
        case name, starId, starTemperatureK, starRadiusSolar, starLuminositySolar, starMassSolar, spectralClass, starProvenance, bodies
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
    }

    /// Orbital period of a body around this star, in years (Kepler III, P = sqrt(a³ / M)).
    public func periodYears(of body: SystemBody) -> Double {
        (pow(max(body.orbitAU, 1e-4), 3) / max(starMassSolar, 1e-3)).squareRoot()
    }

    /// Stellar flux at a body relative to Earth's (L / a²).
    public func insolation(of body: SystemBody) -> Double {
        starLuminositySolar / pow(max(body.orbitAU, 1e-4), 2)
    }

    /// Angular diameter of the star seen from a body, in radians: 2·atan(R / a).
    public func starAngularDiameter(of body: SystemBody) -> Double {
        2 * atan(starRadiusSolar * Self.solarRadiusAU / max(body.orbitAU, 1e-6))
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

public struct SystemBody: Codable, Sendable, Equatable {
    /// Stable id within the system (for example "earth" or "f2"). Hosts use it
    /// to refer to the same body across apps and file round trips; it is also
    /// the `bodyId` of `PlanetSeed.derive`.
    public var id: String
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
    }

    /// Files without `id` (0.5.x) get the slug of the spec name; missing
    /// orbital elements are 0 (a circular orbit).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        spec = try c.decode(PlanetSpec.self, forKey: .spec)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? Self.slug(spec.name)
        orbitAU = try c.decode(Double.self, forKey: .orbitAU)
        phase = try c.decodeIfPresent(Double.self, forKey: .phase) ?? 0
        inclinationDeg = try c.decodeIfPresent(Double.self, forKey: .inclinationDeg) ?? 0
        eccentricity = min(max(try c.decodeIfPresent(Double.self, forKey: .eccentricity) ?? 0, 0), 0.99)
        argumentOfPeriapsisDeg = try c.decodeIfPresent(Double.self, forKey: .argumentOfPeriapsisDeg) ?? 0
        longitudeOfAscendingNodeDeg = try c.decodeIfPresent(Double.self, forKey: .longitudeOfAscendingNodeDeg) ?? 0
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
    public static func orbitRadius(au: Double) -> Double { 4.0 + 9.0 * log2(1 + au * 2) }
    public static func planetRadius(km: Double) -> Double { min(2.2, max(0.16, 0.42 * (km / 6371).squareRoot())) }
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
}
