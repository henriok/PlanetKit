import Foundation

/// How a system's star values were obtained, stored next to them (#27).
/// Optional in files: absent means "catalogue, as stored", so older files
/// behave exactly as before. Stored values are always the resolved ones, so
/// loading never re-runs a model, even after `StellarModel.version` changes.
public struct StarProvenance: Codable, Sendable, Equatable {
    public enum Mode: String, Codable, Sendable {
        /// Imported/observed values; never rewritten.
        case catalogue
        /// Derived from `input` by `StellarModel` version `modelVersion`.
        case modelled
    }
    public var mode: Mode
    public var stage: StellarStage?
    /// The authoritative inputs (modelled mode).
    public var input: StellarInput?
    public var modelVersion: Int?

    public init(mode: Mode, stage: StellarStage? = nil, input: StellarInput? = nil, modelVersion: Int? = nil) {
        self.mode = mode; self.stage = stage; self.input = input; self.modelVersion = modelVersion
    }
}

public extension PlanetSystem {
    /// Checks the stored star against the radiative relation without changing
    /// it. `stage` defaults to the provenance stage, else main sequence.
    func checkStar(stage: StellarStage? = nil, tolerance: Double = StellarModel.catalogueTolerance) -> ResolvedStar? {
        StellarModel.check(stage: stage ?? starProvenance?.stage ?? .mainSequence,
                           temperatureK: Double(starTemperatureK), radiusSolar: starRadiusSolar,
                           luminositySolar: starLuminositySolar, massSolar: starMassSolar, tolerance: tolerance)
    }

    /// A copy with the star replaced by `star`. Only star fields and provenance
    /// change; name, star id, spectral label, bodies, specs, seeds and orbits
    /// stay as they are (no regeneration). Pass `input` to record modelled
    /// provenance; without it the star is recorded as catalogue values.
    func applying(_ star: ResolvedStar, input: StellarInput? = nil) -> PlanetSystem {
        var s = self
        s.starTemperatureK = Float(star.temperatureK)
        s.starRadiusSolar = star.radiusSolar
        s.starLuminositySolar = star.luminositySolar
        s.starMassSolar = star.massSolar
        s.starProvenance = input.map { StarProvenance(mode: .modelled, stage: star.stage, input: $0, modelVersion: star.modelVersion) }
            ?? StarProvenance(mode: .catalogue, stage: star.stage)
        return s
    }
}
