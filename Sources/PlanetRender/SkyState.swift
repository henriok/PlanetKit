import Foundation
import simd

/// What a surface observer sees of the sky this frame (read-only, from
/// `PlanetRenderer.skyState`). The host uses it to place and dim its own
/// stars, moons and planets behind PlanetKit's sky pass.
public struct SkyState: Sendable {
    /// Host frame → observer's local frame (x = east, y = north, z = up).
    /// The host frame is `HostFrameOptions.hostToOrbitFrame` applied to
    /// PlanetKit's orbit/world frame (identity: the host frame is the world).
    public var celestialToLocal: simd_quatd
    /// Sun altitude above the mathematical horizon, degrees.
    public var sunAltitudeDeg: Double
    /// Sun azimuth from north towards east, degrees.
    public var sunAzimuthDeg: Double
    /// Sunlight reaching the eye (RGB, 0…1), through the air.
    public var sunTransmittance: SIMD3<Float>
    /// Faintest star visible at the zenith with PlanetKit's fixed exposure.
    public var limitingMagnitude: Double
    /// Extinction at the zenith, magnitudes (V band).
    public var extinctionZenithMag: Double

    /// Local altitude/azimuth of a direction in the host frame.
    public func horizontal(ofHostDirection d: SIMD3<Double>) -> (azimuthDeg: Double, altitudeDeg: Double) {
        let l = simd_normalize(celestialToLocal.act(d))
        var az = atan2(l.x, l.y) * 180 / .pi
        if az < 0 { az += 360 }
        return (az, asin(min(max(l.z, -1), 1)) * 180 / .pi)
    }

    /// Extinction in magnitudes at an altitude (Kasten–Young airmass). Below
    /// the horizon the object is hidden (infinity).
    public func extinctionMag(altitudeDeg: Double) -> Double {
        guard altitudeDeg > -0.5 else { return .infinity }
        return extinctionZenithMag * Self.airmass(altitudeDeg: max(altitudeDeg, 0))
    }

    /// Kasten–Young (1989) relative airmass, 1 at the zenith, ≈ 38 at the horizon.
    public static func airmass(altitudeDeg h: Double) -> Double {
        1 / (sin(h * .pi / 180) + 0.50572 * pow(h + 6.07995, -1.6364))
    }

    /// Whether a host object of visual magnitude `mag` at `altitudeDeg`
    /// should be drawn (after extinction, against the sky brightness).
    public func isVisible(magnitude mag: Double, altitudeDeg: Double) -> Bool {
        mag + extinctionMag(altitudeDeg: altitudeDeg) <= limitingMagnitude
    }

    /// Limiting magnitude for a sun altitude: 6.5 in a dark night sky,
    /// brighter targets only through twilight, about −4 in full daylight
    /// (Venus is just visible). Smooth in the sun altitude; scaled by how
    /// much air there is (`skyBrightness` 0 = airless, 1 = Earth).
    public static func limitingMagnitude(sunAltitudeDeg s: Double, skyBrightness k: Double) -> Double {
        // Sky brightness falls ~1 mag per degree through twilight (−18…0°).
        let x = min(max((s + 18) / 24, 0), 1)
        let day = x * x * (3 - 2 * x)
        return 6.5 - 10.5 * day * min(max(k, 0), 1)
    }
}
