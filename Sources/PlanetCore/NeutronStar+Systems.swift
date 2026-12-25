import Foundation

public extension PlanetSystem {
    /// True when the centre is a neutron star or pulsar (#75).
    var hasNeutronStar: Bool { neutronStar != nil }

    /// A system around `ns` without planets. The star fields describe the
    /// neutron star: mass for orbits, radius in R☉, and a dim luminosity (its
    /// thermal glow, so the habitable zone sits very close in or vanishes).
    static func neutronStar(_ ns: NeutronStarSystem, name: String, starId: String? = nil,
                            bodies: [SystemBody] = []) -> PlanetSystem {
        // L = 4πR²σT⁴ relative to the Sun (R☉ = 695 700 km, T☉ = 5772 K).
        let r = ns.radiusKm / 695_700
        let lum = r * r * pow(ns.surfaceTemperatureK / 5772, 4)
        var s = PlanetSystem(name: name, starId: starId ?? name, starTemperatureK: Float(ns.surfaceTemperatureK),
                             starRadiusSolar: r, starLuminositySolar: lum, starMassSolar: ns.massSolar,
                             spectralClass: ns.kind == .magnetar ? "magnetar" : "pulsar", bodies: bodies)
        s.neutronStar = ns
        return s
    }

    /// Vela pulsar, alone (#75).
    static var velaPulsar: PlanetSystem { neutronStar(.vela, name: "Vela Pulsar", starId: "PSR B0833-45") }

    /// Magnetar SGR 1806−20, alone.
    static var magnetarSGR1806: PlanetSystem { neutronStar(.magnetar, name: "SGR 1806−20", starId: "SGR 1806-20") }

    /// Millisecond pulsar with a white-dwarf companion (PSR J0437−4715 class).
    static var millisecondBinary: PlanetSystem {
        neutronStar(.millisecondBinary, name: "PSR J0437−4715", starId: "PSR J0437-4715")
    }

    /// PSR B1257+12 (Wolszczan & Frail 1992) and its three planets: Draugr
    /// (A, 0.02 M⊕), Poltergeist (B, 4.3 M⊕) and Phobetor (C, 3.9 M⊕), on
    /// near-circular orbits. Bathed in the pulsar wind and X-rays, so all
    /// airless, barren rock (FAB D/I with no atmosphere or biology).
    static var psrB1257: PlanetSystem {
        let starId = "PSR B1257+12"
        func planet(_ name: String, _ code: String, km: Double, au: Double, phaseDeg: Double, incDeg: Double,
                    e: Double, massEarth: Double) -> SystemBody {
            var sp = PlanetSpec.preset(FABCode(code)!, seed: PlanetSeed.derive(starId: starId, bodyId: SystemBody.slug(name)),
                                       civilisation: false)
            sp.name = name; sp.radiusKm = km
            sp.waterCoverage = 0; sp.vegetation = 0; sp.cloudCoverage = 0; sp.atmosphereDensity = 0
            sp.population = 0; sp.iceCoverage = 0; sp.haze = 0
            var b = SystemBody(spec: sp, orbitAU: au, phase: phaseDeg * .pi / 180, inclinationDeg: incDeg, eccentricity: e)
            b.massKg = massEarth * 5.972e24
            return b
        }
        return neutronStar(.b1257, name: "PSR B1257+12", starId: starId, bodies: [
            planet("Draugr", "DAA", km: 1700, au: 0.19, phaseDeg: 20, incDeg: 50, e: 0, massEarth: 0.02),
            planet("Poltergeist", "IAA", km: 9800, au: 0.36, phaseDeg: 140, incDeg: 53, e: 0.0186, massEarth: 4.3),
            planet("Phobetor", "IAA", km: 9500, au: 0.46, phaseDeg: 270, incDeg: 47, e: 0.0252, massEarth: 3.9),
        ])
    }
}
