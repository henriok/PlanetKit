import Foundation
import simd

/// One star and its planets, as the galaxy simulator hands them over.
/// Orbits are circular (enough for a view); sizes and distances are real
/// values, compressed for display by `SystemLayout`.
public struct PlanetSystem: Codable, Sendable, Equatable {
    public var name: String
    /// Stable catalogue id of the star (for example "sun" or a Gaia id).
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
    public var bodies: [SystemBody]

    public init(name: String, starId: String? = nil, starTemperatureK: Float = 5772, starRadiusSolar: Double = 1,
                starLuminositySolar: Double = 1, starMassSolar: Double = 1, spectralClass: String? = nil,
                bodies: [SystemBody]) {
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
        case name, starId, starTemperatureK, starRadiusSolar, starLuminositySolar, starMassSolar, spectralClass, bodies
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
    /// Position on the orbit at time 0, radians.
    public var phase: Double
    /// Orbit inclination to the system plane, degrees.
    public var inclinationDeg: Double

    /// `id` defaults to a slug of the spec name ("Proxima b" → "proxima-b").
    public init(id: String? = nil, spec: PlanetSpec, orbitAU: Double, phase: Double = 0, inclinationDeg: Double = 0) {
        self.id = id ?? Self.slug(spec.name)
        self.spec = spec
        self.orbitAU = orbitAU
        self.phase = phase
        self.inclinationDeg = inclinationDeg
    }

    enum CodingKeys: String, CodingKey { case id, spec, orbitAU, phase, inclinationDeg }

    /// Files without `id` (0.5.x) get the slug of the spec name.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        spec = try c.decode(PlanetSpec.self, forKey: .spec)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? Self.slug(spec.name)
        orbitAU = try c.decode(Double.self, forKey: .orbitAU)
        phase = try c.decodeIfPresent(Double.self, forKey: .phase) ?? 0
        inclinationDeg = try c.decodeIfPresent(Double.self, forKey: .inclinationDeg) ?? 0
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

    static func position(of b: SystemBody, years: Double, periodYears: Double) -> SIMD3<Double> {
        let r = orbitRadius(au: b.orbitAU)
        let a = b.phase + 2 * .pi * years / periodYears
        let inc = b.inclinationDeg * .pi / 180
        let flat = SIMD3(cos(a) * r, 0, sin(a) * r)
        return SIMD3(flat.x, -flat.z * sin(inc), flat.z * cos(inc))
    }
}

public extension PlanetSystem {
    /// Star id of Sol, as used by Galaxy Simulator's catalogue.
    static let solStarId = "sun"

    /// Sol with the eight planets at their real semi-major axes and
    /// inclinations to the ecliptic. Phases are spread so no two neighbours
    /// line up at time 0. Moons are left out of the orbits.
    static var sol: PlanetSystem {
        func body(_ name: String, _ au: Double, _ phase: Double, _ inc: Double = 0) -> SystemBody? {
            guard let e = Catalogue.entry(named: name) else { return nil }
            return SystemBody(spec: e.spec(), orbitAU: au, phase: phase, inclinationDeg: inc)
        }
        let list = [body("Mercury", 0.387, 6.0, 7.0), body("Venus", 0.72, 2.1, 3.4), body("Earth", 1.0, 0.4),
                    body("Mars", 1.52, 4.0, 1.9), body("Jupiter", 5.2, 1.2, 1.3), body("Saturn", 9.58, 5.3, 2.5),
                    body("Uranus", 19.2, 1.9, 0.8), body("Neptune", 30.1, 3.3, 1.8)]
        return PlanetSystem(name: "Sol", starId: solStarId, spectralClass: "G2V", bodies: list.compactMap { $0 })
    }
}
