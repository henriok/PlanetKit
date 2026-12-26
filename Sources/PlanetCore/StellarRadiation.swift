import Foundation

/// The exact radiative relation between a star's effective temperature,
/// radius and luminosity (#27): L/L☉ = (R/R☉)² · (T/T☉)⁴.
///
/// Exactly two values are authoritative; the third is derived. Nothing is
/// ever updated circularly.
public enum StellarRadiation {
    /// Shared solar reference effective temperature, kelvin (IAU 2015 nominal).
    public static let solarTemperatureK = 5772.0

    /// Which pair of values drives the third.
    public enum Pair: String, Codable, Sendable, CaseIterable {
        /// Temperature + radius → luminosity.
        case temperatureRadius
        /// Temperature + luminosity → radius.
        case temperatureLuminosity
        /// Radius + luminosity → temperature.
        case radiusLuminosity
    }

    /// A rejected input or a result that is not representable.
    public enum Failure: Error, Equatable, Sendable {
        /// The field is NaN, infinite, zero or negative.
        case notFinitePositive(field: StellarField)
        /// The derived field overflowed or underflowed `Double`.
        case unrepresentable(field: StellarField)
    }

    /// Luminosity in L☉ from temperature (K) and radius (R☉).
    public static func luminosity(temperatureK t: Double, radiusSolar r: Double) throws -> Double {
        try check(t, .temperature); try check(r, .radius)
        let x = t / solarTemperatureK
        return try result(r * r * (x * x) * (x * x), .luminosity)
    }

    /// Radius in R☉ from temperature (K) and luminosity (L☉).
    public static func radius(temperatureK t: Double, luminositySolar l: Double) throws -> Double {
        try check(t, .temperature); try check(l, .luminosity)
        let x = solarTemperatureK / t
        return try result(l.squareRoot() * x * x, .radius)
    }

    /// Effective temperature in K from radius (R☉) and luminosity (L☉).
    public static func temperature(radiusSolar r: Double, luminositySolar l: Double) throws -> Double {
        try check(r, .radius); try check(l, .luminosity)
        // Square roots first, so large or tiny inputs do not overflow on the way.
        return try result(solarTemperatureK * (l.squareRoot() / r).squareRoot(), .temperature)
    }

    /// Relative mismatch of a full (T, R, L) triple with the relation:
    /// |L / (R²·(T/T☉)⁴) − 1|. `nil` when an input is invalid.
    public static func mismatch(temperatureK t: Double, radiusSolar r: Double, luminositySolar l: Double) -> Double? {
        guard (try? check(l, .luminosity)) != nil,
              let expected = try? luminosity(temperatureK: t, radiusSolar: r) else { return nil }
        return abs(l / expected - 1)
    }

    static func check(_ v: Double, _ field: StellarField) throws {
        guard v.isFinite, v > 0 else { throw Failure.notFinitePositive(field: field) }
    }

    static func result(_ v: Double, _ field: StellarField) throws -> Double {
        guard v.isFinite, v >= Double.leastNormalMagnitude else { throw Failure.unrepresentable(field: field) }
        return v
    }
}

/// The physical fields of a star, for validation messages and input authority.
public enum StellarField: String, Codable, Sendable, CaseIterable {
    /// Effective temperature, K.
    case temperature
    /// Radius, R☉.
    case radius
    /// Luminosity, L☉.
    case luminosity
    /// Mass, M☉.
    case mass
}
