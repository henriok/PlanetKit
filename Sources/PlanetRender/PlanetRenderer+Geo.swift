import Foundation
import simd
import PlanetCore

public extension PlanetRenderer {
    /// Planet orientation now (axial tilt, then spin): planet frame → world.
    var planetToWorld: simd_double3x3 { frameSetup(size: CGSize(width: 1, height: 1)).rotD }

    /// Geographic coordinate under a world direction from the planet centre,
    /// at the current rotation. See `GeoCoordinate` for the convention.
    func geoCoordinate(worldDirection: SIMD3<Double>) -> GeoCoordinate {
        GeoCoordinate(direction: planetToWorld.transpose * worldDirection)
    }

    /// World direction from the planet centre to a geographic coordinate,
    /// at the current rotation.
    func worldDirection(of coordinate: GeoCoordinate) -> SIMD3<Double> {
        planetToWorld * coordinate.direction
    }

    /// Point straight below an orbit camera (the centre of the orbit view).
    func geoCoordinate(below camera: OrbitCamera) -> GeoCoordinate {
        geoCoordinate(worldDirection: camera.direction)
    }
}
