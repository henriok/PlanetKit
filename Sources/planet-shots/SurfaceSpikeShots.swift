import Foundation
import Metal
import PlanetCore
@_spi(SurfaceSpike) import PlanetRender
import simd

/// Surface view spike (#4): eye-height shots with today's atmosphere pass, to
/// see what breaks before the real sky pass is designed.
@MainActor
enum SurfaceSpikeShots {
    static func run(device: MTLDevice, fab: String, outDir: URL, width: Int, height: Int) throws {
        let spec = PlanetSpec.preset(FABCode(fab)!, seed: 0x5EED)
        let renderer = try PlanetRenderer(device: device, spec: spec)
        try renderer.prepareOffscreen()
        renderer.spinSpeed = 0

        // First land point on a coarse lat/lon scan, away from the poles.
        var site = (lat: 0.0, lon: 0.0)
        scan: for lat in stride(from: 20.0, through: 50.0, by: 5) {
            let dirs = stride(from: 0.0, to: 360.0, by: 5).map { lon -> SIMD3<Float> in
                let la = lat * .pi / 180, lo = lon * .pi / 180
                return SIMD3<Float>(Float(cos(la) * cos(lo)), Float(sin(la)), Float(cos(la) * sin(lo)))
            }
            let h = renderer.terrainHeights(at: dirs, octaves: 6)
            if let i = h.indices.first(where: { h[$0] > renderer.spikeWaterLevel + 0.02 }) {
                site = (lat, Double(i) * 5); break scan
            }
        }
        print(String(format: "surface spike %@: site lat %.0f lon %.0f", fab, site.lat, site.lon))

        let cases: [(name: String, sunAlt: Double, pitch: Double)] = [
            ("noon", 60, 5), ("ground", 60, -35), ("sunset", 1.5, 1), ("dusk", -3, 2), ("midnight", -40, 20)
        ]
        for c in cases {
            renderer.surfaceSpike = SurfaceSpikeCamera(latitudeDeg: site.lat, longitudeDeg: site.lon,
                                                      heightAboveGroundM: 2, headingDeg: 90, pitchDeg: c.pitch)
            if let sun = renderer.spikeSunDirection(altitudeDeg: c.sunAlt, azimuthDeg: 90) {
                renderer.sunDirection = sun
            }
            let t0 = Date()
            let url = outDir.appendingPathComponent("SV-\(fab)-\(c.name).png")
            try renderer.capturePNG(to: url, width: width, height: height)
            print(String(format: "  %@ sun %+.0f°  transmittance %.3f %.3f %.3f  patches=%d  converge=%.1fs  -> %@",
                         c.name, c.sunAlt, renderer.spikeSunTransmittance.x, renderer.spikeSunTransmittance.y,
                         renderer.spikeSunTransmittance.z,
                         renderer.patchCount, Date().timeIntervalSince(t0), url.lastPathComponent))
        }
    }
}
