import Foundation
import Testing
@testable import PlanetCore

@Suite struct FABCodeTests {
    @Test(arguments: ["FAC", "ACA", "EBA", "EEA", "CCA", "BGA", "MCA", "TFA", "SFA", "QFA", "JDC", "KDB", "HBG", "GDD", "VFA", "UFA"])
    func catalogueCodesAreValid(_ text: String) throws {
        let code = try #require(FABCode(text))
        #expect(code.violation == nil, "\(text): \(code.violation ?? "")")
    }

    @Test(arguments: ["AFA", "TAA", "MAA", "FCA"])
    func forbiddenCombinationsAreRejected(_ text: String) throws {
        let code = try #require(FABCode(text))
        #expect(code.violation != nil)
    }

    @Test func malformedCodesFailToParse() {
        #expect(FABCode("XX") == nil)
        #expect(FABCode("NAA") == nil)
        #expect(FABCode("FAZ") == nil)
    }

    @Test func specRoundTripsThroughJSON() throws {
        let spec = PlanetSpec.preset(FABCode("JDC")!, seed: 42)
        let data = try JSONEncoder().encode(spec)
        let decoded = try JSONDecoder().decode(PlanetSpec.self, from: data)
        #expect(decoded == spec)
    }

    @Test func everyValidLetterHasADescription() {
        for c in "ABCDEFGHIJKLMQRSTUVW" { #expect(FABCode.physicalDescriptions[c] != nil) }
        for c in "ABCDEFGH" { #expect(FABCode.atmosphereDescriptions[c] != nil) }
        for c in "ABCDEFG" { #expect(FABCode.biologyDescriptions[c] != nil) }
    }

    @Test func presetsFollowAxes() {
        #expect(PlanetSpec.preset(FABCode("ACA")!).atmosphereDensity == 0)
        #expect(PlanetSpec.preset(FABCode("SFA")!).hasRings)
        #expect(PlanetSpec.preset(FABCode("FAC")!).waterCoverage > 0.5)
    }
}
