import Foundation
import Testing
@testable import PlanetCore

@Suite struct AsteroidBeltTests {
    /// Kirkwood gaps sit where Kepler III puts Jupiter's resonances.
    @Test func kirkwoodGapsMatchJupiterResonances() {
        let a = 5.203
        #expect(abs(AsteroidBelt.resonanceAU(planetAU: a, p: 3, q: 1) - 2.50) < 0.01)
        #expect(abs(AsteroidBelt.resonanceAU(planetAU: a, p: 2, q: 1) - 3.28) < 0.01)
        #expect(abs(AsteroidBelt.resonanceAU(planetAU: a, p: 5, q: 2) - 2.82) < 0.01)
    }

    @Test func particlesAvoidGapsAndAreDeterministic() {
        let sys = PlanetSystem.solWithBelts
        let belt = sys.belts[0]
        let p1 = BeltParticles.generate(belt, in: sys), p2 = BeltParticles.generate(belt, in: sys)
        #expect(p1 == p2)
        #expect(p1.count == belt.displayCount)
        #expect(p1.allSatisfy { $0.a >= belt.innerAU && $0.a <= belt.outerAU })
        let gap = AsteroidBelt.resonanceAU(planetAU: 5.203, p: 3, q: 1)
        let inGap = p1.filter { abs($0.a - gap) < gap * 0.02 }.count
        let nearby = p1.filter { abs($0.a - gap * 1.06) < gap * 0.02 }.count
        #expect(inGap == 0 && nearby > 100)
    }

    /// Belts are additive: no key when empty, version unchanged, round trip.
    @Test func beltsRoundTripWithoutVersionBump() throws {
        #expect(!String(decoding: try PlanetSystemDocument(system: .sol).encoded(), as: UTF8.self).contains("belts"))
        let doc = PlanetSystemDocument(system: .solWithBelts)
        #expect(doc.version == 1)
        #expect(try PlanetSystemDocument.decode(doc.encoded()) == doc)
        let minimal = #"{"name":"X","bodies":[],"belts":[{"id":"b","innerAU":2,"outerAU":3}]}"#
        let s = try JSONDecoder().decode(PlanetSystem.self, from: Data(minimal.utf8))
        #expect(s.belts[0].composition == .rocky && s.belts[0].name == "b")
    }
}

@Suite struct HabitableZoneTests {
    /// Kopparapu et al. 2014, Sun: 0.75 / 0.95 / 1.67 / 1.77 AU.
    @Test func solarLimits() {
        let hz = HabitableZone(luminositySolar: 1, temperatureK: 5780)
        #expect(abs(hz.optimisticInnerAU - 0.750) < 0.01)
        #expect(abs(hz.conservativeInnerAU - 0.950) < 0.01)
        #expect(abs(hz.conservativeOuterAU - 1.676) < 0.01)
        #expect(abs(hz.optimisticOuterAU - 1.768) < 0.01)
        #expect(hz.habitability(au: 1) == 1 && hz.habitability(au: 0.8) == 0.5 && hz.habitability(au: 5) == 0)
    }

    /// Cool M dwarfs: much closer, and the polynomial shifts flux limits down.
    @Test func mDwarfZoneIsCloseIn() {
        let hz = HabitableZone(luminositySolar: 0.000522, temperatureK: 2566)   // TRAPPIST-1
        #expect(hz.conservativeInnerAU > 0.02 && hz.conservativeInnerAU < 0.03)
        #expect(hz.conservativeOuterAU > 0.04 && hz.conservativeOuterAU < 0.06)
    }
}

@Suite struct DebrisDiskPresetTests {
    @Test func presetsAreConsistent() throws {
        for s in [PlanetSystem.fomalhaut, .vega, .betaPictoris, .epsilonEridani, .solWithBelts] {
            #expect(!s.belts.isEmpty)
            #expect(s.belts.allSatisfy { $0.outerAU > $0.innerAU })
            #expect(try PlanetSystemDocument.decode(PlanetSystemDocument(system: s).encoded()).system == s)
        }
        // All belts in these systems lie outside the habitable zone.
        for s in [PlanetSystem.fomalhaut, .vega, .betaPictoris, .epsilonEridani] {
            #expect(s.belts.allSatisfy { $0.innerAU > s.habitableZone.optimisticOuterAU })
        }
        #expect(abs(SystemLayout.au(displayRadius: SystemLayout.orbitRadius(au: 7.3)) - 7.3) < 1e-9)
    }
}
