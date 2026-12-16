import Foundation

/// Shared stellar model (#27): resolves a star from an explicit stage and
/// authoritative inputs, and checks catalogue stars without changing them.
/// Pure and deterministic; the same input gives the same `ResolvedStar` in
/// every host.
public enum StellarModel {
    /// Version of the approximate relations below. Bump whenever any of them
    /// changes; stored provenance records it so results stay reproducible.
    public static let version = 1

    /// Validated mass range of the main-sequence relation (M☉).
    public static let mainSequenceMassRange: ClosedRange<Double> = 0.1...20
    /// Validated mass range of the white-dwarf mass–radius relation (M☉);
    /// stops well short of the Chandrasekhar mass.
    public static let whiteDwarfMassRange: ClosedRange<Double> = 0.15...1.3
    /// Default relative tolerance for catalogue radiative consistency.
    public static let catalogueTolerance = 0.1

    // MARK: Modelled stars

    /// Resolves a modelled star. Throws for invalid input; never extrapolates.
    public static func resolve(stage: StellarStage, input: StellarInput) throws -> ResolvedStar {
        do {
            switch input {
            case let .radiative(pair, a, b, mass):
                try StellarRadiation.check(mass, .mass)
                let (t, r, l, d) = try solve(pair, a, b)
                return finish(stage, t, r, l, mass, derived: [d], approximate: [])
            case let .mainSequenceMass(mass):
                guard stage == .mainSequence else { throw StellarModelError.inputNotForStage(stage) }
                try StellarRadiation.check(mass, .mass)
                try within(mass, mainSequenceMassRange)
                let r = mainSequenceRadius(massSolar: mass), l = mainSequenceLuminosity(massSolar: mass)
                let t = try StellarRadiation.temperature(radiusSolar: r, luminositySolar: l)
                return finish(stage, t, r, l, mass, derived: [.radius, .luminosity, .temperature],
                              approximate: [.radius, .luminosity, .temperature])
            case let .whiteDwarfMass(mass, t):
                guard stage == .whiteDwarf else { throw StellarModelError.inputNotForStage(stage) }
                try StellarRadiation.check(mass, .mass)
                try within(mass, whiteDwarfMassRange)
                let r = whiteDwarfRadius(massSolar: mass)
                let l = try StellarRadiation.luminosity(temperatureK: t, radiusSolar: r)
                return finish(stage, t, r, l, mass, derived: [.radius, .luminosity], approximate: [.radius, .luminosity])
            }
        } catch let f as StellarRadiation.Failure {
            throw StellarModelError.radiation(f)
        }
    }

    // MARK: Catalogue stars

    /// Checks stored (catalogue) values. Never changes them: the result holds
    /// exactly the given values, with warnings for invalid or inconsistent
    /// data. `nil` only when a value is not finite and positive.
    public static func check(stage: StellarStage, temperatureK t: Double, radiusSolar r: Double,
                             luminositySolar l: Double, massSolar m: Double,
                             tolerance: Double = catalogueTolerance) -> ResolvedStar? {
        guard [t, r, l, m].allSatisfy({ $0.isFinite && $0 > 0 }) else { return nil }
        var star = finish(stage, t, r, l, m, derived: [], approximate: [])
        if let miss = StellarRadiation.mismatch(temperatureK: t, radiusSolar: r, luminositySolar: l), miss > tolerance {
            star.warnings.append(StellarWarning(.radiativeMismatch, field: .luminosity,
                "L differs from R²·(T/T☉)⁴ by \(Int((miss * 100).rounded())) % (tolerance \(Int(tolerance * 100)) %)"))
        }
        return star
    }

    // MARK: Approximate relations (version 1)

    /// Main-sequence luminosity (L☉) from mass: continuous broken power law,
    /// L = M⁴ for 0.43–2 M☉, ∝ M^2.3 below and ∝ M^3.5 above (textbook fits
    /// for solar metallicity, mid main sequence). Mass alone does not encode
    /// age or metallicity, so this is one representative star, not a unique one.
    public static func mainSequenceLuminosity(massSolar m: Double) -> Double {
        if m < 0.43 { return pow(0.43, 4) * pow(m / 0.43, 2.3) }
        if m <= 2 { return pow(m, 4) }
        return 16 * pow(m / 2, 3.5)
    }

    /// Main-sequence radius (R☉) from mass: R = M^0.8 below 1 M☉, M^0.57 above.
    public static func mainSequenceRadius(massSolar m: Double) -> Double {
        m < 1 ? pow(m, 0.8) : pow(m, 0.57)
    }

    /// White-dwarf radius (R☉) from mass: Nauenberg (1972), cold C/O interior
    /// (μe = 2, M_Ch = 1.44 M☉). Ignores thermal and envelope effects.
    public static func whiteDwarfRadius(massSolar m: Double) -> Double {
        let x = m / 1.44
        return 0.0112 * (pow(x, -2.0 / 3) - pow(x, 2.0 / 3)).squareRoot()
    }

    // MARK: Helpers

    static func solve(_ pair: StellarRadiation.Pair, _ a: Double, _ b: Double) throws
        -> (Double, Double, Double, StellarField) {
        switch pair {
        case .temperatureRadius: return (a, b, try StellarRadiation.luminosity(temperatureK: a, radiusSolar: b), .luminosity)
        case .temperatureLuminosity: return (a, try StellarRadiation.radius(temperatureK: a, luminositySolar: b), b, .radius)
        case .radiusLuminosity: return (try StellarRadiation.temperature(radiusSolar: a, luminositySolar: b), a, b, .temperature)
        }
    }

    static func within(_ m: Double, _ range: ClosedRange<Double>) throws {
        guard range.contains(m) else { throw StellarModelError.outOfRange(field: .mass, value: m, range: range) }
    }

    static func finish(_ stage: StellarStage, _ t: Double, _ r: Double, _ l: Double, _ m: Double,
                       derived: Set<StellarField>, approximate: [StellarField]) -> ResolvedStar {
        var w = approximate.map { StellarWarning(.approximate, field: $0, "\($0.rawValue) from an approximate model (v\(version))") }
        let tc = TemperatureClass(temperatureK: t)
        if tc == nil { w.append(StellarWarning(.noTemperatureClass, field: .temperature, "no temperature class outside 2400–41 400 K")) }
        return ResolvedStar(stage: stage, temperatureK: t, radiusSolar: r, luminositySolar: l, massSolar: m,
                            temperatureClass: tc, derived: derived, warnings: w, modelVersion: version)
    }
}
