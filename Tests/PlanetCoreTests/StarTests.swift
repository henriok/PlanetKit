import Foundation
import PlanetCore
import Testing

/// #2: star luminosity and mass drive periods, insolation and star size.
@Suite struct StarTests {
    /// TRAPPIST-1 (0.09 M☉, 5.5·10⁻⁴ L☉, 2566 K, 0.114 R☉), planet e at 0.02925 AU.
    static let trappist = PlanetSystem(
        name: "TRAPPIST-1", starTemperatureK: 2566, starRadiusSolar: 0.114,
        starLuminositySolar: 5.5e-4, starMassSolar: 0.09, spectralClass: "M8V",
        bodies: [SystemBody(spec: .preset(FABCode("FAC")!), orbitAU: 0.02925)])

    @Test func trappistEPeriodInsolationAndStarSize() {
        let s = Self.trappist, e = s.bodies[0]
        #expect(abs(s.periodYears(of: e) * 365.25 - 6.1) < 0.1)
        #expect(abs(s.insolation(of: e) - 0.643) < 0.01)
        let deg = s.starAngularDiameter(of: e) * 180 / .pi
        #expect(abs(deg - 2.08) < 0.05)
        let spec = s.spec(of: e)
        #expect(spec.starTemperatureK == 2566)
        #expect(abs(spec.insolation - 0.643) < 0.01)
        #expect(abs(spec.starAngularDiameterDeg - Float(deg)) < 1e-4)
    }

    @Test func solKeepsOneSolarUnit() {
        let sol = PlanetSystem.sol
        let earth = sol.bodies.first { $0.spec.name == "Earth" }!
        #expect(abs(sol.periodYears(of: earth) - 1) < 1e-9)
        #expect(sol.periodYears(of: earth) == earth.periodYears)
        #expect(abs(sol.insolation(of: earth) - 1) < 1e-9)
        #expect(abs(sol.starAngularDiameter(of: earth) * 180 / .pi - 0.533) < 0.005)
    }

    @Test func oldSystemJSONStillLoads() throws {
        let json = #"{"name":"Old","starTemperatureK":4000,"starRadiusSolar":0.7,"bodies":[]}"#
        let s = try JSONDecoder().decode(PlanetSystem.self, from: Data(json.utf8))
        #expect(s.starLuminositySolar == 1 && s.starMassSolar == 1 && s.spectralClass == nil)
        let back = try JSONDecoder().decode(PlanetSystem.self, from: JSONEncoder().encode(Self.trappist))
        #expect(back == Self.trappist)
    }

    @Test func specDefaultsAndRoundTrip() throws {
        var s = PlanetSpec.preset(FABCode("FAC")!)
        #expect(s.insolation == 1 && s.starAngularDiameterDeg == 0.53)
        s.insolation = 0.64; s.starAngularDiameterDeg = 2.08
        #expect(try PlanetDocument.decode(PlanetDocument(spec: s).encoded()).spec == s)
    }
}
