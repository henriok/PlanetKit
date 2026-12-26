import Foundation
import PlanetCore

/// What the generator needs to know about a star.
public struct StarInput: Sendable, Equatable {
    /// Stable catalogue id; seeds the system, so the same id always forges the same planets.
    public var id: String
    /// Effective temperature, kelvin.
    public var teffK: Double
    /// Luminosity, L☉.
    public var luminositySolar: Double
    /// Mass, M☉.
    public var massSolar: Double
    /// Luminosity class from the spectral type, if known ("V", "III", ...).
    public var spectralClass: String?
    /// Stage chosen explicitly (#27); overrides the heuristic in `stage`.
    public var explicitStage: Stage?

    /// A star from catalogue values; `stage` overrides the inferred stage.
    public init(id: String, teffK: Double, luminositySolar: Double, massSolar: Double, spectralClass: String? = nil,
                stage: Stage? = nil) {
        self.id = id
        self.teffK = teffK
        self.luminositySolar = luminositySolar
        self.massSolar = massSolar
        self.spectralClass = spectralClass
        self.explicitStage = stage
    }

    /// The forge input for a resolved star, with its stage kept explicit.
    public init(id: String, resolved s: ResolvedStar, spectralClass: String? = nil) {
        let stage: Stage = switch s.stage {
        case .mainSequence: .mainSequence
        case .giant, .supergiant: .giant
        case .whiteDwarf: .whiteDwarf
        }
        self.init(id: id, teffK: s.temperatureK, luminositySolar: s.luminositySolar, massSolar: s.massSolar,
                  spectralClass: spectralClass, stage: stage)
    }

    /// Radius from temperature and luminosity (`StellarRadiation`, T☉ = 5772 K).
    public var radiusSolar: Double { sqrt(max(luminositySolar, 1e-6)) * pow(StellarRadiation.solarTemperatureK / teffK, 2) }

    /// Evolutionary stage; giants and white dwarfs get sparser, colder or scorched systems.
    public enum Stage: Sendable {
        /// Hydrogen-burning dwarf.
        case mainSequence
        /// Giant or supergiant.
        case giant
        /// White dwarf remnant.
        case whiteDwarf
    }

    /// `explicitStage` if set, otherwise inferred from the spectral class,
    /// temperature, luminosity and radius.
    public var stage: Stage {
        if let explicitStage { return explicitStage }
        let sc = spectralClass?.uppercased() ?? ""
        if sc.hasPrefix("D") || (teffK > 6000 && luminositySolar < 0.05) { return .whiteDwarf }
        if sc.contains("III") || sc.contains("II") || radiusSolar > 4 { return .giant }
        return .mainSequence
    }
}

/// One generated body. `fab` is a three-letter FAB code string.
public struct ForgedPlanet: Sendable, Equatable, Codable {
    /// Position from the star outwards, starting at 0.
    public var index: Int
    /// FAB code.
    public var fab: String
    /// Seed for the planet's detail (`PlanetSpec.preset(_:seed:)`).
    public var seed: UInt64
    /// Semi-major axis, AU.
    public var orbitAU: Double
    /// Radius, R⊕.
    public var radiusEarth: Double
    /// Mass, M⊕.
    public var massEarth: Double
    /// Equilibrium temperature, kelvin.
    public var equilibriumK: Double
    /// Orbital period, days.
    public var periodDays: Double
    /// Inclination to the system plane, degrees.
    public var inclinationDeg: Double
    /// Mean anomaly at time 0, radians.
    public var phase: Double
}

/// The planets forged for one star.
public struct ForgedSystem: Sendable, Equatable, Codable {
    /// Id of the star the system was forged for.
    public var starId: String
    /// System seed derived from the star id and `version`.
    public var seed: UInt64
    /// Forge version used; a newer version may give a different system.
    public var version: UInt64
    /// Planets from the star outwards.
    public var planets: [ForgedPlanet]
}
