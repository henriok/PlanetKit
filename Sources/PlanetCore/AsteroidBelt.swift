import Foundation
import simd

/// Asteroid belt, Kuiper belt or debris disk around the star (#46).
/// Distances are physical (AU); the renderer compresses them like orbits.
public struct AsteroidBelt: Codable, Sendable, Equatable, Identifiable {
    /// New cases may be added in minor releases; switch with `@unknown default`
    /// or show `displayName`.
    public enum Composition: String, Codable, Sendable, CaseIterable {
        /// Silicate / carbonaceous rock (main belt): grey-brown, dark.
        case rocky
        /// Water and volatile ices (Kuiper belt): reddish to neutral, brighter.
        case icy
        /// Fine dust of a young debris disk: scatters starlight, reddish glow.
        case dusty
    }

    public var id: String
    /// Display name ("Main belt", "Kuiper belt").
    public var name: String
    /// Inner edge, AU.
    public var innerAU: Double
    /// Outer edge, AU.
    public var outerAU: Double
    /// What the bodies are made of; sets colour and brightness.
    public var composition: Composition
    /// Spread of orbital inclinations (degrees, 1σ). Main belt ≈ 8°, Kuiper ≈ 10°.
    public var inclinationSpreadDeg: Double
    /// Spread of eccentricities (1σ). Main belt ≈ 0.12.
    public var eccentricitySpread: Double
    /// Total mass in Earth masses (display brightness of the dust band).
    public var massEarth: Double
    /// Number of bodies drawn (display density, not physical: real belts are
    /// almost empty at any visible scale).
    public var displayCount: Int
    /// Mean-motion resonances with a giant planet, as gaps (Kirkwood gaps):
    /// the period ratios p:q of the bodies to `resonantBodyId`.
    public var resonantBodyId: String?
    /// Resonance gaps cleared by `resonantBodyId`.
    public var gaps: [Resonance]

    /// A mean-motion resonance p:q that clears a gap.
    public struct Resonance: Codable, Sendable, Equatable {
        /// Asteroid orbits per `q` orbits of the planet, e.g. 3:1 → p 3, q 1.
        public var p: Int
        /// Planet orbits per `p` asteroid orbits.
        public var q: Int
        /// Gap width as a fraction of the gap radius.
        public var width: Double
        /// The resonance p:q with a gap `width` wide (fraction of the gap radius).
        public init(_ p: Int, _ q: Int, width: Double = 0.02) { self.p = p; self.q = q; self.width = width }
    }

    /// A belt between `innerAU` and `outerAU`; the defaults suit a main-belt-like rocky belt.
    public init(id: String, name: String, innerAU: Double, outerAU: Double, composition: Composition = .rocky,
                inclinationSpreadDeg: Double = 8, eccentricitySpread: Double = 0.1, massEarth: Double = 0.0004,
                displayCount: Int = 6000, resonantBodyId: String? = nil, gaps: [Resonance] = []) {
        self.id = id; self.name = name
        self.innerAU = max(innerAU, 0.01)
        self.outerAU = max(outerAU, self.innerAU * 1.01)
        self.composition = composition
        self.inclinationSpreadDeg = max(inclinationSpreadDeg, 0)
        self.eccentricitySpread = min(max(eccentricitySpread, 0), 0.5)
        self.massEarth = max(massEarth, 0)
        self.displayCount = min(max(displayCount, 0), 50_000)
        self.resonantBodyId = resonantBodyId
        self.gaps = gaps
    }

    enum CodingKeys: String, CodingKey {
        case id, name, innerAU, outerAU, composition, inclinationSpreadDeg, eccentricitySpread, massEarth
        case displayCount, resonantBodyId, gaps
    }

