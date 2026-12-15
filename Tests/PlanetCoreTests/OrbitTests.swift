import Foundation
import Testing
import simd
@testable import PlanetCore

/// Keplerian orbits: eccentricity, inclination, node and periapsis.
@Suite struct OrbitTests {
    static func body(a: Double = 1, e: Double = 0, i: Double = 0, node: Double = 0, peri: Double = 0) -> SystemBody {
        SystemBody(spec: .preset(FABCode("FAC")!), orbitAU: a, inclinationDeg: i, eccentricity: e,
                   argumentOfPeriapsisDeg: peri, longitudeOfAscendingNodeDeg: node)
    }

    @Test func circularOrbitKeepsItsRadiusAndRunsPrograde() {
        // Prograde: counter-clockwise seen from +y, so +x → −z.
        let b = Self.body(a: 5.2, i: 1.3)
        let r = SystemLayout.orbitRadius(au: 5.2), inc = 1.3 * Double.pi / 180
        for m in stride(from: 0.0, to: 6.3, by: 0.7) {
            let expected = SIMD3(cos(m) * r, sin(m) * r * sin(inc), -sin(m) * r * cos(inc))
            var o = b; o.phase = m
            #expect(simd_distance(SystemLayout.position(of: o, years: 0), expected) < 1e-9)
        }
        let a = Orbit.positionAU(of: Self.body(), meanAnomaly: 0), c = Orbit.positionAU(of: Self.body(), meanAnomaly: 0.1)
        #expect(simd_cross(a, c - a).y > 0, "angular momentum along +y, the same sense as planet spin")
    }

    @Test func perihelionAndAphelion() {
        let mercury = Self.body(a: 0.387, e: 0.2056)
        #expect(abs(simd_length(Orbit.positionAU(of: mercury, meanAnomaly: 0)) - 0.387 * (1 - 0.2056)) < 1e-9)
        #expect(abs(simd_length(Orbit.positionAU(of: mercury, meanAnomaly: .pi)) - 0.387 * (1 + 0.2056)) < 1e-9)
        // Kepler's equation holds for a highly eccentric orbit too.
        for m in stride(from: 0.1, to: 6.2, by: 0.3) {
            let E = Orbit.eccentricAnomaly(meanAnomaly: m, eccentricity: 0.95)
            #expect(abs(E - 0.95 * sin(E) - m) < 1e-9)
        }
    }

    @Test func periapsisAndNodeOrientTheOrbit() {
        // ω = 90°: periapsis a quarter turn prograde, on −z; Ω = 90° puts the node on −z.
        let p = Orbit.positionAU(of: Self.body(e: 0.5, peri: 90), meanAnomaly: 0)
        #expect(simd_distance(p, SIMD3(0, 0, -0.5)) < 1e-9)
        let q = Orbit.positionAU(of: Self.body(i: 30, node: 90), meanAnomaly: 0)
        #expect(simd_distance(q, SIMD3(0, 0, -1)) < 1e-9, "starts on the ascending node")
        // A quarter orbit after the ascending node it is north (+y) by sin(i).
        let r = Orbit.positionAU(of: Self.body(i: 30, node: 0), meanAnomaly: .pi / 2)
        #expect(abs(r.y - 0.5) < 1e-9)
    }

    @Test func earthIsWhereTheEclipticSaysAtJ2000() {
        // J2000 heliocentric Earth: ecliptic longitude ≈ 100.4°, r ≈ 0.983 AU.
        let sol = PlanetSystem.sol
        let earth = sol.bodies.first { $0.id == "earth" }!
        let p = Orbit.positionAU(of: earth, in: sol, years: 0)
        let lon = atan2(-p.z, p.x) * 180 / .pi
        #expect(abs(lon - 100.4) < 1.5)
        #expect(abs(simd_length(p) - 0.983) < 0.005)
    }

    @Test func solHasRealElements() {
        let sol = PlanetSystem.sol
        let mercury = sol.bodies.first { $0.id == "mercury" }!
        #expect(mercury.eccentricity > 0.2 && mercury.inclinationDeg == 7)
        #expect(sol.bodies.allSatisfy { $0.eccentricity < 0.21 })
        // Display radius stays between perihelion and aphelion.
        for b in sol.bodies {
            let d = simd_length(SystemLayout.position(of: b, in: sol, years: 0.37))
            #expect(d >= SystemLayout.orbitRadius(au: b.orbitAU * (1 - b.eccentricity)) - 1e-6)
            #expect(d <= SystemLayout.orbitRadius(au: b.orbitAU * (1 + b.eccentricity)) + 1e-6)
        }
    }

    @Test func elementsRoundTripAndOldFilesAreCircular() throws {
        let b = Self.body(a: 1.5, e: 0.09, i: 1.85, node: 49.6, peri: 286.5)
        #expect(try JSONDecoder().decode(SystemBody.self, from: JSONEncoder().encode(b)) == b)
        let old = #"{"spec":{"fab":"FAC"},"orbitAU":1,"inclinationDeg":2}"#
        let o = try JSONDecoder().decode(SystemBody.self, from: Data(old.utf8))
        #expect(o.eccentricity == 0 && o.argumentOfPeriapsisDeg == 0 && o.longitudeOfAscendingNodeDeg == 0)
        let facts = #"{"id":"b","name":"B","fab":"EBA","orbitAU":0.05,"eccentricity":0.1}"#
        let f = try JSONDecoder().decode(BodyFacts.self, from: Data(facts.utf8))
        #expect(RenderContract.body(f, starId: "x").eccentricity == 0.1)
        #expect(SystemBody(spec: .preset(FABCode("FAC")!), orbitAU: 1, eccentricity: 1.4).eccentricity == 0.99)
    }
}
