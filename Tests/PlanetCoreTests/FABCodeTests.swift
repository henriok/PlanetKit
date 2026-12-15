import Foundation
import Testing
@testable import PlanetCore

@Suite struct FABCodeTests {
    @Test func malformedCodesReportWhy() {
        #expect(FABCode.parse("XX") == .failure(.wrongLength(2)))
        #expect(FABCode.parse("PAA") == .failure(.reservedPhysical("P")))
        #expect(FABCode.parse("ZAA") == .failure(.reservedPhysical("Z")))
        #expect(FABCode.parse("XFA") == .failure(.reservedPhysical("X")))
        #expect(FABCode("NEA") != nil)
        #expect(FABCode("OFA") != nil)
        #expect(FABCode.parse("FIA") == .failure(.unknownAtmosphere("I")))
        #expect(FABCode.parse("FAZ") == .failure(.unknownBiology("Z")))
        #expect(FABCode(" fac ")?.description == "FAC")
    }

    @Test func everyLetterParsesAndIsDescribed() {
        for c in FABCode.physicalLetters { #expect(FABCode.physicalDescriptions[c] != nil, "F:\(c)") }
        for c in FABCode.atmosphereLetters { #expect(FABCode.atmosphereDescriptions[c] != nil, "A:\(c)") }
        for c in FABCode.biologyLetters { #expect(FABCode.biologyDescriptions[c] != nil, "B:\(c)") }
    }

    @Test func sizeClassesFollowTheAlphabet() {
        #expect(FABCode("ACA")!.sizeClass == .mini)
        #expect(FABCode("HBG")!.sizeClass == .mid)
        #expect(FABCode("KDB")!.sizeClass == .superEarth)
        #expect(FABCode("QFA")!.sizeClass == .iceGiant)
        #expect(FABCode("UFA")!.sizeClass == .superGas)
        #expect(FABCode("WFA")!.kind == .brownDwarf)
        #expect(FABCode("NEA")!.sizeClass == .protoplanet)
        #expect(FABCode("NEA")!.kind == .solid)
        #expect(FABCode("OFA")!.kind == .gasGiant)
        #expect(FABCode("OFA")!.isProtoplanet && !FABCode("FAC")!.isProtoplanet)
    }

    /// Document calibration: Earth after Theia = NEA, accreting Jupiter = OFA.
    @Test(arguments: ["NEA", "NGA", "NCA", "NBA", "NDA", "OFA"])
    func protoplanetCodesAreAllowed(_ text: String) throws {
        #expect(!(try #require(FABCode(text))).findings.hasErrors, "\(text)")
    }

    // Each forbidden row of the document, with one code per letter it names.
    @Test(arguments: ["AFA", "EFA", "LFA", "MFA",                     // solid/micro + A:F
                      "QAA", "RBA", "SCA", "TDA", "UHA", "WAA",       // giant + A:A/B/C/D/H
                      "FCA", "JCC",                                   // surface ocean + vacuum
                      "MAA", "MDA",                                   // micro + thick air
                      "NAA", "NFA", "NHA",                            // solid proto + air-like / H/He / patchy
                      "OAA", "OEA", "OGA",                            // gas proto without A:F
                      "NEB", "NGC", "OFC", "OFF"])                    // proto + life
    func forbiddenCombinationsAreErrors(_ text: String) throws {
        let code = try #require(FABCode(text))
        #expect(code.findings.hasErrors, "\(text) should be forbidden")
    }

    @Test(arguments: ["TGA", "QGA", "CCA", "GCA", "KCA"])
    func conditionalCombinationsAreAllowed(_ text: String) throws {
        #expect(!(try #require(FABCode(text))).findings.hasErrors)
    }

    @Test(arguments: ["AAA", "TFC", "QFC", "NCA"])
    func unlikelyCombinationsAreFlagged(_ text: String) throws {
        let findings = try #require(FABCode(text)).findings
        #expect(!findings.hasErrors)
        #expect(findings.contains { $0.severity == .unlikely })
    }

    /// Exhaustive: exactly these rules decide what is forbidden.
    @Test func ruleTableIsExhaustive() {
        var forbidden = 0
        for p in FABCode.physicalLetters { for a in FABCode.atmosphereLetters { for b in FABCode.biologyLetters {
            let code = FABCode(String([p, a, b]))!
            let giant = "QRSTUVW".contains(p)
            let proto = "NO".contains(p)
            let expected = (!giant && !proto && a == "F") || (giant && "ABCDH".contains(a))
                || ("FJ".contains(p) && a == "C") || (p == "M" && "AD".contains(a))
                || (p == "N" && "AFH".contains(a)) || (p == "O" && a != "F") || (proto && b != "A")
            #expect(code.findings.hasErrors == expected, "\(code)")
            if expected { forbidden += 1 }
        } } }
        #expect(forbidden > 0)
    }
}

@Suite(.serialized) struct CatalogueTests {
    @Test func everyCatalogueCodeIsAllowed() {
        for e in Catalogue.entries {
            #expect(!e.code.findings.hasErrors, "\(e.name) \(e.code): \(e.code.violation ?? "")")
        }
    }

    @Test func calibrationBodiesMatchTheDocument() {
        let expected = ["Earth": "FAC", "Moon": "ACA", "Mars": "EBA", "Venus": "EEA", "Europa": "CCA",
                        "Titan": "BGA", "Phobos": "MCA", "Jupiter": "TFA", "Saturn": "SFA", "Neptune": "QFA",
                        "Mercury": "ACA", "Uranus": "QFA"]
        for (name, code) in expected { #expect(Catalogue.entry(named: name)?.code.description == code, "\(name)") }
    }

    @Test func groupsAreExpandedAndNamesUnique() {
        let names = Catalogue.builtIn.map(\.name)
        #expect(Set(names).count == names.count)
        #expect(Catalogue.systems.first == "Sol")
        #expect(Set(Catalogue.builtIn.map(\.system)) == ["Sol", "Protoplanets"])
    }

    /// #7: private bodies are loaded at runtime instead of shipping in the package.
    @Test func bodiesCanBeRegisteredFromJSON() throws {
        let json = #"""
        [{"system": "Test", "name": "Alpha, Beta", "fab": "DCA"},
         {"system": "Test", "name": "Gamma", "fab": "ACA*", "radiusKm": 900},
         {"system": "Test", "name": "Hot planetesimal", "fab": "ACA", "note": "Override"}]
        """#
        let list = try Catalogue.decode(Data(json.utf8))
        #expect(list.map(\.name) == ["Alpha", "Beta", "Gamma", "Hot planetesimal"])
        #expect(list[2].uncertain && list[2].spec().radiusKm == 900)
        #expect(throws: (any Error).self) { try Catalogue.decode(Data(#"[{"system":"T","name":"X","fab":"PAA"}]"#.utf8)) }

        Catalogue.register(list)
        defer { Catalogue.removeRegistered() }
        #expect(Catalogue.entry(named: "beta")?.code.description == "DCA")
        #expect(Catalogue.entry(named: "hot planetesimal")?.note == "Override")
        #expect(Catalogue.systems.contains("Test"))
    }

    @Test func folderLoadReadsOnlyJSON() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data(#"[{"system":"Folder","name":"Delta","fab":"CCA"}]"#.utf8).write(to: dir.appendingPathComponent("a.json"))
        try Data("not json".utf8).write(to: dir.appendingPathComponent("notes.txt"))
        let list = try Catalogue.decode(Data(contentsOf: dir.appendingPathComponent("a.json")))
        #expect(list.map(\.name) == ["Delta"])
        let loaded = try Catalogue.load(directory: dir)
        defer { Catalogue.removeRegistered() }
        #expect(loaded.map(\.name) == ["Delta"])
        #expect(Catalogue.entry(named: "Delta")?.system == "Folder")
    }

    @Test func protoplanetExamplesAreRenderable() {
        let protos = Catalogue.entries.filter { $0.system == "Protoplanets" }
        #expect(protos.count >= 6)
        #expect(Catalogue.entry(named: "Proto-Earth")?.code.description == "NEA")
        #expect(Catalogue.entry(named: "Proto-Jupiter")?.code.description == "OFA")
        for e in protos {
            let s = e.spec()
            #expect(!s.findings.hasErrors, "\(e.name): \(s.findings.errors)")
            #expect(s.name == e.name)
        }
        #expect(Catalogue.entry(named: "Proto-Earth")?.spec().hasRings == true)
    }

    /// Presets for every generated catalogue code must be renderable and
    /// consistent with their own code.
    @Test func presetsForCatalogueCodesAreConsistent() {
        for code in Set(Catalogue.entries.map(\.code)) where code.isGenerated {
            let findings = PlanetSpec.preset(code).findings
            #expect(!findings.hasErrors, "\(code): \(findings.errors)")
            let notes = findings.filter { $0.severity == .note }
            #expect(notes.isEmpty, "\(code): \(notes)")
        }
    }
}

@Suite struct PlanetSpecTests {
    @Test func presetsFollowAxes() {
        #expect(PlanetSpec.preset(FABCode("ACA")!).atmosphereDensity == 0)
        #expect(PlanetSpec.preset(FABCode("SFA")!).hasRings)
        #expect(PlanetSpec.preset(FABCode("FAC")!).waterCoverage > 0.5)
    }

    @Test(arguments: ["NEA", "NGA", "NCA", "OFA"])
    func protoplanetPresetsAreConsistent(_ text: String) throws {
        let s = PlanetSpec.preset(try #require(FABCode(text)))
        #expect(!s.findings.hasErrors, "\(text): \(s.findings.errors)")
        #expect(s.findings.filter { $0.severity == .note }.isEmpty, "\(text)")
        #expect(s.population == 0 && s.vegetation == 0 && s.waterCoverage == 0)
    }

    @Test func protoplanetPresetsFollowTheDocument() {
        let n = PlanetSpec.preset(FABCode("NEA")!), o = PlanetSpec.preset(FABCode("OFA")!)
        #expect(n.plateCount == 0 && n.iceCoverage == 0)
        // Gas protoplanets are swollen, ~1.5–3 RJ (RJ = 69 911 km).
        #expect(o.radiusKm > 1.5 * 69_911 && o.radiusKm < 3 * 69_911)
    }

    /// F:N may carry an optional impact debris ring: off by default, inside
    /// the Roche zone, and allowed by the spec checks when switched on.
    @Test func protoplanetDebrisRingIsOptional() {
        var n = PlanetSpec.preset(FABCode("NEA")!)
        #expect(!n.hasRings)
        #expect(n.ringInnerRadii > 1 && n.ringOuterRadii <= 3.0 && n.ringInnerRadii < n.ringOuterRadii)
        n.hasRings = true
        #expect(!n.findings.hasErrors, "\(n.findings.errors)")
        #expect(n.findings.filter { $0.severity == .note }.isEmpty)
        #expect(!PlanetSpec.preset(FABCode("OFA")!).hasRings)
    }

    @Test func outOfRangeValuesAreErrors() {
        var s = PlanetSpec.preset(FABCode("FAC")!)
        s.waterCoverage = 1.5
        s.rockColor = [2, 0, 0]
        let errors = s.findings.errors.map(\.message)
        #expect(errors.contains { $0.hasPrefix("Water") })
        #expect(errors.contains { $0.hasPrefix("Rock colour") })
    }

    @Test func slidersContradictingTheCodeAreNoted() {
        var s = PlanetSpec.preset(FABCode("ACA")!)
        s.atmosphereDensity = 1
        #expect(s.findings.contains { $0.severity == .note && $0.message.hasPrefix("A:C") })
    }

    /// #3: biology and civilisation are independent.
    @Test(arguments: ["FAC", "FAD", "FAE", "FAF", "FAG", "JDC"])
    func civilisationCanBeTurnedOff(_ code: String) {
        let fab = FABCode(code)!
        let wild = PlanetSpec.preset(fab, seed: 0x61, civilisation: false)
        var settled = PlanetSpec.preset(fab, seed: 0x61)
        #expect(wild.population == 0)
        // Everything except the civilisation fields matches the default preset.
        settled.population = 0; settled.techLevel = wild.techLevel
        #expect(wild == settled)
    }

    @Test func civilisationDefaultsFollowTheBCode() {
        #expect(PlanetSpec.preset(FABCode("FAC")!).population == 0.45)
        var s = PlanetSpec.preset(FABCode("FAF")!, civilisation: false)
        s.applyCivilisationDefaults()
        #expect(s == PlanetSpec.preset(FABCode("FAF")!))
        #expect(PlanetSpec.preset(FABCode("TFA")!).population == 0)
    }
}

@Suite struct PlanetDocumentTests {
    @Test func roundTrips() throws {
        var spec = PlanetSpec.preset(FABCode("JDC")!, seed: 42)
        spec.name = "Example"
        let data = try PlanetDocument(spec: spec).encoded()
        #expect(try PlanetDocument.decode(data).spec == spec)
    }

    @Test func everyEditableFieldRoundTrips() throws {
        // Every field set away from its preset value, for each planet family.
        for code in ["FAC", "NEA", "TFA", "QFA", "OFA"] {
            var s = PlanetSpec.preset(FABCode(code)!, seed: 0xDEAD_BEEF_CAFE)
            s.name = "Edited \(code) – ö"
            s.radiusKm += 123.25; s.waterCoverage = 0.37; s.vegetation = 0.21; s.mountainHeightKm = 13.5
            s.plateCount = 17; s.craterDensity = 0.44; s.cloudCoverage = 0.33; s.axialTiltDeg = 97.5
            s.iceCoverage = 0.29; s.atmosphereDensity = 2.25
            s.rockColor = [0.1, 0.2, 0.3]; s.vegetationColor = [0.4, 0.5, 0.6]; s.oceanColor = [0.7, 0.8, 0.9]
            s.atmosphereColor = [0.15, 0.25, 0.35]; s.bandColorA = [0.45, 0.55, 0.65]; s.bandColorB = [0.75, 0.85, 0.95]
            s.hasRings = true; s.ringInnerRadii = 1.37; s.ringOuterRadii = 2.91
            s.starTemperatureK = 4321; s.population = 0.66; s.techLevel = 0.12
            s.cloudColor = [0.9, 0.6, 0.3]; s.haze = 0.41; s.volcanism = 0.52; s.aurora = 0.73
            let back = try PlanetDocument.decode(try PlanetDocument(spec: s).encoded()).spec
            #expect(back == s, "\(code) did not round-trip")
        }
    }

    @Test func missingFieldsTakeThePresetValues() throws {
        let json = #"{"format":"plangen3.planet","version":1,"spec":{"fab":"SFA","seed":7,"name":"Ringed giant"}}"#
        let doc = try PlanetDocument.decode(Data(json.utf8))
        var expected = PlanetSpec.preset(FABCode("SFA")!, seed: 7)
        expected.name = "Ringed giant"
        #expect(doc.spec == expected)
    }

    @Test func unknownFieldsAreIgnored() throws {
        let json = #"{"format":"planetgen.planet","version":1,"extra":true,"spec":{"fab":"FAC","futureField":3}}"#
        #expect(try PlanetDocument.decode(Data(json.utf8)).spec.fab.description == "FAC")
    }

    /// #3: an explicit `population` in a file wins over the preset, both ways.
    @Test func explicitPopulationIsKept() throws {
        let zero = #"{"format":"planetgen.planet","version":1,"spec":{"fab":"FAC","population":0}}"#
        #expect(try PlanetDocument.decode(Data(zero.utf8)).spec.population == 0)
        let some = #"{"format":"planetgen.planet","version":1,"spec":{"fab":"FAA","population":0.3}}"#
        #expect(try PlanetDocument.decode(Data(some.utf8)).spec.population == 0.3)
    }

    @Test func rejectsWrongFormatNewerVersionAndBadCodes() {
        func error(_ json: String) -> PlanetDocument.LoadError? {
            do { _ = try PlanetDocument.decode(Data(json.utf8)); return nil }
            catch { return error as? PlanetDocument.LoadError }
        }
        #expect(error(#"{"format":"other","version":1,"spec":{"fab":"FAC"}}"#) == .notAPlanetFile("other"))
        #expect(error(#"{"format":"planetgen.planet","version":99,"spec":{"fab":"FAC"}}"#) == .unsupportedVersion(99))
        if case .invalid(let reason) = error(#"{"format":"planetgen.planet","version":1,"spec":{"fab":"PAA"}}"#) {
            #expect(reason.contains("reserved"))
        } else { Issue.record("expected invalid") }
        if case .invalid = error("not json") {} else { Issue.record("expected invalid") }
    }

    @Test func checkedInSchemaExampleLoads() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("docs/examples/super-earth.planet").standardizedFileURL
        let doc = try PlanetDocument.decode(try Data(contentsOf: url))
        #expect(doc.spec.name == "Example super-Earth")
        #expect(!doc.spec.findings.hasErrors)
    }
}
