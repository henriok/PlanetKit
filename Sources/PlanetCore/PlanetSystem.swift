import Foundation
import simd

/// One star and its planets, as the galaxy simulator hands them over.
/// Orbits are circular (enough for a view); sizes and distances are real
/// values, compressed for display by `SystemLayout`.
public struct PlanetSystem: Codable, Sendable, Equatable {
    public var name: String
    /// Star surface temperature in kelvin (colour and the planets' light).
    public var starTemperatureK: Float
    /// Star radius in solar radii.
    public var starRadiusSolar: Double
    public var bodies: [SystemBody]

    public init(name: String, starTemperatureK: Float = 5772, starRadiusSolar: Double = 1, bodies: [SystemBody]) {
        self.name = name
        self.starTemperatureK = starTemperatureK
        self.starRadiusSolar = starRadiusSolar
        self.bodies = bodies
    }
}

public struct SystemBody: Codable, Sendable, Equatable {
    public var spec: PlanetSpec
    /// Semi-major axis in AU.
    public var orbitAU: Double
    /// Position on the orbit at time 0, radians.
    public var phase: Double
    /// Orbit inclination to the system plane, degrees.
    public var inclinationDeg: Double

    public init(spec: PlanetSpec, orbitAU: Double, phase: Double = 0, inclinationDeg: Double = 0) {
        self.spec = spec
        self.orbitAU = orbitAU
        self.phase = phase
        self.inclinationDeg = inclinationDeg
    }

    /// Orbital period in years for a star of one solar mass (Kepler III).
    public var periodYears: Double { pow(max(orbitAU, 1e-4), 1.5) }
}

/// Display scale: logarithmic distances so inner and outer planets both fit,
/// planet sizes by the square root of the radius (giants bigger, but small
/// bodies stay visible). All values in scene units.
public enum SystemLayout {
    public static func orbitRadius(au: Double) -> Double { 4.0 + 9.0 * log2(1 + au * 2) }
    public static func planetRadius(km: Double) -> Double { min(2.2, max(0.16, 0.42 * (km / 6371).squareRoot())) }
    public static func starRadius(solar: Double) -> Double { min(3.0, max(0.6, 1.6 * solar.squareRoot())) }

    /// Position on the orbit at `years`, in scene units (y up, star at the origin).
    public static func position(of b: SystemBody, years: Double) -> SIMD3<Double> {
        let r = orbitRadius(au: b.orbitAU)
        let a = b.phase + 2 * .pi * years / b.periodYears
        let inc = b.inclinationDeg * .pi / 180
        let flat = SIMD3(cos(a) * r, 0, sin(a) * r)
        return SIMD3(flat.x, -flat.z * sin(inc), flat.z * cos(inc))
    }
}

public extension PlanetSystem {
    /// Sol with the catalogue bodies (Earth, Mars, Venus, Jupiter, Saturn,
    /// Neptune) at their real distances. Moons are left out of the orbits.
    static var sol: PlanetSystem {
        func body(_ name: String, _ au: Double, _ phase: Double, _ inc: Double = 0) -> SystemBody? {
            guard let e = Catalogue.entry(named: name) else { return nil }
            return SystemBody(spec: e.spec(), orbitAU: au, phase: phase, inclinationDeg: inc)
        }
        let list = [body("Venus", 0.72, 2.1, 3.4), body("Earth", 1.0, 0.4), body("Mars", 1.52, 4.0, 1.9),
                    body("Jupiter", 5.2, 1.2, 1.3), body("Saturn", 9.58, 5.3, 2.5), body("Neptune", 30.1, 3.3, 1.8)]
        return PlanetSystem(name: "Sol", bodies: list.compactMap { $0 })
    }
}
