import Foundation
import PlanetCore

/// Builds a deterministic planetary system for any star (moved from Galaxy
/// Simulator's SystemForge, output unchanged). The same star id and generator
/// version give the same system on every machine.
public enum PlanetForge {
    /// Forges the planetary system for `star`; deterministic for the same star id and `version`.
    public static func forge(_ star: StarInput, version: UInt64 = planetForgeVersion) -> ForgedSystem {
        let seed = systemSeed(starId: star.id, version: version)
        var rng = SplitMix64(seed)
        var planets: [ForgedPlanet] = []
        if rng.chance(Formation.hostProbability(star)) {
            let snow = Formation.snowLineAU(luminositySolar: star.luminositySolar)
            let slots = Formation.orbits(star, rng: &rng)
            // A shared plane with small scatter; compact systems are flatter.
            for (i, slot) in slots.enumerated() {
                var p = rng.child(i)
                let size = Formation.size(au: slot.au, giant: slot.giant, star: star, rng: &p)
                let teq = Formation.equilibriumK(luminositySolar: star.luminositySolar, orbitAU: slot.au)
                let f = Classify.physical(radius: size.radius, mass: size.mass, teq: teq, beyondSnow: slot.au > snow, rng: &p)
                let a = Classify.atmosphere(physical: f, radius: size.radius, teq: teq, starTeff: star.teffK, orbitAU: slot.au, rng: &p)
                let b = Classify.biology(physical: f, atmosphere: a, teq: teq, rng: &p)
                let code = Classify.repaired(String([f, a, b]))
                let periodDays = 365.25 * sqrt(pow(slot.au, 3) / max(star.massSolar, 0.05))
                planets.append(ForgedPlanet(
                    index: i, fab: code, seed: p.nextUInt64(), orbitAU: slot.au,
                    radiusEarth: size.radius, massEarth: size.mass, equilibriumK: teq,
                    periodDays: periodDays, inclinationDeg: abs(p.normal(0, 1.5)),
                    phase: p.range(0, 2 * .pi)))
            }
        }
        return ForgedSystem(starId: star.id, seed: seed, version: version, planets: planets)
    }

    /// FAB code for a real exoplanet from its radius (R⊕), mass (M⊕, estimated
    /// from the radius when unknown), equilibrium temperature and orbit.
    /// The random draws only pick among the classes those values allow; pass
    /// a stable seed (for example `PlanetSeed.derive`) so the code is fixed.
    public static func classify(radiusEarth radius: Double, massEarth mass: Double?, equilibriumK teq: Double,
                                orbitAU: Double, star: StarInput, seed: UInt64) -> FABCode {
        var rng = SplitMix64(seed)
        let m = mass ?? (radius < 1.6 ? pow(radius, 3.7) : radius < 6 ? 2.7 * pow(radius, 1.3) : 150)
        let beyondSnow = orbitAU > Formation.snowLineAU(luminositySolar: star.luminositySolar)
        let f = Classify.physical(radius: radius, mass: m, teq: teq, beyondSnow: beyondSnow, rng: &rng)
        let a = Classify.atmosphere(physical: f, radius: radius, teq: teq, starTeff: star.teffK, orbitAU: orbitAU, rng: &rng)
        let b = Classify.biology(physical: f, atmosphere: a, teq: teq, rng: &rng)
        return FABCode(Classify.repaired(String([f, a, b])))!
    }
}

public extension ForgedPlanet {
    /// Stable body id within the forged system ("f0", "f1", ...).
    var id: String { "f\(index)" }

    /// Axial tilt in degrees: the first draw from the planet's seed, 0–30° for
    /// giants and 0–35° otherwise (as Galaxy Simulator's forged planets).
    var axialTiltDeg: Double {
        var rng = SplitMix64(seed)
        return rng.range(0, "QRSTUVW".contains(fab.first ?? "A") ? 30 : 35)
    }

    /// Render-contract facts for this planet. Rings follow the FAB look
    /// unless the host passes its own.
    func facts(name: String, axialTiltDeg tilt: Double? = nil, rings: BodyFacts.Rings? = nil) -> BodyFacts {
        BodyFacts(id: id, name: name, fab: FABCode(fab)!, orbitAU: orbitAU, radiusKm: radiusEarth * 6371,
                  axialTiltDeg: tilt ?? axialTiltDeg, rings: rings, seed: seed, civilisation: false,
                  phase: phase, inclinationDeg: inclinationDeg)
    }
}

public extension PlanetSystem {
    /// The forged system for a star as a renderable `PlanetSystem`.
    /// Planets are named "<name> b", "<name> c", ... in orbit order.
    init(forging star: StarInput, name: String, radiusSolar: Double? = nil, version: UInt64 = planetForgeVersion) {
        let forged = PlanetForge.forge(star, version: version)
        let facts = forged.planets.map { p in
            p.facts(name: "\(name) \(String(UnicodeScalar(UInt8(98 + min(p.index, 24)))))")
        }
        self.init(name: name, starId: star.id, starTemperatureK: Float(star.teffK),
                  starRadiusSolar: radiusSolar ?? star.radiusSolar, starLuminositySolar: star.luminositySolar,
                  starMassSolar: star.massSolar, spectralClass: star.spectralClass, facts: facts)
    }
}
