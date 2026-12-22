import Foundation
import simd
import Testing
@testable import PlanetCore

/// Moons stay inside their planet's share of the display (moon orbits must
/// not cross neighbouring planets' orbits; the Moon used to pass Venus and Mars).
struct MoonReachTests {
    static func solWithMoons() -> PlanetSystem {
        var s = PlanetSystem.sol
        let masses = ["earth": 5.97e24, "jupiter": 1.898e27, "saturn": 5.68e26]
        for (id, m) in masses { if let i = s.bodies.firstIndex(where: { $0.id == id }) { s.bodies[i].massKg = m } }
        func moon(_ name: String, _ host: String, km: Double, a: Double) -> SystemBody {
            var b = SystemBody(spec: Catalogue.entry(named: name)?.spec() ?? PlanetSpec.preset(FABCode("ACA")!), orbitAU: 0)
            b.spec.name = name; b.spec.radiusKm = km; b.id = SystemBody.slug(name)
            b.parentId = host; b.orbitKm = a
            return b
        }
        s.bodies += [moon("Moon", "earth", km: 1737, a: 384_400),
                     moon("Io", "jupiter", km: 1822, a: 421_800), moon("Europa", "jupiter", km: 1561, a: 671_100),
                     moon("Ganymede", "jupiter", km: 2631, a: 1_070_400), moon("Callisto", "jupiter", km: 2410, a: 1_882_700),
                     moon("Titan", "saturn", km: 2575, a: 1_221_900)]
        return s
    }

    @Test func moonsStayBetweenNeighbouringOrbits() throws {
        let s = Self.solWithMoons()
        try s.validateHierarchy()
        let radii = s.bodies.filter { $0.parentId == nil }.map { SystemLayout.orbitRadius(au: $0.orbitAU) }.sorted()
        for m in s.bodies where m.parentId != nil {
            let host = s.bodies.first { $0.id == m.parentId }!
            let r = SystemLayout.orbitRadius(au: host.orbitAU)
            let i = radii.firstIndex(of: r)!
            let inner = i > 0 ? radii[i - 1] : 0, outer = i + 1 < radii.count ? radii[i + 1] : .infinity
            for k in 0..<24 {
                let t = Double(k) / 24 * ((try? s.orbitPeriodYears(ofId: m.id).years) ?? 1)
                let p = SystemLayout.displayPosition(ofId: m.id, in: s, years: t)
                let d = simd_length(SIMD2(p.x, p.z))
                #expect(d > inner + (r - inner) * 0.3 && d < r + (outer - r) * 0.7, "\(m.id) at \(d), host \(r)")
            }
            // Still clear of the host's sphere (and rings).
            let off = simd_length(SystemLayout.localOffset(ofId: m.id, in: s, years: 0))
            let hostR = SystemLayout.displayRadius(ofId: host.id, in: s)
            let rings = host.spec.hasRings ? Double(host.spec.ringOuterRadii) : 1
            #expect(off > hostR * rings * 1.1, "\(m.id) inside \(host.id)")
        }
        // Moon order is kept.
        let g = ["io", "europa", "ganymede", "callisto"].map { simd_length(SystemLayout.localOffset(ofId: $0, in: s, years: 0)) }
        #expect(g == g.sorted())
    }
}
