import Foundation
import Testing
@testable import PlanetCore

@Suite struct StarVariabilityTests {
    /// Peak-to-peak flux matches the magnitude amplitude.
    @Test func amplitudeMatchesMagnitudes() {
        for v in [StarVariability.deltaCephei, .rrLyrae, .mira] {
            let c = v.lightCurve(samples: 512)
            let mag = 2.5 * log10(c.max()! / c.min()!)
            #expect(abs(mag - v.amplitudeMag) < 0.03, "\(v.kind)")
        }
    }

    /// Cepheids rise fast and decline slowly: the maximum comes early in the cycle.
    @Test func cepheidIsSawtooth() {
        let c = StarVariability.deltaCephei.lightCurve(samples: 400)
        let iMax = c.indices.max { c[$0] < c[$1] }!, iMin = c.indices.min { c[$0] < c[$1] }!
        #expect(Double(iMax) / 400 < 0.3)
        #expect(iMin > 300 || iMin < 5)
        let st = StarVariability.deltaCephei.state(phase: 0.25)
        #expect(st.temperatureOffsetK > 500)
    }

    /// Algol: deep primary at phase 0, shallow secondary at 0.5, flat between.
    @Test func algolEclipses() {
        let a = StarVariability.algol
        #expect(abs(a.state(phase: 0).luminosity - 0.32) < 0.01)
        #expect(abs(a.state(phase: 0.5).luminosity - 0.95) < 0.01)
        #expect(a.state(phase: 0.25).luminosity == 1)
        #expect(a.state(phase: 0.25).radius == 1)
    }

    @Test func displayClockAndRoundTrip() throws {
        let s = PlanetSystem.deltaCephei
        #expect(s.variableState(seconds: 0) == s.variableState(seconds: s.variability!.displayCycleSeconds))
        #expect(PlanetSystem.sol.variableState(seconds: 1) == nil)
        for sys in [PlanetSystem.deltaCephei, .rrLyrae, .mira, .betelgeuse, .algol] {
            let doc = PlanetSystemDocument(system: sys)
            #expect(doc.version == 1)
            #expect(try PlanetSystemDocument.decode(doc.encoded()) == doc)
        }
        #expect(!String(decoding: try PlanetSystemDocument(system: .sol).encoded(), as: UTF8.self).contains("variability"))
        // Unknown kind from a newer writer: loads as a steady star.
        let future = #"{"name":"X","bodies":[],"variability":{"kind":"magnetar","periodDays":1,"amplitudeMag":1,"temperatureSwingK":0,"radiusSwing":0,"primaryDepth":0,"secondaryDepth":0,"eclipseWidth":0.1,"displayCycleSeconds":5}}"#
        #expect(try JSONDecoder().decode(PlanetSystem.self, from: Data(future.utf8)).variability == nil)
        let minimal = #"{"name":"X","bodies":[],"variability":{"kind":"mira","periodDays":300,"amplitudeMag":1}}"#
        #expect(try JSONDecoder().decode(PlanetSystem.self, from: Data(minimal.utf8)).variability?.displayCycleSeconds == 6)
    }
}
