import Foundation
import PlanetCore
import simd

/// Eye-height observer on the planet surface (surface view, #4).
/// Set `PlanetRenderer.surface` to use it; `nil` is the orbit view.
/// PlanetKit does no input handling: the host sets the camera directly.
public struct SurfaceCamera: Sendable, Equatable {
    /// Planet-fixed position (rotates with the planet). See `GeoCoordinate`.
    public var coordinate: GeoCoordinate
    /// Eye height above terrain, or above the water surface over oceans.
    public var heightAboveGroundM: Double
    /// 0 = north, 90 = east.
    public var headingDeg: Double
    /// Positive looks up.
    public var pitchDeg: Double
    /// Vertical field of view.
    public var fovYDeg: Double

    /// An observer at `coordinate`, `heightAboveGroundM` above the terrain.
    public init(coordinate: GeoCoordinate, heightAboveGroundM: Double = 2, headingDeg: Double = 0,
                pitchDeg: Double = 0, fovYDeg: Double = 50) {
        self.coordinate = coordinate
        self.heightAboveGroundM = heightAboveGroundM
        self.headingDeg = headingDeg
        self.pitchDeg = pitchDeg
        self.fovYDeg = fovYDeg
    }

    /// An observer at a latitude and longitude in degrees.
    public init(latitudeDeg: Double, longitudeDeg: Double, heightAboveGroundM: Double = 2,
                headingDeg: Double = 0, pitchDeg: Double = 0, fovYDeg: Double = 50) {
        self.init(coordinate: GeoCoordinate(latitudeDeg: latitudeDeg, longitudeDeg: longitudeDeg),
                  heightAboveGroundM: heightAboveGroundM, headingDeg: headingDeg, pitchDeg: pitchDeg, fovYDeg: fovYDeg)
    }

    /// Unit direction from the planet centre in the planet frame (+Y = spin axis).
    var localDirection: SIMD3<Double> { coordinate.direction }

    /// Share of the surface sky pass at this height: 1 below 1 km, 0 above
    /// 20 km, log-smooth in between. The orbital shell takes the rest.
    public static func skyWeight(heightAboveGroundM h: Double) -> Double {
        let x = (log(max(h, 1)) - log(1000.0)) / (log(20_000.0) - log(1000.0))
        let c = min(max(x, 0), 1)
        return 1 - c * c * (3 - 2 * c)
    }

    /// Camera on the path from `start` to `end` at `t` in 0...1. Height is
    /// interpolated logarithmically, position along the great circle; the view
    /// stays on the ground below until the last part of the descent, then
    /// turns up towards `end`'s heading and pitch.
    public static func transition(from start: SurfaceCamera, to end: SurfaceCamera, t: Double) -> SurfaceCamera {
        let u = min(max(t, 0), 1)
        let ease = u * u * (3 - 2 * u)
        let a = start.localDirection, b = end.localDirection
        let angle = acos(min(max(simd_dot(a, b), -1), 1))
        // Ground track covered early, so the last part is a vertical descent.
        let k = min(ease * 1.5, 1)
        let dir = angle < 1e-9 ? b : simd_normalize(a * sin((1 - k) * angle) + b * sin(k * angle))
        let h = exp(log(max(start.heightAboveGroundM, 0.1)) * (1 - ease) + log(max(end.heightAboveGroundM, 0.1)) * ease)
        let turn = max(0, (u - 0.6) / 0.4)
        let look = turn * turn * (3 - 2 * turn)
        var dh = (end.headingDeg - start.headingDeg).truncatingRemainder(dividingBy: 360)
        if dh > 180 { dh -= 360 } else if dh < -180 { dh += 360 }
        // Exact end point (the slerp leaves rounding error).
        let coord = u >= 1 ? end.coordinate : GeoCoordinate(direction: dir)
        return SurfaceCamera(coordinate: coord, heightAboveGroundM: h,
                             headingDeg: start.headingDeg + dh * k,
                             pitchDeg: start.pitchDeg + (end.pitchDeg - start.pitchDeg) * look,
                             fovYDeg: start.fovYDeg + (end.fovYDeg - start.fovYDeg) * ease)
    }
}

/// Local frame of a surface observer in world space.
struct SurfaceFrame {
    var up: SIMD3<Double>
    var north: SIMD3<Double>
    var east: SIMD3<Double>

    init(up: SIMD3<Double>, axis: SIMD3<Double>) {
        self.up = up
        // Tangent towards the spin axis; any tangent at the poles.
        var n = axis - up * simd_dot(axis, up)
        if simd_length(n) < 1e-9 { n = simd_cross(up, abs(up.x) < 0.9 ? SIMD3(1, 0, 0) : SIMD3(0, 0, 1)) }
        north = simd_normalize(n)
        east = simd_cross(north, up)
    }

    /// View direction for a heading (from north towards east) and a pitch (up positive), degrees.
    func direction(headingDeg: Double, pitchDeg: Double) -> SIMD3<Double> {
        let h = headingDeg * .pi / 180, p = pitchDeg * .pi / 180
        return simd_normalize((north * cos(h) + east * sin(h)) * cos(p) + up * sin(p))
    }

    /// Heading (from north towards east) and altitude of a world direction, degrees.
    func horizontal(_ d: SIMD3<Double>) -> (azimuthDeg: Double, altitudeDeg: Double) {
        let n = simd_normalize(d)
        let alt = asin(min(max(simd_dot(n, up), -1), 1)) * 180 / .pi
        var az = atan2(simd_dot(n, east), simd_dot(n, north)) * 180 / .pi
        if az < 0 { az += 360 }
        return (az, alt)
    }

    /// World → local east/north/up (x = east, y = north, z = up).
    var worldToLocal: simd_quatd {
        simd_quatd(simd_double3x3(rows: [east, north, up]))
    }
}
