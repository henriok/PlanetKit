import Foundation

/// Evolutionary stage, chosen explicitly by the user or host (#27).
/// New cases may be added in minor releases; switch with `@unknown default`
/// or show `displayName`.
public enum StellarStage: String, Codable, Sendable, CaseIterable {
    case mainSequence, giant, whiteDwarf
    /// Supergiants and Wolf-Rayet stars (#112): like giants, catalogue values only.
    case supergiant
}

/// Independent inputs of a modelled star. Which case is used decides which
/// values are authoritative; everything else is derived.
public enum StellarInput: Codable, Sendable, Equatable {
    /// Any stage: an explicit radiative pair plus an independent mass (M☉).
    /// `first`/`second` follow the pair's order (temperature K, radius R☉,
    /// luminosity L☉), e.g. `.temperatureRadius` → (T, R).
    case radiative(StellarRadiation.Pair, first: Double, second: Double, massSolar: Double)
    /// Main sequence only: mass (M☉) drives radius, luminosity and temperature
    /// through the approximate `StellarModel` relations.
    case mainSequenceMass(massSolar: Double)
    /// White dwarf only: mass (M☉) gives the radius (approximate, cold C/O
    /// interior); temperature (K) stays an independent input.
    case whiteDwarfMass(massSolar: Double, temperatureK: Double)
}

/// A non-fatal finding about a star: an approximation or an inconsistency.
public struct StellarWarning: Sendable, Equatable, Codable {
    public enum Kind: String, Sendable, Codable {
        /// The field comes from an approximate relation, not a measurement or exact law.
        case approximate
        /// Catalogue values disagree with L = R²·(T/T☉)⁴ beyond the tolerance.
        case radiativeMismatch
        /// The temperature is outside the temperature-class table.
        case noTemperatureClass
    }
    public var kind: Kind
    public var field: StellarField?
    public var message: String

    public init(_ kind: Kind, field: StellarField? = nil, _ message: String) {
        self.kind = kind; self.field = field; self.message = message
    }
}

/// A rejected stellar input.
public enum StellarModelError: Error, Equatable, Sendable {
    /// From the radiative solver (non-finite, non-positive, unrepresentable).
    case radiation(StellarRadiation.Failure)
    /// The input case does not apply to the chosen stage.
    case inputNotForStage(StellarStage)
    /// The value is outside the model's validated range (no extrapolation).
    case outOfRange(field: StellarField, value: Double, range: ClosedRange<Double>)
    /// Stored provenance names a model version this build does not have.
    case unsupportedModelVersion(Int)
    /// Recompute was asked for, but the provenance is not a modelled draft.
    case notModelled
    /// Stable, host-independent code (for fixtures and UI mapping), e.g.
    /// "outOfRange.mass", "inputNotForStage.giant", "notFinitePositive.radius".
    public var code: String {
        switch self {
        case let .radiation(.notFinitePositive(f)): "notFinitePositive.\(f.rawValue)"
        case let .radiation(.unrepresentable(f)): "unrepresentable.\(f.rawValue)"
        case let .inputNotForStage(s): "inputNotForStage.\(s.rawValue)"
        case let .outOfRange(f, _, _): "outOfRange.\(f.rawValue)"
        case let .unsupportedModelVersion(v): "unsupportedModelVersion.\(v)"
        case .notModelled: "notModelled"
        }
    }
}

/// A star with all four physical values resolved, plus how they were obtained.
public struct ResolvedStar: Sendable, Equatable {
    public var stage: StellarStage
    public var temperatureK: Double
    public var radiusSolar: Double
    public var luminositySolar: Double
    public var massSolar: Double
    /// Approximate temperature class, `nil` outside the table.
    public var temperatureClass: TemperatureClass?
    /// Fields that are derived (not authoritative inputs).
    public var derived: Set<StellarField>
    public var warnings: [StellarWarning]
    public var modelVersion: Int
}

extension StellarStage {
    /// English name for labels; covers every case, so hosts need no switch.
    public var displayName: String {
        switch self {
        case .mainSequence: "Main sequence"
        case .giant: "Giant"
        case .whiteDwarf: "White dwarf"
        case .supergiant: "Supergiant"
        }
    }
}
