import Foundation
import Testing
import PlanetCore

/// #27: type-aware modelled stars, catalogue checks and provenance.
@Suite struct StellarModelTests {
    @Test func radiativePairsDeriveOnlyTheThird() throws {
        let s = try StellarModel.resolve(stage: .giant, input: .radiative(.temperatureRadius, first: 4600, second: 25, massSolar: 1.2))
        #expect(s.derived == [.luminosity] && s.massSolar == 1.2 && s.radiusSolar == 25 && s.temperatureK == 4600)
        let back = try StellarModel.resolve(stage: .giant, input: .radiative(.radiusLuminosity, first: 25, second: s.luminositySolar, massSolar: 1.2))
        #expect(back.derived == [.temperature] && abs(back.temperatureK - 4600) < 1e-9)
        #expect(!s.warnings.contains { $0.kind == .approximate })
    }

    @Test func mainSequenceMassModel() throws {
        let sun = try StellarModel.resolve(stage: .mainSequence, input: .mainSequenceMass(massSolar: 1))
        #expect(sun.radiusSolar == 1 && sun.luminositySolar == 1 && abs(sun.temperatureK - 5772) < 1e-9)
        #expect(sun.derived == [.radius, .luminosity, .temperature])
        #expect(sun.warnings.filter { $0.kind == .approximate }.count == 3)
        #expect(sun.temperatureClass?.letter == "G")
        // Heavier is brighter and hotter across the validated range.
        var last = try StellarModel.resolve(stage: .mainSequence, input: .mainSequenceMass(massSolar: 0.1))
        for m in stride(from: 0.12, through: 20, by: 0.02) {
            let s = try StellarModel.resolve(stage: .mainSequence, input: .mainSequenceMass(massSolar: m))
            #expect(s.luminositySolar > last.luminositySolar && s.radiusSolar > last.radiusSolar)
            last = s
        }
    }

    /// No jumps at the broken power-law joints.
    @Test(arguments: [0.43, 1.0, 2.0])
    func mainSequenceIsContinuous(m: Double) {
        let e = 1e-9
        #expect(abs(StellarModel.mainSequenceLuminosity(massSolar: m - e) / StellarModel.mainSequenceLuminosity(massSolar: m + e) - 1) < 1e-6)
        #expect(abs(StellarModel.mainSequenceRadius(massSolar: m - e) / StellarModel.mainSequenceRadius(massSolar: m + e) - 1) < 1e-6)
    }

