import Foundation

extension Nebula {
    enum CodingKeys: String, CodingKey {
        case name, shape, centre, radiusLy, thickness, axisTiltDeg, axisAngleDeg, hAlpha, nitrogen, oxygen
        case synchrotron, turbulence, expansionKmS, ageYears, centreTemperatureK, seed
    }

    /// Missing keys take the defaults; unknown shapes read as a shell and
    /// unknown centres as none, so newer files still open.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Nebula()
        func v<T: Decodable>(_ k: CodingKeys, _ f: T) throws -> T { try c.decodeIfPresent(T.self, forKey: k) ?? f }
        self.init(name: try v(.name, d.name),
                  shape: (try? c.decodeIfPresent(Shape.self, forKey: .shape)) ?? .shell,
                  centre: (try? c.decodeIfPresent(Centre.self, forKey: .centre)) ?? Centre.none,
                  radiusLy: try v(.radiusLy, d.radiusLy), thickness: try v(.thickness, d.thickness),
                  axisTiltDeg: try v(.axisTiltDeg, d.axisTiltDeg), axisAngleDeg: try v(.axisAngleDeg, d.axisAngleDeg),
                  hAlpha: try v(.hAlpha, d.hAlpha), nitrogen: try v(.nitrogen, d.nitrogen), oxygen: try v(.oxygen, d.oxygen),
                  synchrotron: try v(.synchrotron, d.synchrotron), turbulence: try v(.turbulence, d.turbulence),
                  expansionKmS: try v(.expansionKmS, d.expansionKmS), ageYears: try v(.ageYears, d.ageYears),
                  centreTemperatureK: try v(.centreTemperatureK, d.centreTemperatureK), seed: try v(.seed, d.seed))
    }
}

public extension Nebula {
    // MARK: Planetary nebulae (#73)

    /// Ring Nebula (M57): a thick, near pole-on torus, [O III] inside and
    /// Hα / [N II] outside; ~1.3 ly, 7 000 yr, 120 000 K white dwarf.
    static let ring = Nebula(name: "Ring Nebula", shape: .ring, centre: .whiteDwarf, radiusLy: 1.3, thickness: 0.45,
                             axisTiltDeg: 20, axisAngleDeg: 30, hAlpha: 1, nitrogen: 0.9, oxygen: 1.2, turbulence: 0.35,
                             expansionKmS: 20, ageYears: 7000, centreTemperatureK: 125_000, seed: 57)
    /// Helix Nebula (NGC 7293): the nearest, ~2.9 ly, with cometary knots.
    static let helix = Nebula(name: "Helix Nebula", shape: .ring, centre: .whiteDwarf, radiusLy: 2.9, thickness: 0.55,
                              axisTiltDeg: 28, axisAngleDeg: -30, hAlpha: 1.2, nitrogen: 0.6, oxygen: 0.9, turbulence: 0.75,
                              expansionKmS: 32, ageYears: 10_600, centreTemperatureK: 104_000, seed: 7293)
    /// Cat's Eye (NGC 6543): compact, nested shells, strong [O III].
    static let catsEye = Nebula(name: "Cat's Eye Nebula", shape: .bipolar, centre: .whiteDwarf, radiusLy: 0.4,
                                thickness: 0.3, axisTiltDeg: 60, axisAngleDeg: 20, hAlpha: 0.6, nitrogen: 0.5, oxygen: 1.6,
                                turbulence: 0.3, expansionKmS: 16, ageYears: 1000, centreTemperatureK: 80_000, seed: 6543)
    /// Butterfly (NGC 6302): wide bipolar lobes, dusty waist, very hot core.
    static let butterfly = Nebula(name: "Butterfly Nebula", shape: .bipolar, centre: .whiteDwarf, radiusLy: 1.5,
                                  thickness: 0.4, axisTiltDeg: 80, axisAngleDeg: 90, hAlpha: 1.2, nitrogen: 1.3, oxygen: 0.6,
                                  turbulence: 0.6, expansionKmS: 600, ageYears: 2200, centreTemperatureK: 220_000, seed: 6302)

