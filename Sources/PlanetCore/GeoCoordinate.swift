import Foundation
import simd

/// Planet-fixed geographic coordinates, shared by every app.
///
/// Planet frame (rotates with the planet): +y is the north pole, the spin
/// axis. The planet spins counter-clockwise seen from +y, the same sense as
/// prograde orbits (`Orbit`), so the surface moves from +x towards −z.
/// Latitude is positive north. Longitude is positive **east** (the direction
/// of spin) and 0 on +x:
///
///     direction = (cos φ cos λ, sin φ, −cos φ sin λ)
///
/// Retrograde rotators (axial tilt > 90°) keep the same formula: their
/// north pole, by this rule, points to the south side of the orbit.
public struct GeoCoordinate: Sendable, Equatable, Codable {
    /// −90…90, positive north.
    public var latitudeDeg: Double
    /// −180…180, positive east.
    public var longitudeDeg: Double

    /// A coordinate in degrees, longitude positive east.
    public init(latitudeDeg: Double, longitudeDeg: Double) {
        self.latitudeDeg = latitudeDeg
        self.longitudeDeg = longitudeDeg
    }

    /// Coordinate of a planet-fixed direction (need not be normalised).
    public init(direction d: SIMD3<Double>) {
        let n = simd_length(d) > 0 ? simd_normalize(d) : SIMD3(1, 0, 0)
        latitudeDeg = asin(min(max(n.y, -1), 1)) * 180 / .pi
        // At the poles longitude is undefined; report 0.
        longitudeDeg = abs(n.y) > 1 - 1e-12 ? 0 : atan2(-n.z, n.x) * 180 / .pi
    }

    /// Unit direction from the planet centre in the planet frame.
    public var direction: SIMD3<Double> {
        let la = latitudeDeg * .pi / 180, lo = longitudeDeg * .pi / 180
        return SIMD3(cos(la) * cos(lo), sin(la), -cos(la) * sin(lo))
    }

    /// Local east and north unit vectors at this point (planet frame).
    /// At the poles north is undefined; any tangent is returned.
    public var eastNorth: (east: SIMD3<Double>, north: SIMD3<Double>) {
        let up = direction
        var north = SIMD3<Double>(0, 1, 0) - up * up.y
        if simd_length(north) < 1e-9 { north = SIMD3(1, 0, 0) - up * up.x }
        north = simd_normalize(north)
        return (simd_cross(north, up), north)
    }
}
