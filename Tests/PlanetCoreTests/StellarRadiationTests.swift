import Foundation
import Testing
import PlanetCore

/// #27: the exact radiative relation and temperature classes.
@Suite struct StellarRadiationTests {
    @Test func solarCalibration() throws {
        #expect(try StellarRadiation.luminosity(temperatureK: 5772, radiusSolar: 1) == 1)
        #expect(try StellarRadiation.radius(temperatureK: 5772, luminositySolar: 1) == 1)
        #expect(try StellarRadiation.temperature(radiusSolar: 1, luminositySolar: 1) == 5772)
    }

    @Test(arguments: [(2566.0, 0.114), (3042, 0.154), (9940, 1.71), (4600, 25), (25_000, 0.012), (40_000, 12)])
    func forwardAndInverseAgree(t: Double, r: Double) throws {
        let l = try StellarRadiation.luminosity(temperatureK: t, radiusSolar: r)
        #expect(abs(try StellarRadiation.radius(temperatureK: t, luminositySolar: l) / r - 1) < 1e-12)
        #expect(abs(try StellarRadiation.temperature(radiusSolar: r, luminositySolar: l) / t - 1) < 1e-12)
    }

    @Test func rejectsInvalidInputs() {
        for bad in [0.0, -1, .nan, .infinity] {
            #expect(throws: StellarRadiation.Failure.notFinitePositive(field: .temperature)) {
                try StellarRadiation.luminosity(temperatureK: bad, radiusSolar: 1)
            }
            #expect(throws: StellarRadiation.Failure.notFinitePositive(field: .luminosity)) {
                try StellarRadiation.radius(temperatureK: 5772, luminositySolar: bad)
            }
        }
    }

    @Test func rejectsOverflowAndUnderflow() {
        #expect(throws: StellarRadiation.Failure.unrepresentable(field: .luminosity)) {
            try StellarRadiation.luminosity(temperatureK: 1e300, radiusSolar: 1)
        }
        #expect(throws: StellarRadiation.Failure.unrepresentable(field: .luminosity)) {
            try StellarRadiation.luminosity(temperatureK: 1e-300, radiusSolar: 1)
        }
        // Extreme but representable inputs survive through square roots.
        #expect((try? StellarRadiation.temperature(radiusSolar: 1e200, luminositySolar: 1e300)) != nil)
    }

    @Test func mismatch() {
        #expect(StellarRadiation.mismatch(temperatureK: 5772, radiusSolar: 1, luminositySolar: 1) == 0)
        #expect(abs(StellarRadiation.mismatch(temperatureK: 5772, radiusSolar: 1, luminositySolar: 2)! - 1) < 1e-12)
        #expect(StellarRadiation.mismatch(temperatureK: 5772, radiusSolar: 1, luminositySolar: -1) == nil)
    }

    @Test func temperatureClasses() {
        #expect(TemperatureClass(temperatureK: 5772)?.description == "G2")
        #expect(TemperatureClass(temperatureK: 9700)?.description == "A0")
        #expect(TemperatureClass(temperatureK: 3850)?.description == "M0")
        #expect(TemperatureClass(temperatureK: 2400)?.description == "M9.5")
        #expect(TemperatureClass(temperatureK: 41_400)?.description == "O5")
        #expect(TemperatureClass(temperatureK: 2566)?.letter == "M")
        #expect(TemperatureClass(temperatureK: 2000) == nil)
        #expect(TemperatureClass(temperatureK: 60_000) == nil)
        #expect(TemperatureClass(temperatureK: .nan) == nil)
    }

    /// Hotter never gives a later class.
    @Test func temperatureClassIsMonotonic() {
        var last = -1.0
        for t in stride(from: 41_400.0, through: 2400, by: -25) {
            let c = TemperatureClass(temperatureK: t)!
            let p = Double(["O", "B", "A", "F", "G", "K", "M"].firstIndex(of: c.letter)!) * 10 + c.subclass
            #expect(p >= last)
            last = p
        }
    }
}
