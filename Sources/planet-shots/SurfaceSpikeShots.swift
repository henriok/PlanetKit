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
        var spec = PlanetSpec.preset(FABCode(fab)!, seed: 0x5EED)
        if ProcessInfo.processInfo.environment["NO_CLOUDS"] != nil { spec.cloudCoverage = 0 }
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

        if let n = ProcessInfo.processInfo.environment["TRANSITION"].flatMap(Int.init) {
            try transition(renderer, site: site, frames: n, fab: fab, outDir: outDir, width: width, height: height)
            return
        }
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

    /// Descent from a 1.3-radii orbit to 2 m over `site` in `frames` steps, mid-morning
    /// sun in the east. Writes every frame plus mean colour per frame (to spot jumps).
    static func transition(_ r: PlanetRenderer, site: (lat: Double, lon: Double), frames: Int, fab: String,
                           outDir: URL, width: Int, height: Int) throws {
        let end = SurfaceSpikeCamera(latitudeDeg: site.lat, longitudeDeg: site.lon, heightAboveGroundM: 2,
                                     headingDeg: 90, pitchDeg: 5)
        // Start orbit over a point 25° west of the site.
        var orbit = OrbitCamera()
        orbit.altitude = 1.3
        r.surfaceSpike = SurfaceSpikeCamera(latitudeDeg: site.lat, longitudeDeg: site.lon - 25)
        r.sunDirection = r.spikeSunDirection(altitudeDeg: 30, azimuthDeg: 90) ?? r.sunDirection
        var start = end
        // TRANSITION_VERTICAL=1: straight down over the site (isolates height effects from the ground track).
        if ProcessInfo.processInfo.environment["TRANSITION_VERTICAL"] == nil { start.longitudeDeg -= 25 }
        start.heightAboveGroundM = orbit.altitude * r.spec.radiusKm * 1000
        start.pitchDeg = -90
        let dir = outDir.appendingPathComponent("SV-\(fab)-transition")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for i in 0..<frames {
            let t = Double(i) / Double(max(frames - 1, 1))
            r.surfaceSpike = PlanetRenderer.spikeTransition(from: start, to: end, t: t)
            let url = dir.appendingPathComponent(String(format: "%03d.png", i))
            try r.capturePNG(to: url, width: width, height: height, maxFrames: 120)
            let c = r.surfaceSpike!
            print(String(format: "  t=%.3f h=%10.0f m  pitch %+5.1f  sky weight %.2f", t, c.heightAboveGroundM,
                         c.pitchDeg, PlanetRenderer.spikeSkyWeight(heightAboveGroundM: c.heightAboveGroundM)))
        }
    }
}
