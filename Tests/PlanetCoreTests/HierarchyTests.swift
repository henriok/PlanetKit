import Foundation
import Testing
import simd
@testable import PlanetCore

/// #26: moons, binary pairs, validation and files.
@Suite struct HierarchyTests {
    static let spec = PlanetSpec.preset(FABCode("FAC")!)

    /// Earth (with mass) and a Moon orbiting it, plus a flat Mars.
    static var earthMoon: PlanetSystem {
        var earth = SystemBody(id: "earth", spec: spec, orbitAU: 1)
        earth.massKg = Units.earthMassKg
        var moon = SystemBody(id: "moon", spec: spec, orbitAU: 0, inclinationDeg: 5.1)
        moon.parentId = "earth"; moon.orbitKm = 384_400; moon.massKg = 7.342e22
        return PlanetSystem(name: "Test", starId: "Sol", bodies: [earth, moon, SystemBody(id: "mars", spec: spec, orbitAU: 1.524)])
    }

    /// A pair (masses 8:1, like Pluto–Charon) around a barycentre at 40 AU, plus a circumbinary moon.
    static func pair(e: Double = 0) -> PlanetSystem {
        var a = SystemBody(id: "a", spec: spec, orbitAU: 0); a.parentId = "ab"; a.component = .primary; a.massKg = 8e21
        var b = SystemBody(id: "b", spec: spec, orbitAU: 0); b.parentId = "ab"; b.component = .secondary; b.massKg = 1e21
        var m = SystemBody(id: "m", spec: spec, orbitAU: 0); m.parentId = "ab"; m.orbitKm = 60_000
        var s = PlanetSystem(name: "Pair", starId: "x", bodies: [a, b, m])
        s.barycentres = [Barycentre(id: "ab", name: "A–B", orbitAU: 40, eccentricity: 0.25,
                                    pairOrbit: PairOrbit(separationKm: 19_600, inclinationDeg: 30, eccentricity: e))]
        return s
    }

