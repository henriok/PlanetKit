import Foundation
import Testing
@testable import PlanetCore

@Suite struct GiantStormsTests {
    @Test func jupiterGreatStormLatitude() throws {
        var spec = PlanetSpec.preset(try #require(FABCode("TFA")))
        spec.hasGreatStorm = true
        let great = try #require(GiantStorms.storms(for: spec).first(where: { $0.isGreat }))
        #expect(abs(great.coordinate.latitudeDeg - (-20.5)) < 1.5)
        #expect(great.color.x > great.color.z) // reddish, not Neptune-blue
    }

    @Test func uranusDarkSpotsNotRed() throws {
        let spec = PlanetSpec.preset(try #require(FABCode("QFA")))
        let storms = GiantStorms.storms(for: spec)
        #expect(storms.count == 2)
        for s in storms {
            #expect(s.style == .darkSpot)
            #expect(s.color.z > s.color.x)
        }
    }

    @Test func saturnStormsArePaleNotJupiterRed() throws {
        let spec = PlanetSpec.preset(try #require(FABCode("SFA")))
        let storms = GiantStorms.storms(for: spec)
        #expect(!storms.isEmpty)
        for s in storms {
            #expect(!(s.color.x > 0.58 && s.color.z < 0.35), "Saturn must not use Jupiter red-spot hues")
        }
    }

    @Test func stormCountCap() throws {
        var spec = PlanetSpec.preset(try #require(FABCode("TFA")))
        spec.stormCount = 0
        #expect(GiantStorms.storms(for: spec).isEmpty)
        spec.stormCount = 2
        #expect(GiantStorms.storms(for: spec).count == 2)
    }

    @Test func deterministicForSeed() throws {
        let fab = try #require(FABCode("TFA"))
        let a = GiantStorms.storms(for: .preset(fab, seed: 42))
        let b = GiantStorms.storms(for: .preset(fab, seed: 42))
        #expect(a == b)
    }
}