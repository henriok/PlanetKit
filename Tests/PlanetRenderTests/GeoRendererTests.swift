import Foundation
import Metal
import PlanetCore
@_spi(Diagnostics) @testable import PlanetRender
import Testing
import simd

/// Renderer geo helpers agree with `GeoCoordinate` under tilt and spin.
@MainActor struct GeoRendererTests {
    @Test func worldDirectionRoundTripsAndFollowsSpin() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        var spec = Catalogue.entry(named: "Moon")!.spec()
        spec.axialTiltDeg = 23.44
        let r = try PlanetRenderer(device: device, spec: spec, globalFieldResolution: 64)
        r.time = 37
        let g = GeoCoordinate(latitudeDeg: 12, longitudeDeg: -48)
        let back = r.geoCoordinate(worldDirection: r.worldDirection(of: g))
        // The orientation is built in Float, so allow ~1e-5°.
        #expect(abs(back.latitudeDeg - g.latitudeDeg) < 1e-4 && abs(back.longitudeDeg - g.longitudeDeg) < 1e-4)
        // The north pole points along the tilted spin axis (+tilt about z).
        let pole = r.worldDirection(of: GeoCoordinate(latitudeDeg: 90, longitudeDeg: 0))
        let t = 23.44 * Double.pi / 180
        #expect(simd_distance(pole, SIMD3(-sin(t), cos(t), 0)) < 1e-6)
        // A fixed world direction sees longitude fall as the planet turns east.
        let w = SIMD3<Double>(1, 0.2, 0.3)
        let before = r.geoCoordinate(worldDirection: w).longitudeDeg
        r.time += 5
        #expect(r.geoCoordinate(worldDirection: w).longitudeDeg < before)
    }
}
