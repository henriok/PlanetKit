import Foundation
import PlanetCore
import Testing

/// #75 step 1: neutron star model, file format version 4 and presets.
@Suite struct NeutronStarTests {
    @Test func lightBendingShowsMoreThanHalfTheSurface() {
        let ns = NeutronStarSystem.vela
        #expect(ns.radiusRs > 2.5 && ns.radiusRs < 3.2, "1.4 M☉, 12 km ≈ 2.9 Rs, got \(ns.radiusRs)")
        #expect(ns.visibleSurfaceFraction > 0.65 && ns.visibleSurfaceFraction < 0.8)
        #expect(ns.redshift > 1.15 && ns.redshift < 1.3)
    }

    @Test func pulsesFollowTheGeometry() {
        // Line of sight inside the beam cone of one pole: a pulse each turn.
        var ns = NeutronStarSystem(magneticTiltDeg: 45, viewAngleDeg: 50, beamWidthDeg: 12)
        #expect(ns.pulseIntensity(phase: 0) > 0.8, "near pole faces the viewer at phase 0")
        #expect(ns.pulseIntensity(phase: 0.25) < 0.2)
        #expect(ns.dutyCycle > 0.02 && ns.dutyCycle < 0.3)
        // Orthogonal rotator seen from the equator: both poles sweep past.
        ns = NeutronStarSystem(magneticTiltDeg: 90, viewAngleDeg: 90, beamWidthDeg: 12)
        #expect(ns.pulseIntensity(phase: 0) > 0.8 && ns.pulseIntensity(phase: 0.5) > 0.8, "interpulse")
        // Aligned rotator seen from the equator: the beams never reach us.
        ns = NeutronStarSystem(magneticTiltDeg: 5, viewAngleDeg: 90, beamWidthDeg: 10)
        #expect(!ns.beamsSweepViewer)
    }

    @Test func displaySpinKeepsTheOrderOfKinds() {
        let ms = NeutronStarSystem.b1257.displaySpinPeriodSeconds
        let vela = NeutronStarSystem.vela.displaySpinPeriodSeconds
        let mag = NeutronStarSystem.magnetar.displaySpinPeriodSeconds
        #expect(ms < vela && vela < mag)
        #expect(ms >= 0.6 && mag <= 8)
        #expect(NeutronStarSystem.magnetar.flareIntensity(seconds: 12.3) > 0.5)
        #expect(NeutronStarSystem.vela.flareIntensity(seconds: 12.3) == 0, "only magnetars flare")
    }

    @Test func roundTripsAsVersion4() throws {
        for s in [PlanetSystem.velaPulsar, .magnetarSGR1806, .millisecondBinary, .psrB1257] {
            let doc = PlanetSystemDocument(system: s)
            #expect(doc.version == 4)
            let back = try PlanetSystemDocument.decode(doc.encoded())
            #expect(back.system == s, "\(s.name)")
        }
        // A plain star system is still written as before.
        #expect(PlanetSystemDocument(system: .sol).version < 4)
    }

    @Test func olderVersionsCannotCarryANeutronStar() throws {
        var json = String(decoding: try PlanetSystemDocument(system: .velaPulsar).encoded(), as: UTF8.self)
        json = json.replacingOccurrences(of: "\"version\" : 4", with: "\"version\" : 3")
        #expect(throws: PlanetDocument.LoadError.self) { try PlanetSystemDocument.decode(Data(json.utf8)) }
    }

    @Test func unknownKindReadsAsPulsar() throws {
        let json = #"{"kind":"quarkStar","massSolar":1.9}"#
        let ns = try JSONDecoder().decode(NeutronStarSystem.self, from: Data(json.utf8))
        #expect(ns.kind == .pulsar && ns.massSolar == 1.9 && ns.radiusKm == 12)
    }

    @Test func b1257HasItsThreePlanets() {
        let s = PlanetSystem.psrB1257
        #expect(s.bodies.map(\.spec.name) == ["Draugr", "Poltergeist", "Phobetor"])
        #expect(s.starLuminositySolar < 0.01, "a pulsar's thermal glow is dim")
        #expect(s.bodies.allSatisfy { $0.spec.atmosphereDensity == 0 && $0.spec.population == 0 })
        let facts = DocumentFact.rows(for: s)
        #expect(facts.contains { $0.label == "Millisecond pulsar" && $0.value.contains("6.2 ms") })
    }
}