    /// Only id and the two radii are required.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let id = try c.decode(String.self, forKey: .id)
        self.init(id: id, name: try c.decodeIfPresent(String.self, forKey: .name) ?? id,
                  innerAU: try c.decode(Double.self, forKey: .innerAU),
                  outerAU: try c.decode(Double.self, forKey: .outerAU),
                  composition: try c.decodeIfPresent(Composition.self, forKey: .composition) ?? .rocky,
                  inclinationSpreadDeg: try c.decodeIfPresent(Double.self, forKey: .inclinationSpreadDeg) ?? 8,
                  eccentricitySpread: try c.decodeIfPresent(Double.self, forKey: .eccentricitySpread) ?? 0.1,
                  massEarth: try c.decodeIfPresent(Double.self, forKey: .massEarth) ?? 0.0004,
                  displayCount: try c.decodeIfPresent(Int.self, forKey: .displayCount) ?? 6000,
                  resonantBodyId: try c.decodeIfPresent(String.self, forKey: .resonantBodyId),
                  gaps: try c.decodeIfPresent([Resonance].self, forKey: .gaps) ?? [])
    }

    /// Semi-major axis (AU) of the p:q resonance with a planet at `planetAU`
    /// (Kepler III: a = a_planet · (q/p)^(2/3)).
    public static func resonanceAU(planetAU: Double, p: Int, q: Int) -> Double {
        planetAU * pow(Double(q) / Double(max(p, 1)), 2.0 / 3.0)
    }

    /// The main asteroid belt, with the Kirkwood gaps at Jupiter's 4:1, 3:1,
    /// 5:2, 7:3 and 2:1 resonances (2.06, 2.5, 2.82, 2.95, 3.27 AU).
    public static let mainBelt = AsteroidBelt(
        id: "main-belt", name: "Main belt", innerAU: 2.1, outerAU: 3.3, composition: .rocky,
        inclinationSpreadDeg: 8, eccentricitySpread: 0.12, massEarth: 0.0004, displayCount: 9000,
        resonantBodyId: "jupiter", gaps: [Resonance(4, 1), Resonance(3, 1, width: 0.025), Resonance(5, 2),
                                          Resonance(7, 3, width: 0.012), Resonance(2, 1, width: 0.03)])

    /// The classical Kuiper belt (30–50 AU), ending at the 2:1 resonance with
    /// Neptune (~47.8 AU, the "Kuiper cliff").
    public static let kuiperBelt = AsteroidBelt(
        id: "kuiper-belt", name: "Kuiper belt", innerAU: 30, outerAU: 50, composition: .icy,
        inclinationSpreadDeg: 10, eccentricitySpread: 0.08, massEarth: 0.02, displayCount: 12_000)

    /// ε Eridani's inner warm belt (~3 AU) and its cold outer ring at 62–76 AU
    /// (Greaves et al. 2014; Booth et al. 2017).
    public static let epsilonEridaniInner = AsteroidBelt(
        id: "eps-eri-inner", name: "Inner belt", innerAU: 2.5, outerAU: 3.5, composition: .rocky,
        inclinationSpreadDeg: 5, eccentricitySpread: 0.08, massEarth: 0.001, displayCount: 5000)
    /// ε Eridani's outer debris ring at 62–76 AU.
    public static let epsilonEridaniOuter = AsteroidBelt(
        id: "eps-eri-outer", name: "Outer ring", innerAU: 62, outerAU: 76, composition: .icy,
        inclinationSpreadDeg: 3, eccentricitySpread: 0.04, massEarth: 0.5, displayCount: 10_000)

    /// Vega's broad, smooth cold disk, ~80–200 AU (Su et al. 2005; Matrà et al. 2020).
    public static let vegaDisk = AsteroidBelt(
        id: "vega-disk", name: "Debris disk", innerAU: 80, outerAU: 200, composition: .dusty,
        inclinationSpreadDeg: 4, eccentricitySpread: 0.06, massEarth: 3, displayCount: 16_000)

    /// β Pictoris' young debris disk, main ring ~50–150 AU (Smith & Terrile
    /// 1984; Apai et al. 2015). Thick and dusty.
    public static let betaPictorisDisk = AsteroidBelt(
        id: "beta-pic-disk", name: "Debris disk", innerAU: 50, outerAU: 150, composition: .dusty,
        inclinationSpreadDeg: 6, eccentricitySpread: 0.08, massEarth: 4, displayCount: 16_000)

    /// A Fomalhaut-like debris ring: narrow, dusty, ~133–158 AU.
    public static let fomalhautRing = AsteroidBelt(
        id: "fomalhaut-ring", name: "Debris ring", innerAU: 133, outerAU: 158, composition: .dusty,
        inclinationSpreadDeg: 1.5, eccentricitySpread: 0.03, massEarth: 1.5, displayCount: 14_000)
}

/// Deterministic particle orbits for a belt (#46): Kepler elements in AU and
/// radians, sampled from the belt's spreads and kept out of its resonance gaps.
public enum BeltParticles {
    /// One belt body as Kepler elements: `a` in AU, angles in radians.
    public struct Particle: Sendable, Equatable {
        /// Semi-major axis (AU), eccentricity, inclination, ascending node, argument of periapsis and mean anomaly at time 0 (radians).
        public var a: Double, e: Double, inclination: Double, node: Double, periapsis: Double, meanAnomaly: Double
        /// Size factor 0…1 (power-law: most bodies small).
        public var size: Double
    }