    @Test func noExtrapolationOrWrongStage() {
        #expect(throws: StellarModelError.outOfRange(field: .mass, value: 30, range: StellarModel.mainSequenceMassRange)) {
            try StellarModel.resolve(stage: .mainSequence, input: .mainSequenceMass(massSolar: 30))
        }
        // Giants never come from mass alone.
        #expect(throws: StellarModelError.inputNotForStage(.giant)) {
            try StellarModel.resolve(stage: .giant, input: .mainSequenceMass(massSolar: 1))
        }
        #expect(throws: StellarModelError.outOfRange(field: .mass, value: 1.4, range: StellarModel.whiteDwarfMassRange)) {
            try StellarModel.resolve(stage: .whiteDwarf, input: .whiteDwarfMass(massSolar: 1.4, temperatureK: 10_000))
        }
        #expect(throws: StellarModelError.radiation(.notFinitePositive(field: .mass))) {
            try StellarModel.resolve(stage: .giant, input: .radiative(.temperatureRadius, first: 4600, second: 25, massSolar: 0))
        }
    }

    /// Sirius B: 1.02 M☉, 25 000 K, ~0.0084 R☉.
    @Test func whiteDwarfMassRadius() throws {
        let s = try StellarModel.resolve(stage: .whiteDwarf, input: .whiteDwarfMass(massSolar: 1.02, temperatureK: 25_000))
        #expect(abs(s.radiusSolar - 0.0084) < 0.0015)
        #expect(s.temperatureK == 25_000 && s.derived == [.radius, .luminosity])
        // Heavier white dwarfs are smaller.
        #expect(StellarModel.whiteDwarfRadius(massSolar: 1.2) < StellarModel.whiteDwarfRadius(massSolar: 0.6))
    }

    @Test func catalogueIsNeverChanged() {
        let ok = StellarModel.check(stage: .mainSequence, temperatureK: 2566, radiusSolar: 0.114, luminositySolar: 5.5e-4, massSolar: 0.09)!
        #expect(ok.warnings.allSatisfy { $0.kind != .radiativeMismatch } && ok.derived.isEmpty)
        let bad = StellarModel.check(stage: .mainSequence, temperatureK: 5772, radiusSolar: 1, luminositySolar: 3, massSolar: 1)!
        #expect(bad.luminositySolar == 3 && bad.radiusSolar == 1 && bad.temperatureK == 5772)
        #expect(bad.warnings.contains { $0.kind == .radiativeMismatch })
        #expect(StellarModel.check(stage: .mainSequence, temperatureK: 5772, radiusSolar: 0, luminositySolar: 1, massSolar: 1) == nil)
    }

    @Test func applyingKeepsBodiesAndRecordsProvenance() throws {
        let sol = PlanetSystem.sol
        let star = try StellarModel.resolve(stage: .mainSequence, input: .mainSequenceMass(massSolar: 0.8))
        let edited = sol.applying(star, input: .mainSequenceMass(massSolar: 0.8))
        #expect(edited.bodies == sol.bodies && edited.starId == sol.starId && edited.spectralClass == sol.spectralClass)
        #expect(edited.starMassSolar == 0.8 && edited.starProvenance?.mode == .modelled)
        #expect(edited.starProvenance?.modelVersion == StellarModel.version)
        #expect(sol.starProvenance == nil) // the original is a value; cancelling is free
        let doc = try PlanetSystemDocument.decode(PlanetSystemDocument(system: edited).encoded())
        #expect(doc.system == edited)
    }

    @Test func oldFilesHaveNoProvenance() throws {
        let json = #"{"name":"Old","starTemperatureK":4000,"starRadiusSolar":0.7,"bodies":[]}"#
        let s = try JSONDecoder().decode(PlanetSystem.self, from: Data(json.utf8))
        #expect(s.starProvenance == nil && s.starLuminositySolar == 1)
    }

    /// Unknown provenance from a newer PlanetKit reads as absent; stored values still load.
    @Test func unknownProvenanceStillLoads() throws {
        for prov in [#"{"mode":"simulated"}"#, #"{"mode":"modelled","stage":"neutronStar"}"#,
                     #"{"mode":"modelled","stage":"giant","input":{"evolutionTrack":{"ageGyr":4}}}"#] {
            let json = #"{"name":"New","starTemperatureK":4000,"starRadiusSolar":0.7,"starLuminositySolar":0.1,"starProvenance":"#
                + prov + #","bodies":[]}"#
            let s = try JSONDecoder().decode(PlanetSystem.self, from: Data(json.utf8))
            #expect(s.starProvenance == nil && s.starTemperatureK == 4000 && s.starLuminositySolar == 0.1)
        }
    }

    @Test func recomputeChecksTheModelVersion() throws {
        let input = StellarInput.whiteDwarfMass(massSolar: 0.6, temperatureK: 12_000)
        let star = try StellarModel.resolve(stage: .whiteDwarf, input: input)
        let sys = PlanetSystem.sol.applying(star, input: input)
        // The draft is reconstructable from the stored provenance.
        #expect(try sys.starProvenance!.recompute() == star)
        let back = try JSONDecoder().decode(PlanetSystem.self, from: JSONEncoder().encode(sys))
        #expect(try back.starProvenance!.recompute() == star)
        var future = sys.starProvenance!; future.modelVersion = 99
        #expect(throws: StellarModelError.unsupportedModelVersion(99)) { try future.recompute() }
        #expect(throws: StellarModelError.notModelled) { try StarProvenance(mode: .catalogue).recompute() }
        // Loading never re-runs the model: stored values win even if they disagree.
        var edited = sys; edited.starLuminositySolar = 5
        let loaded = try JSONDecoder().decode(PlanetSystem.self, from: JSONEncoder().encode(edited))
        #expect(loaded.starLuminositySolar == 5)
    }

    /// `PLANETKIT_WRITE_FIXTURES=1 swift test --filter stellarFixtures` rewrites
    /// the bundled file (only when `StellarModel.version` is bumped on purpose).
    @Test func stellarFixturesMatchThisBuild() throws {
        if ProcessInfo.processInfo.environment["PLANETKIT_WRITE_FIXTURES"] != nil {
            let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().appendingPathComponent("Sources/PlanetCore/Fixtures/stellar-model.json")
            let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            try enc.encode(StellarFixtures(modelVersion: StellarModel.version, cases: StellarFixtures.referenceCases)).write(to: url)
            return
        }
        let f = try StellarFixtures.bundled
        #expect(f.cases.count >= 14)
        #expect(f.cases.filter { $0.error != nil }.count == 4)
        #expect(StellarFixtures.check(f) == [])
    }
}