    // MARK: Supernova remnants (#111)

    /// Cassiopeia A: young (~350 yr), compact knotty shell, strong [O III];
    /// a faint point source (neutron star) at the centre.
    static let casA = Nebula(name: "Cassiopeia A", shape: .shell, centre: .neutronStar, radiusLy: 5, thickness: 0.18,
                             axisTiltDeg: 30, hAlpha: 0.5, nitrogen: 0.3, oxygen: 1.6, synchrotron: 0.3, turbulence: 0.9,
                             expansionKmS: 5000, ageYears: 350, centreTemperatureK: 2e6, seed: 3)
    /// Veil / Cygnus Loop: ~20 000 yr, torn filaments, Hα and [O III] apart.
    static let veil = Nebula(name: "Veil Nebula", shape: .filaments, centre: .none, radiusLy: 60, thickness: 0.12,
                             axisTiltDeg: 10, hAlpha: 1.3, nitrogen: 0.4, oxygen: 1.1, turbulence: 1, expansionKmS: 170,
                             ageYears: 20_000, centreTemperatureK: 3000, seed: 1993)
    /// Crab (M1): pulsar wind nebula, Hα filament cage round a blue-white
    /// synchrotron glow; the Crab pulsar (#75) at the centre.
    static let crab = Nebula(name: "Crab Nebula", shape: .windNebula, centre: .neutronStar, radiusLy: 5.5,
                             thickness: 0.6, axisTiltDeg: 60, axisAngleDeg: 125, hAlpha: 1.2, nitrogen: 0.5, oxygen: 0.4,
                             synchrotron: 1.3, turbulence: 0.8, expansionKmS: 1500, ageYears: 970,
                             centreTemperatureK: 1.5e6, seed: 1054)

    /// Every built-in nebula.
    static let allPresets: [Nebula] = [.ring, .helix, .catsEye, .butterfly, .casA, .veil, .crab]
}

public extension PlanetSystem {
    /// A nebula at the centre (#73, #111). White-dwarf nebulae get a hot,
    /// tiny, dim star; remnants with a neutron star get the pulsar (#75)
    /// (`crabPulsar` for the Crab); lone remnants a placeholder point.
    static func nebula(_ n: Nebula) -> PlanetSystem {
        var s: PlanetSystem
        switch n.centre {
        case .neutronStar:
            var ns = n.seed == Nebula.crab.seed ? NeutronStarSystem.crab : NeutronStarSystem.vela
            if n.seed == Nebula.casA.seed { ns.beamWidthDeg = 3; ns.magneticTiltDeg = 5; ns.viewAngleDeg = 80 }
            s = neutronStar(ns, name: n.name)
        default:
            let wd = n.centre == .whiteDwarf
            let r = wd ? 0.012 : 0.01
            let t = wd ? n.centreTemperatureK : 3000
            s = PlanetSystem(name: n.name, starId: n.name, starTemperatureK: Float(t), starRadiusSolar: r,
                             starLuminositySolar: wd ? r * r * pow(t / 5772, 4) : 0, starMassSolar: wd ? 0.6 : 0,
                             spectralClass: wd ? "DA" : nil, bodies: [])
        }
        s.nebula = n
        return s
    }

    /// The Ring Nebula (M57) round its white dwarf.
    static var ringNebula: PlanetSystem { nebula(.ring) }
    /// The Helix Nebula (NGC 7293).
    static var helixNebula: PlanetSystem { nebula(.helix) }
    /// The Cat's Eye Nebula (NGC 6543).
    static var catsEyeNebula: PlanetSystem { nebula(.catsEye) }
    /// The Butterfly Nebula (NGC 6302).
    static var butterflyNebula: PlanetSystem { nebula(.butterfly) }
    /// Cassiopeia A, a young supernova remnant.
    static var cassiopeiaA: PlanetSystem { nebula(.casA) }
    /// The Veil Nebula, an old supernova remnant.
    static var veilNebula: PlanetSystem { nebula(.veil) }
    /// The Crab Nebula with its pulsar.
    static var crabNebula: PlanetSystem { nebula(.crab) }
}