    /// `belt.displayCount` particles, the same for the same belt, system and `seed`.
    public static func generate(_ belt: AsteroidBelt, in system: PlanetSystem, seed: UInt64 = 0) -> [Particle] {
        var rng = SplitMix(seed: seed ^ belt.id.utf8.reduce(1469598103934665603) { ($0 ^ UInt64($1)) &* 1099511628211 })
        let planetAU = belt.resonantBodyId.flatMap { id in system.bodies.first { $0.id == id }?.orbitAU }
        let gaps = planetAU.map { pa in belt.gaps.map { (AsteroidBelt.resonanceAU(planetAU: pa, p: $0.p, q: $0.q), $0.width) } } ?? []
        var out: [Particle] = []
        out.reserveCapacity(belt.displayCount)
        var tries = 0
        while out.count < belt.displayCount && tries < belt.displayCount * 20 {
            tries += 1
            // Uniform in a with a soft taper at both edges.
            let u = rng.next()
            let a = belt.innerAU + (belt.outerAU - belt.innerAU) * u
            let taper = min(1, min(u, 1 - u) * 8)
            if rng.next() > taper { continue }
            // Kirkwood gaps: empty within ±width of each resonance.
            if gaps.contains(where: { abs(a - $0.0) < $0.0 * $0.1 }) { continue }
            let e = min(abs(rng.gaussian()) * belt.eccentricitySpread, 0.6)
            let inc = abs(rng.gaussian()) * belt.inclinationSpreadDeg * .pi / 180
            let size = pow(rng.next(), 3.0)
            out.append(Particle(a: a, e: e, inclination: inc, node: rng.next() * 2 * .pi,
                                periapsis: rng.next() * 2 * .pi, meanAnomaly: rng.next() * 2 * .pi, size: size))
        }
        return out
    }

    struct SplitMix {
        var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func nextBits() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
        mutating func next() -> Double { Double(nextBits() >> 11) / Double(1 << 53) }
        mutating func gaussian() -> Double {
            let u1 = max(next(), 1e-12), u2 = next()
            return (-2 * log(u1)).squareRoot() * cos(2 * .pi * u2)
        }
    }
}

public extension PlanetSystem {
    /// Sol with the main belt (Kirkwood gaps from Jupiter) and the Kuiper belt.
    static var solWithBelts: PlanetSystem {
        var s = PlanetSystem.sol
        s.belts = [.mainBelt, .kuiperBelt]
        return s
    }

    /// Fomalhaut (A3V) and its narrow debris ring (Kalas et al. 2005; MacGregor
    /// et al. 2017). No confirmed planets.
    static var fomalhaut: PlanetSystem {
        var s = PlanetSystem(name: "Fomalhaut", starId: "Fomalhaut", starTemperatureK: 8590, starRadiusSolar: 1.84,
                             starLuminositySolar: 16.6, starMassSolar: 1.92, spectralClass: "A3V", bodies: [])
        s.belts = [.fomalhautRing]
        return s
    }

    /// ε Eridani (K2V, 3.2 pc) with its two belts. Planet ε Eri b is left out.
    static var epsilonEridani: PlanetSystem {
        var s = PlanetSystem(name: "ε Eridani", starId: "eps Eri", starTemperatureK: 5084, starRadiusSolar: 0.735,
                             starLuminositySolar: 0.34, starMassSolar: 0.82, spectralClass: "K2V", bodies: [])
        s.belts = [.epsilonEridaniInner, .epsilonEridaniOuter]
        return s
    }

    /// Vega (A0V) and its broad debris disk.
    static var vega: PlanetSystem {
        var s = PlanetSystem(name: "Vega", starId: "Vega", starTemperatureK: 9602, starRadiusSolar: 2.36,
                             starLuminositySolar: 40, starMassSolar: 2.1, spectralClass: "A0V", bodies: [])
        s.belts = [.vegaDisk]
        return s
    }

    /// β Pictoris (A6V, ~20 Myr) and its debris disk. Planets b and c are left out.
    static var betaPictoris: PlanetSystem {
        var s = PlanetSystem(name: "β Pictoris", starId: "beta Pic", starTemperatureK: 8052, starRadiusSolar: 1.53,
                             starLuminositySolar: 8.7, starMassSolar: 1.75, spectralClass: "A6V", bodies: [])
        s.belts = [.betaPictorisDisk]
        return s
    }
}

extension AsteroidBelt.Composition {
    /// English name for labels; covers every case, so hosts need no switch.
    public var displayName: String {
        switch self {
        case .rocky: "Rocky"
        case .icy: "Icy"
        case .dusty: "Dusty"
        }
    }
}
