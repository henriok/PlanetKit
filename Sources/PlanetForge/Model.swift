import Foundation
import PlanetCore

/// What the generator needs to know about a star.
public struct StarInput: Sendable, Equatable {
    public var id: String
    public var teffK: Double
    public var luminositySolar: Double
    public var massSolar: Double
    /// Luminosity class from the spectral type, if known ("V", "III", ...).
    public var spectralClass: String?
    /// Stage chosen explicitly (#27); overrides the heuristic in `stage`.
    public var explicitStage: Stage?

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

    public enum Stage: Sendable { case mainSequence, giant, whiteDwarf }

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
    public var index: Int
    public var fab: String
    public var seed: UInt64
    public var orbitAU: Double
    public var radiusEarth: Double
    public var massEarth: Double
    public var equilibriumK: Double
    public var periodDays: Double
    public var inclinationDeg: Double
    public var phase: Double
}

public struct ForgedSystem: Sendable, Equatable, Codable {
    public var starId: String
    public var seed: UInt64
    public var version: UInt64
    public var planets: [ForgedPlanet]
}
