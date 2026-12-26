import Foundation

/// How a system's star values were obtained, stored next to them (#27).
/// Optional in files: absent means "catalogue, as stored", so older files
/// behave exactly as before. Stored values are always the resolved ones, so
/// loading never re-runs a model, even after `StellarModel.version` changes.
public struct StarProvenance: Codable, Sendable, Equatable {
    /// Whether the values are catalogue values or modelled.
    public enum Mode: String, Codable, Sendable {
        /// Imported/observed values; never rewritten.
        case catalogue
        /// Derived from `input` by `StellarModel` version `modelVersion`.
        case modelled
    }
    /// Catalogue or modelled.
    public var mode: Mode
    /// Stage the values were resolved for.
    public var stage: StellarStage?
    /// The authoritative inputs (modelled mode).
    public var input: StellarInput?
    /// `StellarModel.version` that resolved them (modelled mode).
    public var modelVersion: Int?

    /// A provenance record.
    public init(mode: Mode, stage: StellarStage? = nil, input: StellarInput? = nil, modelVersion: Int? = nil) {
        self.mode = mode; self.stage = stage; self.input = input; self.modelVersion = modelVersion
    }

    /// Re-resolves the stored modelled draft (for an editor), using `stage`,
    /// `input` and `modelVersion`. The assumptions of each approximation
    /// (for example the cold C/O white-dwarf interior) are fixed by the model
    /// version. Throws `unsupportedModelVersion` for a version this build
    /// does not have, and `notModelled` for catalogue provenance; stored
    /// values stay valid for display either way.
    public func recompute() throws -> ResolvedStar {
        guard mode == .modelled, let stage, let input else { throw StellarModelError.notModelled }
        let v = modelVersion ?? StellarModel.version
        guard v == StellarModel.version else { throw StellarModelError.unsupportedModelVersion(v) }
        return try StellarModel.resolve(stage: stage, input: input)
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
