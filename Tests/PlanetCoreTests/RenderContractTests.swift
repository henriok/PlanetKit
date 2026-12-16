import Foundation
import Testing
@testable import PlanetCore

/// #18: one render contract for PlanetKit, PlanetGen and Galaxy Simulator.
@Suite struct RenderContractTests {
    static let trappist = PlanetSystem(name: "TRAPPIST-1", starId: "trappist-1", starTemperatureK: 2566,
                                       starRadiusSolar: 0.1192, starLuminositySolar: 5.5e-4, starMassSolar: 0.0898,
                                       spectralClass: "M8V", bodies: [])

    @Test func seedIsPinnedFNV1a() {
        #expect(PlanetSeed.fnv1a("") == 0xcbf2_9ce4_8422_2325)
        // Galaxy Simulator's stableHash("sun/earth"), computed independently.
        #expect(PlanetSeed.derive(starId: "sun", bodyId: "earth") == PlanetSeed.fnv1a("sun/earth"))
        #expect(PlanetSeed.fnv1a("a") == 0xaf63_dc4c_8601_ec8c)
        #expect(PlanetSeed.system(starId: "sun", version: 1) != PlanetSeed.system(starId: "sun", version: 2))
    }

    /// #23: Sol's star id is the language-neutral catalogue name "Sol" (exact case).
    @Test func solStarIdIsSol() {
        #expect(PlanetSystem.solStarId == "Sol")
        #expect(PlanetSystem.sol.starId == "Sol")
        #expect(Catalogue.entry(named: "Earth")!.starId == "Sol")
        #expect(PlanetSeed.derive(starId: "Sol", bodyId: "earth") == 0x2f99_48b9_24b0_272e)
        #expect(PlanetSeed.derive(starId: "Sol", bodyId: "earth") != PlanetSeed.derive(starId: "sun", bodyId: "earth"))
        #expect(Catalogue.entry(named: "Earth")!.seed == PlanetSeed.derive(starId: "Sol", bodyId: "earth"))
    }

    /// Only "Sol" is Sol: "sun" (the id before #23) and other spellings are
    /// ordinary stars, so their bodies get the generic preset, not the catalogue look.
    @Test func onlySolIsSol() {
        let earth = BodyFacts(id: "earth", name: "Earth", fab: FABCode("FAC")!, orbitAU: 1)
        for id in ["sun", "sol", "SOL", "Solen"] {
            #expect(RenderContract.catalogueEntry(for: earth, starId: id) == nil, "\(id)")
            let other = PlanetSystem(name: "Sol", starId: id, starTemperatureK: 5772, starRadiusSolar: 1,
                                     starLuminositySolar: 1, starMassSolar: 1, facts: [earth])
            let spec = RenderContract.spec(earth, in: other)
            #expect(spec.seed == PlanetSeed.derive(starId: id, bodyId: "earth"))
            #expect(spec.population == 0, "not the catalogue Earth for \(id)")
        }
        #expect(RenderContract.catalogueEntry(for: earth, starId: "Sol") != nil)
    }

    /// Seeds stored in existing documents are never re-derived, whatever the star id.
    @Test func storedSeedsAreKept() throws {
        let json = #"{"format":"planetgen.system","version":1,"system":{"name":"Sol","starId":"sun","bodies":[{"id":"earth","orbitAU":1,"spec":{"fab":"FAC","seed":16782511903954566734,"name":"Earth"}}]}}"#
        let doc = try PlanetSystemDocument.decode(Data(json.utf8))
        #expect(doc.system.starId == "sun")
        #expect(doc.system.bodies[0].spec.seed == 16_782_511_903_954_566_734)
    }

    @Test func slugsAreStable() {
        #expect(SystemBody.slug("Proxima b") == "proxima-b")
        #expect(SystemBody.slug("Koïnon  Prime!") == "koinon-prime")
        #expect(SystemBody.slug("") == "body")
        #expect(PlanetSystem.sol.bodies.map(\.id) == ["mercury", "venus", "earth", "mars", "jupiter", "saturn", "uranus", "neptune"])
    }

