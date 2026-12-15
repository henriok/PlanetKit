import Foundation
import Testing
import PlanetCore
@testable import PlanetForge

/// Ported from Galaxy Simulator's SystemForgeTests, plus the golden fixtures (#18).
@Suite struct PlanetForgeTests {
    let sun = StarInput(id: "sun", teffK: 5772, luminositySolar: 1, massSolar: 1, spectralClass: "G2V")

    @Test func deterministic() {
        #expect(PlanetForge.forge(sun) == PlanetForge.forge(sun))
        #expect(fnv1a("") == 0xcbf2_9ce4_8422_2325)
        #expect(systemSeed(starId: "sun", version: 1) != systemSeed(starId: "sun", version: 2))
        // Same recipe as Galaxy Simulator's SystemForge 1: fnv1a("<id>#v1").
        #expect(systemSeed(starId: "sun") == PlanetSeed.fnv1a("sun#v1"))
    }

    @Test func codesFollowRules() {
        for i in 0..<3000 {
            let teff = [3000.0, 4200, 5772, 7500, 9500][i % 5]
            let star = StarInput(id: "test-\(i)", teffK: teff, luminositySolar: pow(teff / 5772, 6), massSolar: pow(teff / 5772, 1.5))
            for p in PlanetForge.forge(star).planets {
                let code = FABCode(p.fab)
                #expect(code != nil && !(code!.findings.hasErrors), "\(p.fab)")
                let c = Array(p.fab)
                #expect(c[2] != "F", "B:F is narrative only: \(p.fab)")
                #expect(c[1] != "H", "terraforming is narrative only: \(p.fab)")
                #expect(p.orbitAU > 0)
            }
        }
    }

    @Test func lifeIsRare() {
        var eligible = 0, alive = 0
        for i in 0..<20000 {
            let star = StarInput(id: "life-\(i)", teffK: 5772, luminositySolar: 1, massSolar: 1)
            for p in PlanetForge.forge(star).planets where "FGJK".contains(Array(p.fab)[0]) {
                eligible += 1
                if Array(p.fab)[2] != "A" { alive += 1 }
            }
        }
        #expect(eligible > 100)
        #expect(Double(alive) / Double(eligible) < 0.1)
    }

    @Test func forgedSystemFollowsTheContract() throws {
        let star = StarInput(id: "gaia-42", teffK: 4200, luminositySolar: 0.15, massSolar: 0.7, spectralClass: "K5V")
        let system = PlanetSystem(forging: star, name: "Test")
        let forged = PlanetForge.forge(star)
        #expect(system.bodies.count == forged.planets.count)
        for (b, p) in zip(system.bodies, forged.planets) {
            #expect(b.id == p.id && b.spec.seed == p.seed && b.spec.fab.description == p.fab)
            #expect(b.spec.population == 0)
        }
        let doc = try PlanetSystemDocument.decode(PlanetSystemDocument(system: system).encoded())
        #expect(doc.system == system)
    }

