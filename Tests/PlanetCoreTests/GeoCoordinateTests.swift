import Foundation
import Testing
import simd
@testable import PlanetCore

/// Planet-fixed latitude/longitude (east positive, in the spin direction).
@Suite struct GeoCoordinateTests {
    @Test func axesAndRoundTrip() {
        #expect(simd_distance(GeoCoordinate(latitudeDeg: 0, longitudeDeg: 0).direction, SIMD3(1, 0, 0)) < 1e-12)
        #expect(simd_distance(GeoCoordinate(latitudeDeg: 0, longitudeDeg: 90).direction, SIMD3(0, 0, -1)) < 1e-12)
        #expect(simd_distance(GeoCoordinate(latitudeDeg: 90, longitudeDeg: 0).direction, SIMD3(0, 1, 0)) < 1e-12)
        for lat in stride(from: -80.0, through: 80, by: 20) {
            for lon in stride(from: -170.0, through: 170, by: 34) {
                let g = GeoCoordinate(latitudeDeg: lat, longitudeDeg: lon)
                let back = GeoCoordinate(direction: g.direction * 3)
                #expect(abs(back.latitudeDeg - lat) < 1e-9 && abs(back.longitudeDeg - lon) < 1e-9)
            }
        }
        #expect(GeoCoordinate(direction: SIMD3(0, -2, 0)) == GeoCoordinate(latitudeDeg: -90, longitudeDeg: 0))
    }

    @Test func eastIsTheSpinDirection() {
        // A right-handed spin about +y carries the surface towards east.
        let g = GeoCoordinate(latitudeDeg: 30, longitudeDeg: 40)
        let spun = simd_quatd(angle: 0.01, axis: SIMD3(0, 1, 0)).act(g.direction)
        let (east, north) = g.eastNorth
        #expect(simd_dot(spun - g.direction, east) > 0)
        #expect(north.y > 0 && abs(simd_dot(east, north)) < 1e-12 && abs(simd_dot(east, g.direction)) < 1e-12)
        #expect(GeoCoordinate(direction: spun).longitudeDeg > 40)
    }
}