    @Test func flatSystemsAreValidAndUnchanged() throws {
        let sol = PlanetSystem.sol
        try sol.validateHierarchy()
        #expect(!sol.isHierarchical)
        for b in sol.bodies {
            let p = try sol.positionAU(ofId: b.id, years: 3.7)
            #expect(simd_distance(p, Orbit.positionAU(of: b, in: sol, years: 3.7)) < 1e-12)
        }
        // Flat files stay version 1 and keep their exact JSON keys.
        let doc = PlanetSystemDocument(system: sol)
        #expect(doc.version == 1)
        let json = String(decoding: try doc.encoded(), as: UTF8.self)
        for key in ["parentId", "barycentres", "orbitKm", "massKg", "component"] { #expect(!json.contains(key)) }
    }

    @Test func moonOrbitsItsPlanet() throws {
        let s = Self.earthMoon
        try s.validateHierarchy()
        #expect(s.isHierarchical)
        for t in [0.0, 0.01, 0.37] {
            let d = try s.localPositionKm(ofId: "moon", relativeTo: "earth", years: t)
            #expect(abs(simd_length(d) - 384_400) < 1)
        }
        let (p, testParticle) = try s.orbitPeriodYears(ofId: "moon")
        #expect(abs(p * 365.25 - 27.3) < 0.2 && !testParticle)
        // Insolation and star size use Earth's distance, not 384 400 km.
        let moon = s.bodies[1]
        #expect(abs(s.insolation(of: moon) - 1) < 1e-12 && s.heliocentricAU(of: moon) == 1)
    }

    @Test func moonWithoutMassIsATestParticle() throws {
        var s = Self.earthMoon
        s.bodies[1].massKg = nil
        try s.validateHierarchy()
        let (p, testParticle) = try s.orbitPeriodYears(ofId: "moon")
        #expect(testParticle && abs(p * 365.25 - 27.4) < 0.3)
    }

    @Test(arguments: [0.0, 0.3])
    func pairKeepsItsBarycentre(e: Double) throws {
        let s = Self.pair(e: e)
        try s.validateHierarchy()
        let (pa, _) = try s.orbitPeriodYears(ofId: "a"), (pb, _) = try s.orbitPeriodYears(ofId: "b")
        #expect(pa == pb)
        for t in stride(from: 0.0, through: 0.05, by: 0.0037) {
            let a = try s.positionAU(ofId: "a", years: t), b = try s.positionAU(ofId: "b", years: t)
            let c = try s.positionAU(ofId: "ab", years: t)
            let centre = (a * 8 + b * 1) / 9
            #expect(simd_distance(centre, c) * Units.kmPerAU < 1e-3)
            let sep = simd_distance(a, b) * Units.kmPerAU
            #expect(sep >= 19_600 * (1 - e) - 1 && sep <= 19_600 * (1 + e) + 1)
            // Barycentre outside the primary (radius 1188 km for Pluto).
            #expect(simd_distance(a, c) * Units.kmPerAU > 1188 * (1 - e) || e > 0)
        }
    }

    @Test func circumbinaryMoonUsesPairMass() throws {
        let s = Self.pair()
        let (p, testParticle) = try s.orbitPeriodYears(ofId: "m")
        #expect(testParticle)
        #expect(abs(p - PlanetSystem.kepler(km: 60_000, massKg: 9e21)) < 1e-12)
        #expect(try s.enclosedMassKg(of: "ab") == 9e21)
        #expect(s.children(of: "ab") == ["a", "b", "m"] && s.parent(of: "m") == "ab")
    }

    /// Nested orbits run prograde (+x → −z seen from +y).
    @Test func nestedMotionIsPrograde() throws {
        let s = Self.earthMoon
        let d0 = try s.localPositionKm(ofId: "moon", relativeTo: "earth", years: 0)
        let d1 = try s.localPositionKm(ofId: "moon", relativeTo: "earth", years: 0.002)
        #expect(simd_cross(d0, d1).y > 0)
    }

    @Test func rejectsBrokenHierarchies() {
        func code(_ s: PlanetSystem) -> String? {
            do { try s.validateHierarchy(); return nil } catch let e as HierarchyError { return e.code } catch { return "?" }
        }
        var s = Self.earthMoon; s.bodies[1].parentId = "venus"
        #expect(code(s) == "missingParent.moon")
        s = Self.earthMoon; s.bodies[0].massKg = nil
        #expect(code(s) == "missingMass.earth")
        s = Self.earthMoon; s.bodies[1].orbitAU = 1
        #expect(code(s) == "orbitDistance.moon")
        s = Self.earthMoon; s.bodies[2].id = "earth"
        #expect(code(s) == "duplicateId.earth")
        s = Self.earthMoon; s.bodies[0].parentId = "moon"
        #expect(code(s) == "cycle.earth")
        s = Self.pair(); s.bodies[1].component = .primary
        #expect(code(s) == "pairComponents.ab")
        s = Self.pair(); s.bodies[0].massKg = -1
        #expect(code(s) == "invalidMass.a")
        s = Self.pair(); s.bodies[0].orbitKm = 5
        #expect(code(s) == "componentHasDistance.a")
    }

    @Test func hierarchyFilesRoundTrip() throws {
        let s = Self.pair()
        let doc = PlanetSystemDocument(system: s)
        #expect(doc.version == 2)
        let back = try PlanetSystemDocument.decode(doc.encoded())
        #expect(back.system == s && back.version == 2)
        // Seeds do not depend on the parent: the derivation only sees star id and body id.
        #expect(PlanetSeed.derive(starId: "x", bodyId: "b") == PlanetSeed.fnv1a("x/b"))
        // Broken hierarchies fail with a clear error.
        var bad = s; bad.bodies[2].parentId = "nowhere"
        let json = try PlanetSystemDocument(system: bad).encoded()
        #expect(throws: PlanetDocument.LoadError.self) { try PlanetSystemDocument.decode(json) }
        // Future versions are rejected.
        let future = String(decoding: try doc.encoded(), as: UTF8.self).replacingOccurrences(of: "\"version\" : 2", with: "\"version\" : 9")
        #expect(throws: PlanetDocument.LoadError.unsupportedVersion(9)) { try PlanetSystemDocument.decode(Data(future.utf8)) }
    }

    /// Published values: barycentre ~2 110 km from Pluto's centre (outside its
    /// 1 188 km radius), pair period 6.387 d, Hydra ~38.2 d, Styx ~20.2 d.
    @Test func plutoCharonMatchesPublishedValues() throws {
        let s = PlanetSystem.plutoCharon
        try s.validateHierarchy()
        let off = try s.localPositionKm(ofId: "pluto", relativeTo: "pluto-charon", years: 0)
        #expect(abs(simd_length(off) - 2_110) < 30 && simd_length(off) > 1188.3)
        #expect(abs(try s.orbitPeriodYears(ofId: "charon").years * 365.25 - 6.387) < 0.01)
        #expect(abs(try s.orbitPeriodYears(ofId: "hydra").years * 365.25 - 38.2) < 0.4)
        // Kepler around the total mass gives ~20.5 d; the observed 20.16 d is
        // ~2 % shorter because a close circumbinary orbit feels the pair's
        // quadrupole. Two-body Kepler is the documented approximation.
        #expect(abs(try s.orbitPeriodYears(ofId: "styx").years * 365.25 - 20.2) < 0.5)
        // Retrograde relative to the ecliptic.
        let a = try s.localPositionKm(ofId: "charon", relativeTo: "pluto", years: 0)
        let b = try s.localPositionKm(ofId: "charon", relativeTo: "pluto", years: 0.001)
        #expect(simd_cross(a, b).y < 0)
        // Everyone sees the Sun from ~39.5 AU.
        #expect(s.bodies.allSatisfy { s.heliocentricAU(of: $0) == 39.482 })
        // Display: the moons clear Pluto and Charon on screen.
        for t in [0.0, 0.003, 0.01] {
            let p = SystemLayout.displayPosition(ofId: "pluto", in: s, years: t)
            let c = SystemLayout.displayPosition(ofId: "charon", in: s, years: t)
            let rp = SystemLayout.displayRadius(ofId: "pluto", in: s), rc = SystemLayout.displayRadius(ofId: "charon", in: s)
            #expect(simd_distance(p, c) > rp + rc)
            let h = SystemLayout.displayPosition(ofId: "hydra", in: s, years: t)
            #expect(simd_distance(h, SystemLayout.displayPosition(ofId: "pluto-charon", in: s, years: t)) > simd_distance(p, c))
        }
    }

    /// #36: display radii follow the hierarchy: Pluto > Charon > the small
    /// moons, with meaningful ratios and no sphere overlap at any time.
    @Test func plutoCharonDisplayRadiiKeepSizeOrderAndClearance() throws {
        let s = PlanetSystem.plutoCharon
        func r(_ id: String) -> Double { SystemLayout.displayRadius(ofId: id, in: s) }
        #expect(r("pluto") > r("charon"))
        // Pair ratio keeps the square-root law: sqrt(606 / 1188.3) ≈ 0.71.
        #expect(abs(r("charon") / r("pluto") - (606 / 1188.3).squareRoot()) < 1e-9)
        for m in ["styx", "nix", "kerberos", "hydra"] { #expect(r(m) < r("charon") * 0.3, "\(m)") }
        #expect(r("nix") > r("styx") && r("styx") > r("kerberos") && r("hydra") == r("nix"))
        // Physical radii are untouched.
        #expect(s.bodies.map(\.spec.radiusKm) == [1188.3, 606, 8, 19, 6, 19])
        let ids = s.bodies.map(\.id)
        for k in 0...60 {
            let t = Double(k) * 0.002
            for (a, ia) in ids.enumerated() {
                for ib in ids[(a + 1)...] {
                    let d = simd_distance(SystemLayout.displayPosition(ofId: ia, in: s, years: t),
                                          SystemLayout.displayPosition(ofId: ib, in: s, years: t))
                    #expect(d > r(ia) + r(ib), "\(ia)–\(ib) overlap at t \(t)")
                }
            }
        }
        // Flat systems are unchanged.
        let sol = PlanetSystem.sol
        for b in sol.bodies { #expect(SystemLayout.displayRadius(ofId: b.id, in: sol) == SystemLayout.planetRadius(km: b.spec.radiusKm)) }
    }

    /// #37: the four small moons are airless, cratered ice/rock bodies.
    @Test func plutoCharonSmallMoonsAreAirlessIceRock() {
        let s = PlanetSystem.plutoCharon
        for b in s.bodies where ["styx", "nix", "kerberos", "hydra"].contains(b.id) {
            let p = b.spec
            #expect(p.waterCoverage == 0 && p.vegetation == 0 && p.cloudCoverage == 0, "\(b.id)")
            #expect(p.atmosphereDensity == 0 && p.population == 0 && p.plateCount == 0 && p.aurora == 0, "\(b.id)")
            #expect(p.craterDensity >= 0.8 && p.mountainHeightKm < 4, "\(b.id)")
        }
        // Identities, seeds and orbits preserved.
        #expect(s.bodies.map(\.id) == ["pluto", "charon", "styx", "nix", "kerberos", "hydra"])
        #expect(s.bodies.compactMap(\.orbitKm) == [42_656, 48_694, 57_783, 64_738])
        #expect(s.bodies[3].spec.seed == PlanetSeed.derive(starId: PlanetSystem.solStarId, bodyId: "nix"))
    }

    /// `docs/examples/pluto-charon.planetsystem` is `PlanetSystem.plutoCharon`.
    @Test func plutoCharonSampleIsCurrent() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../docs/examples/pluto-charon.planetsystem").standardized
        let expected = try PlanetSystemDocument(system: .plutoCharon).encoded()
        if ProcessInfo.processInfo.environment["UPDATE_SAMPLES"] == "1" { try expected.write(to: url) }
        let doc = try PlanetSystemDocument.decode(Data(contentsOf: url))
        #expect(doc.system == .plutoCharon && doc.version == 2)
    }

    @Test func version1FilesLoadAsFlat() throws {
        let v1 = #"{"format":"planetgen.system","version":1,"system":{"name":"Old","bodies":[{"spec":"#
            + String(decoding: try JSONEncoder().encode(Self.spec), as: UTF8.self) + #","orbitAU":2}]}}"#
        let doc = try PlanetSystemDocument.decode(Data(v1.utf8))
        #expect(doc.version == 1 && !doc.system.isHierarchical && doc.system.bodies[0].orbitAU == 2)
    }

    // MARK: Black holes (#39)

    @Test func blackHoleSystemRoundTripsAsVersion3() throws {
        let doc = PlanetSystemDocument(system: .gaiaBH1)
        #expect(doc.version == 3)
        let back = try PlanetSystemDocument.decode(doc.encoded())
        #expect(back.system == .gaiaBH1 && back.version == 3)
        #expect(back.system.blackHole?.companion?.massSolar == 0.93)
    }

    /// Systems without a black hole write no `blackHole` key and keep their version.
    @Test func systemsWithoutBlackHoleAreUnchanged() throws {
        let doc = PlanetSystemDocument(system: .sol)
        #expect(doc.version == 1)
        #expect(!String(decoding: try doc.encoded(), as: UTF8.self).contains("blackHole"))
        #expect(PlanetSystemDocument(system: .plutoCharon).version == 2)
    }

    /// A black hole in a file that claims an older version is rejected.
    @Test func blackHoleInOlderVersionIsRejected() throws {
        var json = String(decoding: try PlanetSystemDocument(system: .gaiaBH1).encoded(), as: UTF8.self)
        json = json.replacingOccurrences(of: #""version" : 3"#, with: #""version" : 2"#)
        #expect(throws: PlanetDocument.LoadError.self) { try PlanetSystemDocument.decode(Data(json.utf8)) }
    }

    /// Missing black hole fields take defaults, so a minimal entry loads.
    @Test func minimalBlackHoleEntryLoads() throws {
        let json = #"{"format":"planetgen.system","version":3,"system":{"name":"BH","bodies":[],"blackHole":{"massSolar":7}}}"#
        let bh = try #require(try PlanetSystemDocument.decode(Data(json.utf8)).system.blackHole)
        #expect(bh.massSolar == 7 && bh.showAccretionDisk && bh.diskInnerRs == 3 && bh.companion == nil)
    }

    /// `docs/examples/gaia-bh1.planetsystem` is `PlanetSystem.gaiaBH1`.
    @Test func gaiaBH1SampleIsCurrent() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../docs/examples/gaia-bh1.planetsystem").standardized
        let expected = try PlanetSystemDocument(system: .gaiaBH1).encoded()
        if ProcessInfo.processInfo.environment["UPDATE_SAMPLES"] == "1" { try expected.write(to: url) }
        let doc = try PlanetSystemDocument.decode(Data(contentsOf: url))
        #expect(doc.system == .gaiaBH1 && doc.version == 3)
    }
}