    @Test func solBodiesKeepTheCatalogueLook() {
        let earth = BodyFacts(id: "earth", name: "Earth", fab: FABCode("FAC")!, orbitAU: 1)
        let spec = RenderContract.spec(earth, in: .sol)
        #expect(spec.seed == PlanetSeed.derive(starId: "Sol", bodyId: "earth"))
        #expect(spec.seed == Catalogue.entry(named: "Earth")!.seed)
        #expect(spec.population > 0, "Earth keeps its cities")
        #expect(spec == PlanetSystem.sol.spec(of: PlanetSystem.sol.bodies[2]))
        var dark = earth; dark.civilisation = false
        #expect(RenderContract.spec(dark, in: .sol).population == 0)
        // Wrong code: not the catalogue body, so the generic preset with a derived seed.
        var odd = earth; odd.fab = FABCode("EBA")!
        #expect(RenderContract.spec(odd, in: .sol).seed == PlanetSeed.derive(starId: "Sol", bodyId: "earth"))
        #expect(RenderContract.spec(BodyFacts(id: "uranus", name: "Uranus", fab: FABCode("QFA")!, orbitAU: 19.2), in: .sol).hasRings)
    }

    @Test func otherBodiesDeriveSeedAndApplyFacts() {
        let e = BodyFacts(id: "e", name: "TRAPPIST-1 e", fab: FABCode("FAC")!, orbitAU: 0.02925, radiusKm: 5_869,
                          axialTiltDeg: 12, rings: .radii(inner: 1.5, outer: 2))
        let s = RenderContract.spec(e, in: Self.trappist)
        #expect(s.seed == PlanetSeed.derive(starId: "trappist-1", bodyId: "e"))
        #expect(s.name == "TRAPPIST-1 e" && s.radiusKm == 5_869 && s.axialTiltDeg == 12)
        #expect(s.hasRings && s.ringInnerRadii == 1.5)
        #expect(s.population == 0, "no civilisation unless the host asks")
        #expect(s.starTemperatureK == 2566 && abs(s.insolation - 0.643) < 0.01)
        var none = e; none.rings = BodyFacts.Rings.none; none.axialTiltDeg = 200
        let t = RenderContract.spec(none, in: Self.trappist)
        #expect(!t.hasRings && t.axialTiltDeg == 180)
    }

    @Test func systemFileRoundTripsAndOldSystemJSONLoads() throws {
        let doc = PlanetSystemDocument(system: .sol)
        let back = try PlanetSystemDocument.decode(doc.encoded())
        #expect(back == doc)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sol-\(UUID()).planetsystem")
        try doc.write(to: url)
        #expect(try PlanetSystemDocument.read(from: url) == doc)
        try? FileManager.default.removeItem(at: url)
        // 0.5.x system JSON: no starId, no body ids.
        let old = #"{"name":"Old","bodies":[{"spec":{"fab":"FAC","name":"Home"},"orbitAU":1}]}"#
        let s = try JSONDecoder().decode(PlanetSystem.self, from: Data(old.utf8))
        #expect(s.starId == nil && s.bodies[0].id == "home" && s.bodies[0].phase == 0)
    }

    @Test func systemFileRejectsOtherFormats() throws {
        let planet = try PlanetDocument(spec: .preset(FABCode("FAC")!)).encoded()
        #expect(throws: PlanetDocument.LoadError.notAPlanetFile("planetgen.planet")) { try PlanetSystemDocument.decode(planet) }
        let newer = Data(#"{"format":"planetgen.system","version":3,"system":{}}"#.utf8)
        #expect(throws: PlanetDocument.LoadError.unsupportedVersion(3)) { try PlanetSystemDocument.decode(newer) }
    }

    @Test func planetFileReadsAndWritesURLs() throws {
        let doc = PlanetDocument(spec: RenderContract.spec(BodyFacts(id: "mars", name: "Mars", fab: FABCode("EBA")!, orbitAU: 1.52), in: .sol))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("mars-\(UUID()).planet")
        try doc.write(to: url)
        #expect(try PlanetDocument.read(from: url) == doc)
        try? FileManager.default.removeItem(at: url)
    }
}