    @Test func classifierIsStable() {
        let star = StarInput(id: "x", teffK: 5772, luminositySolar: 1, massSolar: 1)
        let a = PlanetForge.classify(radiusEarth: 11, massEarth: 318, equilibriumK: 110, orbitAU: 5.2, star: star, seed: 7)
        #expect(a.description == "TFA")
        #expect(PlanetForge.classify(radiusEarth: 1, massEarth: nil, equilibriumK: 255, orbitAU: 1, star: star, seed: 7)
                == PlanetForge.classify(radiusEarth: 1, massEarth: nil, equilibriumK: 255, orbitAU: 1, star: star, seed: 7))
    }

    // MARK: Golden fixtures

    static let stars: [RenderContractFixtures.Star] = [
        .init(id: "Sol", name: "Sol", teffK: 5772, radiusSolar: 1, luminositySolar: 1, massSolar: 1, spectralClass: "G2V"),
        .init(id: "trappist-1", name: "TRAPPIST-1", teffK: 2566, radiusSolar: 0.1192, luminositySolar: 5.5e-4,
              massSolar: 0.0898, spectralClass: "M8V"),
        .init(id: "proxima-centauri", name: "Proxima Centauri", teffK: 3042, radiusSolar: 0.1542, luminositySolar: 0.00155,
              massSolar: 0.122, spectralClass: "M5.5Ve"),
        .init(id: "gaia-dr3-4472832130942575872", name: "Barnard's Star", teffK: 3195, radiusSolar: 0.187,
              luminositySolar: 0.0035, massSolar: 0.162, spectralClass: "M4V"),
        .init(id: "hip-8102", name: "Tau Ceti", teffK: 5344, radiusSolar: 0.793, luminositySolar: 0.52, massSolar: 0.78,
              spectralClass: "G8V")
    ]

    static func input(_ s: RenderContractFixtures.Star) -> StarInput {
        StarInput(id: s.id, teffK: s.teffK, luminositySolar: s.luminositySolar, massSolar: s.massSolar, spectralClass: s.spectralClass)
    }

    /// The reference cases: all of Sol, curated exoplanets, and forged planets.
    static func makeFixtures() -> RenderContractFixtures {
        var bodies: [RenderContractFixtures.BodyCase] = []
        let sol = stars[0]
        for b in PlanetSystem.sol.bodies {
            let facts = BodyFacts(id: b.id, name: b.spec.name, fab: b.spec.fab, orbitAU: b.orbitAU,
                                  phase: b.phase, inclinationDeg: b.inclinationDeg)
            bodies.append(.init(star: sol, facts: facts, expected: .init(RenderContract.spec(facts, in: RenderContractFixtures.system(for: sol)))))
        }
        let curated: [(Int, BodyFacts)] = [
            (1, BodyFacts(id: "e", name: "TRAPPIST-1 e", fab: FABCode("FAC")!, orbitAU: 0.02925, radiusKm: 5_869, axialTiltDeg: 0)),
            (1, BodyFacts(id: "h", name: "TRAPPIST-1 h", fab: FABCode("DCA")!, orbitAU: 0.0619, radiusKm: 4_884)),
            (2, BodyFacts(id: "b", name: "Proxima Centauri b", fab: FABCode("EBA")!, orbitAU: 0.0485, radiusKm: 7_200,
                          axialTiltDeg: 30, rings: BodyFacts.Rings.none))
        ]
        for (i, f) in curated {
            bodies.append(.init(star: stars[i], facts: f, expected: .init(RenderContract.spec(f, in: RenderContractFixtures.system(for: stars[i])))))
        }
        var forged: [RenderContractFixtures.ForgeCase] = []
        for star in stars.dropFirst(2) {
            let system = PlanetSystem(forging: input(star), name: star.name, radiusSolar: star.radiusSolar)
            let f = PlanetForge.forge(input(star))
            forged.append(.init(star: star, planets: f.planets.map { .init(id: $0.id, fab: $0.fab, seed: $0.seed, orbitAU: $0.orbitAU) }))
            for (b, p) in zip(system.bodies, f.planets).prefix(3) {
                let facts = p.facts(name: "\(b.spec.name) (forged)")
                bodies.append(.init(star: star, facts: facts, expected: .init(RenderContract.spec(facts, in: system))))
            }
        }
        return RenderContractFixtures(contractVersion: RenderContract.version, bodies: bodies, forged: forged)
    }

    /// `PLANETKIT_WRITE_FIXTURES=1 swift test --filter fixtures` regenerates the file
    /// (only when the contract version is bumped on purpose).
    @Test func fixturesMatchThisBuild() throws {
        if ProcessInfo.processInfo.environment["PLANETKIT_WRITE_FIXTURES"] != nil {
            let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().appendingPathComponent("Sources/PlanetCore/Fixtures/render-contract.json")
            let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            try enc.encode(Self.makeFixtures()).write(to: url)
            return
        }
        let fixtures = try RenderContractFixtures.bundled
        #expect(fixtures.contractVersion == RenderContract.version)
        #expect(fixtures.bodies.count >= 12)
        #expect(RenderContractFixtures.check(fixtures) == [])
        for c in fixtures.forged {
            let got = PlanetForge.forge(Self.input(c.star)).planets.map { RenderContractFixtures.ForgedBody(id: $0.id, fab: $0.fab, seed: $0.seed, orbitAU: $0.orbitAU) }
            #expect(got == c.planets, "\(c.star.name)")
        }
    }
}
