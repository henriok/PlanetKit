import Foundation
import Metal
import PlanetCore
import PlanetGen
@_spi(Diagnostics) import PlanetRender
import simd

// Renders reference shots for the visual review without the app UI.
// Usage: planet-shots <output-dir> [width height]
let args = CommandLine.arguments
let outDir = URL(fileURLWithPath: args.count > 1 ? args[1] : "builds/demo-shots")
let width = args.count > 3 ? Int(args[2]) ?? 1600 : 1600
let height = args.count > 3 ? Int(args[3]) ?? 1000 : 1000
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

guard let device = MTLCreateSystemDefaultDevice() else { fatalError("No Metal device") }
// PLANETKIT_CATALOGUE=<folder> registers private catalogue bodies (*.json) kept outside the repo.
if let dir = ProcessInfo.processInfo.environment["PLANETKIT_CATALOGUE"] {
    try Catalogue.load(directory: URL(fileURLWithPath: dir))
}

struct Shot {
    let name: String; let fab: String; let altitude: Double; let yaw: Double; let pitch: Double; let tilt: Double
    /// Switches on the preset's optional ring (for example the F:N impact debris ring).
    var rings = false
    /// Catalogue body whose look overrides the FAB preset (Mars, Io, ...).
    var body: String? = nil
}
let shots: [Shot] = [
    // Sun near azimuth 0.33 rad; close shots sit nearer the terminator for raking light.
    Shot(name: "A1-FAC-orbit", fab: "FAC", altitude: 1.3, yaw: 0.9, pitch: 0.25, tilt: 0),
    Shot(name: "A2-FAC-continent", fab: "FAC", altitude: 0.35, yaw: 1.1, pitch: 0.3, tilt: 0),
    Shot(name: "A3-FAC-region", fab: "FAC", altitude: 0.04, yaw: 1.35, pitch: 0.35, tilt: 0),
    Shot(name: "A4-FAC-lowflight", fab: "FAC", altitude: 0.0015, yaw: 1.35, pitch: 0.35, tilt: 1),
    Shot(name: "B1-ACA-orbit", fab: "ACA", altitude: 1.3, yaw: 1.2, pitch: 0.2, tilt: 0),
    Shot(name: "B2-ACA-close", fab: "ACA", altitude: 0.03, yaw: 1.55, pitch: 0.2, tilt: 0.6),
    Shot(name: "B3-SFA-rings", fab: "SFA", altitude: 3.5, yaw: 0.9, pitch: 0.35, tilt: 0),
    Shot(name: "B4-TFA-jupiter", fab: "TFA", altitude: 1.4, yaw: 0.9, pitch: 0.1, tilt: 0),
    // Phase 6 giants, one per class.
    Shot(name: "G1-QFA", fab: "QFA", altitude: 1.4, yaw: 0.9, pitch: 0.1, tilt: 0),
    Shot(name: "G2-RFA", fab: "RFA", altitude: 1.4, yaw: 0.9, pitch: 0.1, tilt: 0),
    Shot(name: "G3-SFA", fab: "SFA", altitude: 1.6, yaw: 0.6, pitch: 0.45, tilt: 0),
    Shot(name: "G4-TFA-spot", fab: "TFA", altitude: 0.25, yaw: 1.0, pitch: -0.3, tilt: 0),
    Shot(name: "G5-UFA", fab: "UFA", altitude: 1.4, yaw: 0.9, pitch: 0.1, tilt: 0),
    Shot(name: "G6-VFA", fab: "VFA", altitude: 1.4, yaw: 2.2, pitch: 0.1, tilt: 0),
    Shot(name: "G7-WFA", fab: "WFA", altitude: 1.4, yaw: 0.9, pitch: 0.1, tilt: 0),
    Shot(name: "G8-SFA-lowflight", fab: "SFA", altitude: 0.002, yaw: 0.6, pitch: -0.35, tilt: 1),
    // Shallow coast at a slant: seabed fades with viewing angle.
    Shot(name: "W1-FAC-coast-slant", fab: "FAC", altitude: 0.08, yaw: 0.9, pitch: 0.2, tilt: 0.9),
    // River mouth (with MOUTH=1): river, estuary and sea should read as one water.
    Shot(name: "W2-FAC-mouth", fab: "FAC", altitude: 0.015, yaw: 0, pitch: 0, tilt: 0),
    // Phase 7: night side and a city by day (CIV=1 aims at the largest city).
    Shot(name: "C1-FAC-night", fab: "FAC", altitude: 1.3, yaw: 3.6, pitch: 0.25, tilt: 0),
    Shot(name: "C2-FFC-night", fab: "FFC", altitude: 1.3, yaw: 3.6, pitch: 0.25, tilt: 0),
    Shot(name: "C3-FAC-city", fab: "FAC", altitude: 0.01, yaw: 0, pitch: 0, tilt: 0.4),
    // Protoplanets: magma ocean (Earth after Theia) and an accreting gas giant.
    Shot(name: "P1-NEA-orbit", fab: "NEA", altitude: 1.3, yaw: 2.2, pitch: 0.2, tilt: 0),
    Shot(name: "P2-OFA-orbit", fab: "OFA", altitude: 1.4, yaw: 1.6, pitch: 0.1, tilt: 0),
    Shot(name: "P3-NEA-close", fab: "NEA", altitude: 0.03, yaw: 1.9, pitch: -0.2, tilt: 0.5),
    Shot(name: "P4-NEA-debris", fab: "NEA", altitude: 4.0, yaw: 1.2, pitch: 0.4, tilt: 0, rings: true),
    // Sol bodies with their own look on top of the FAB class.
    Shot(name: "S1-Mars", fab: "EBA", altitude: 1.3, yaw: 0.9, pitch: 0.2, tilt: 0, body: "Mars"),
    Shot(name: "S2-Mars-region", fab: "EBA", altitude: 0.05, yaw: 1.2, pitch: 0.2, tilt: 0.5, body: "Mars"),
    Shot(name: "S3-Venus", fab: "EEA", altitude: 1.3, yaw: 0.9, pitch: 0.2, tilt: 0, body: "Venus"),
    Shot(name: "S4-Titan", fab: "BGA", altitude: 1.3, yaw: 0.9, pitch: 0.2, tilt: 0, body: "Titan"),
    Shot(name: "S5-Europa", fab: "CCA", altitude: 1.3, yaw: 0.9, pitch: 0.2, tilt: 0, body: "Europa"),
    Shot(name: "S6-Io", fab: "ACA", altitude: 1.3, yaw: 0.9, pitch: 0.2, tilt: 0, body: "Io"),
    Shot(name: "S7-Io-night", fab: "ACA", altitude: 1.3, yaw: 3.0, pitch: 0.2, tilt: 0, body: "Io"),
    Shot(name: "S8-Moon-maria", fab: "ACA", altitude: 1.3, yaw: 1.2, pitch: 0.2, tilt: 0, body: "Moon"),
    Shot(name: "S9-FAC-aurora", fab: "FAC", altitude: 1.0, yaw: 3.9, pitch: 1.3, tilt: 0)
]
let only = ProcessInfo.processInfo.environment["SHOT"]
// EXPORT_PLANETS=Mars,Io,... writes catalogue bodies as .planet files (Quick Look testing).
if let list = ProcessInfo.processInfo.environment["EXPORT_PLANETS"] {
    for name in list.split(separator: ",") {
        guard let e = Catalogue.entry(named: String(name)) else { continue }
        try PlanetDocument(spec: e.spec()).encoded().write(to: outDir.appendingPathComponent("\(e.name).planet"))
    }
    exit(0)
}
// FEATURE_MAPS=<.planetsystem or Galaxy Simulator JSON>: albedo maps per body (#94).
if let file = ProcessInfo.processInfo.environment["FEATURE_MAPS"] {
    try MainActor.assumeIsolated {
        try FeatureMaps.run(device: device, file: URL(fileURLWithPath: file), outDir: outDir, width: min(width, 1024))
    }
    exit(0)
}
// Final render world (#158): FINAL_WORLD=FAC,FFC bakes full-detail maps.
if let list = ProcessInfo.processInfo.environment["FINAL_WORLD"] {
    try MainActor.assumeIsolated {
        try FinalWorldMaps.run(device: device, fabs: list.split(separator: ",").map(String.init), outDir: outDir)
    }
    exit(0)
}
if let fab = ProcessInfo.processInfo.environment["FINAL_PHOTO"] {
    try MainActor.assumeIsolated { try FinalPhotoShot.run(device: device, fab: fab, outDir: outDir) }
    exit(0)
}
// Gallery (#91): GALLERY=1 renders every reference scene to <dir>/index.html.
if ProcessInfo.processInfo.environment["GALLERY"] != nil {
    try MainActor.assumeIsolated {
        let golden = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Tests/PlanetRenderTests/Golden").standardizedFileURL
        try Gallery.run(device: device, outDir: outDir, width: width, height: height, goldenDir: golden)
    }
    exit(0)
}
// Phase 4 review: REVIEW=FAC,JDC,... [REVIEW_SEEDS=10] writes a contact sheet and stats.
if let list = ProcessInfo.processInfo.environment["REVIEW"] {
    let n = Int(ProcessInfo.processInfo.environment["REVIEW_SEEDS"] ?? "10") ?? 10
    try MainActor.assumeIsolated {
        try SeedReview.run(device: device, fabs: list.split(separator: ",").map(String.init), seeds: n, outDir: outDir)
    }
    exit(0)
}
// Surface view (#4): SURFACE=1 [SURFACE_FAB=FAC] renders eye-height shots
// at noon, dusk and midnight over land, looking towards the sun's azimuth.
if ProcessInfo.processInfo.environment["SURFACE"] != nil {
    try MainActor.assumeIsolated {
        try SurfaceShots.run(device: device, fab: ProcessInfo.processInfo.environment["SURFACE_FAB"] ?? "FAC",
                                  outDir: outDir, width: width, height: height)
    }
    exit(0)
}
// Black hole lensing: BLACKHOLE=1 [BH_PRESET=isolated|gaia|cygx1|rlof] [BH_DISK=0|1]
// [BH_MASS=10] [BH_DIST=30] [BH_INCL=20]. Writes `blackhole.png` for the chosen
// setup plus a fixed reference set (disk on/off and the three companion presets).
// Star surfaces (#47): STARSURFACE=1. Writes close-ups of a Sun-like star
// (active and quiet), an M dwarf and an A star.
if ProcessInfo.processInfo.environment["STARSURFACE"] != nil {
    try MainActor.assumeIsolated {
        @MainActor func shot(_ file: String, kelvin: Float, distance: Double, activity: Double? = nil,
                             style: StarRenderStyle = .cinematic, radiusSolar: Double = 1,
                             rotationFraction: Double = 0, pitch: Double? = nil) throws {
            let s = try StarSurfaceRenderer(device: device)
            s.style = style
            s.temperatureK = kelvin
            s.surface = .typical(temperatureK: kelvin, radiusSolar: radiusSolar, seed: 7)
            s.surface.rotationFraction = rotationFraction
            if let activity { s.surface.activity = activity }
            if let pitch { s.camera.pitch = pitch }
            s.camera.distanceRadii = distance
            s.time = 12
            try s.capturePNG(to: outDir.appendingPathComponent(file), width: width, height: height)
        }
        try shot("star-sun-active.png", kelvin: 5772, distance: 4.5, activity: 1)
        try shot("star-sun-quiet.png", kelvin: 5772, distance: 4.5, activity: 0.1)
        try shot("star-sun-closeup.png", kelvin: 5772, distance: 1.5, activity: 0.8)
        try shot("star-m-dwarf.png", kelvin: 3200, distance: 4.5)
        try shot("star-a-type.png", kelvin: 9500, distance: 4.5)
        try shot("star-sun-realistic.png", kelvin: 5772, distance: 4.5, activity: 1, style: .realistic)
        // #112: fast rotators (equator-on) and giants.
        for style in [StarRenderStyle.realistic, .cinematic] {
            let tag = style == .realistic ? "realistic" : "cinematic"
            try shot("star-altair-\(tag).png", kelvin: 7700, distance: 4.5, style: style, radiusSolar: 1.8,
                     rotationFraction: 0.92, pitch: 0.05)
            try shot("star-regulus-\(tag).png", kelvin: 12_000, distance: 4.5, style: style, radiusSolar: 3.1,
                     rotationFraction: 0.95, pitch: 0.05)
            try shot("star-arcturus-\(tag).png", kelvin: 4286, distance: 4.5, style: style, radiusSolar: 25.4)
            try shot("star-red-giant-\(tag).png", kelvin: 3600, distance: 4.5, style: style, radiusSolar: 120)
        }
    }
    exit(0)
}
if ProcessInfo.processInfo.environment["BLACKHOLE"] != nil {
    try MainActor.assumeIsolated {
        let env = ProcessInfo.processInfo.environment
        func preset(_ name: String) -> BlackHoleSystemPreset {
            switch name.lowercased() {
            case "gaia", "gaiabh1": .gaiaBH1Like
            case "cygx1", "cygnus": .cygnusX1Like
            case "rlof", "overflow": .rocheOverflowLike
            case "gaiabh3", "bh3": .gaiaBH3Like
            default: .isolated
            }
        }
        @MainActor func shot(_ file: String, _ p: BlackHoleSystemPreset, distance: Double, yaw: Double, pitch: Double,
                  disk: Bool? = nil, behindOffset: Double? = nil, companion: Bool = true) throws {
            let bh = try BlackHoleRenderer(device: device)
            p.apply(to: bh)
            bh.syncRadiusToMass()
            if let disk { bh.showAccretionDisk = disk }
            bh.camera.distanceRs = distance; bh.camera.yaw = yaw; bh.camera.pitch = pitch
            if let behindOffset { bh.placeCompanionBehindHole(offsetRadians: behindOffset) }
            if !companion { bh.companion?.enabled = false }
            try bh.capturePNG(to: outDir.appendingPathComponent(file), width: width, height: height)
        }
        // The user's own setup.
        let bh = try BlackHoleRenderer(device: device)
        preset(env["BH_PRESET"] ?? "isolated").apply(to: bh)
        if let m = env["BH_MASS"].flatMap(Double.init) { bh.massSolar = m }
        bh.syncRadiusToMass()
        if env["BH_DISK"] == "0" { bh.showAccretionDisk = false }
        if env["BH_DISK"] == "1" { bh.showAccretionDisk = true }
        bh.camera.distanceRs = env["BH_DIST"].flatMap(Double.init) ?? bh.camera.distanceRs
        if let i = env["BH_INCL"].flatMap(Float.init) { bh.diskInclinationDeg = i }
        try bh.capturePNG(to: outDir.appendingPathComponent("blackhole.png"), width: width, height: height)
        // Reference set.
        try shot("bh-isolated-disk.png", .isolated, distance: 28, yaw: 0.55, pitch: 0.12, disk: true)
        try shot("bh-isolated-no-disk.png", .isolated, distance: 28, yaw: 0.55, pitch: 0.12, disk: false)
        // Gaia BH1: the companion just off the line of sight behind the hole is lensed into arcs.
        try shot("bh-gaia-lensed.png", .gaiaBH1Like, distance: 40, yaw: 0.55, pitch: 0.08, behindOffset: 0.035)
        try shot("bh-gaia-no-companion.png", .gaiaBH1Like, distance: 40, yaw: 0.55, pitch: 0.08, companion: false)
        try shot("bh-gaia-side.png", .gaiaBH1Like, distance: 40, yaw: 0.55, pitch: 0.08, behindOffset: 0.35)
        try shot("bh-cygx1.png", .cygnusX1Like, distance: 60, yaw: 0.55, pitch: 0.22, behindOffset: 0.9)
        try shot("bh-rlof-stream.png", .rocheOverflowLike, distance: 45, yaw: 0.55, pitch: 0.45, behindOffset: 1.4)
        // Gaia BH3: e = 0.73, companion near periapsis and lensed.
        try shot("bh-gaia3-eccentric.png", .gaiaBH3Like, distance: 70, yaw: 0.55, pitch: 0.15, behindOffset: 0.06)
    }
    exit(0)
}
for shot in shots where only == nil || shot.name.hasPrefix(only!) {
    let seed = ProcessInfo.processInfo.environment["SEED"].flatMap { UInt64($0, radix: 16) } ?? 0x5EED
    var spec = PlanetSpec.preset(FABCode(ProcessInfo.processInfo.environment["FAB"] ?? shot.fab)!, seed: seed)
    if let b = shot.body, let e = Catalogue.entry(named: b) { spec = e.spec() }
    if shot.fab == "SFA" { spec.axialTiltDeg = 22 }
    if shot.rings && ProcessInfo.processInfo.environment["NO_RINGS"] == nil { spec.hasRings = true; spec.axialTiltDeg = 18 }
    // Debug: inspect the ground without clouds or air.
    if ProcessInfo.processInfo.environment["NO_CLOUDS"] != nil { spec.cloudCoverage = 0 }
    if ProcessInfo.processInfo.environment["NO_AIR"] != nil { spec.atmosphereDensity = 0 }
    if let km = ProcessInfo.processInfo.environment["MOUNTAINS"].flatMap(Float.init) { spec.mountainHeightKm = km }
    let renderer = try PlanetRenderer(device: device, spec: spec)
    try renderer.prepareOffscreen()
    renderer.camera.altitude = shot.altitude
    renderer.camera.yaw = shot.yaw
    renderer.camera.pitch = shot.pitch
    renderer.camera.horizonTilt = shot.tilt
    // Debug: override the camera angles (framing studies).
    if let v = ProcessInfo.processInfo.environment["YAW"].flatMap(Double.init) { renderer.camera.yaw = v }
    if let v = ProcessInfo.processInfo.environment["PITCH"].flatMap(Double.init) { renderer.camera.pitch = v }
    if let v = ProcessInfo.processInfo.environment["ALT"].flatMap(Double.init) { renderer.camera.altitude = v }
    if let v = ProcessInfo.processInfo.environment["TILT"].flatMap(Double.init) { renderer.camera.horizonTilt = v }
    renderer.spinSpeed = 0
    if let d = ProcessInfo.processInfo.environment["WEATHER_DAYS"].flatMap(Double.init) { renderer.weatherDays = d }
    if let q = ProcessInfo.processInfo.environment["QUALITY"].flatMap(RenderQuality.init(rawValue:)) { renderer.quality = q }
    if let f = ProcessInfo.processInfo.environment["GRAZING"].flatMap(Double.init) { renderer.grazingDetailFloor = f }
    if let f = ProcessInfo.processInfo.environment["CLOUD_DETAIL"].flatMap(Double.init) { renderer.cloudDetailFactor = f }
    // Debug: orientation guides and a free vertical drag (points) to look over a pole.
    if ProcessInfo.processInfo.environment["GUIDES"] != nil { renderer.showGuides = true }
    if let dy = ProcessInfo.processInfo.environment["DRAG_DY"].flatMap(Double.init) {
        renderer.camera.drag(dx: 0, dy: dy, k: 0.004)
    }
    // Debug: place the camera over the highest of many sampled points (tall-peak clipping).
    if ProcessInfo.processInfo.environment["PEAK"] != nil {
        // Fibonacci sphere: deterministic, even coverage.
        let n = 200_000
        let dirs = (0..<n).map { i -> SIMD3<Float> in
            let y = 1 - 2 * (Float(i) + 0.5) / Float(n), r = (1 - y * y).squareRoot()
            let a = Float(i) * 2.399963
            return SIMD3(r * cos(a), y, r * sin(a))
        }
        let h = renderer.terrainHeights(at: dirs, octaves: 6)
        let i = h.indices.max { h[$0] < h[$1] }!
        // Peak direction in the planet frame; spin is 0, so only the axial tilt applies.
        let t = Double(spec.axialTiltDeg) * .pi / 180
        let d = SIMD3<Double>(dirs[i])
        let w = SIMD3(d.x * cos(t) - d.y * sin(t), d.x * sin(t) + d.y * cos(t), d.z)
        renderer.camera.resetOrientation()
        renderer.camera.pitch = asin(w.y); renderer.camera.yaw = atan2(w.z, w.x)
        // Step a little off the summit so slopes rise around the camera.
        renderer.camera.drag(dx: 0, dy: Double(ProcessInfo.processInfo.environment["PEAK_DY"] ?? "0") ?? 0, k: 0.004 * 0.01)
        print("peak h=\(h[i]) scaled km=\(h[i] * spec.mountainHeightKm)")
    }
    let start = Date()
    // Debug: place the camera over the mouth of the largest river (river/sea junction).
    if ProcessInfo.processInfo.environment["MOUTH"] != nil {
        let f = renderer.computeGlobalFields(n: 192)
        let mouths = f.river.indices.filter { c in
            guard f.river[c] > 0, f.heights[c] > f.seaLevel, f.climate.temperature[c] > 8 else { return false }
            let d = Int(f.hydrology.downstream[c]); return d >= 0 && f.heights[d] <= f.seaLevel
        }
        if let c = mouths.max(by: { f.hydrology.accumulation[$0] < f.hydrology.accumulation[$1] }) {
            let t = Double(spec.axialTiltDeg) * .pi / 180
            let d = f.grid.direction(c)
            let w = SIMD3(d.x * cos(t) - d.y * sin(t), d.x * sin(t) + d.y * cos(t), d.z)
            renderer.camera.resetOrientation()
            renderer.camera.pitch = asin(w.y); renderer.camera.yaw = atan2(w.z, w.x)
            renderer.camera.drag(dx: 0, dy: Double(ProcessInfo.processInfo.environment["MOUTH_DY"] ?? "0") ?? 0, k: 0.004 * 0.01)
            print("mouth cell \(c) acc=\(f.hydrology.accumulation[c])")
        }
    }
    // Debug: civilisation statistics.
    if ProcessInfo.processInfo.environment["CIV"] != nil {
        let f = renderer.computeGlobalFields(n: 192)
        let s = f.settlements
        let land = f.heights.indices.filter { f.heights[$0] > f.seaLevel }.count
        let settled = s.density.filter { $0 > 0.05 }.count
        print(String(format: "civ: cities=%d roads=%d settled=%.1f%% of land, coastal cities=%d, sim %.2fs",
                     s.cities.count, s.roads.count, Double(settled) / Double(max(land, 1)) * 100,
                     s.cities.filter(\.coastal).count, f.seconds))
        // Point the camera at the largest city (CITY=k: the k-th largest;
        // CITY_SETTING=desert|cold|hill|inland|forest: the largest such city).
        var pick = Int(ProcessInfo.processInfo.environment["CITY"] ?? "0") ?? 0
        if let want = ProcessInfo.processInfo.environment["CITY_SETTING"] {
            let nbs = f.grid.neighbours()
            func slope(_ c: Int) -> Float { (0..<8).map { abs(f.heights[Int(nbs[c * 8 + $0])] - f.heights[c]) * f.kmPerUnit }.max() ?? 0 }
            let ok: (Settlements.City) -> Bool = { c in
                let t = f.climate.temperature[c.cell], r = f.climate.rain[c.cell] + f.wetness[c.cell]
                switch want {
                case "desert": return r < 0.25 && t > 12
                case "cold": return t < 3
                case "hill": return slope(c.cell) > 0.35
                case "forest": return r > 0.75 && !c.coastal
                default: return !c.coastal
                }
            }
            pick = s.cities.firstIndex(where: ok) ?? 0
        }
        if pick < s.cities.count {
            let c = s.cities[pick]
            let d0 = c.direction
            print(String(format: "civ: city #%d size %.2f lat %.2f lon %.2f T %.1f°C rain %.2f km %.2f coastal %@",
                         pick, c.size, asin(d0.y) * 180 / .pi, atan2(d0.z, d0.x) * 180 / .pi,
                         f.climate.temperature[c.cell], f.climate.rain[c.cell],
                         (f.heights[c.cell] - f.seaLevel) * f.kmPerUnit, c.coastal ? "yes" : "no"))
            let t = Double(spec.axialTiltDeg) * .pi / 180
            let d = c.direction
            let w = SIMD3(d.x * cos(t) - d.y * sin(t), d.x * sin(t) + d.y * cos(t), d.z)
            renderer.camera.resetOrientation()
            renderer.camera.pitch = asin(w.y); renderer.camera.yaw = atan2(w.z, w.x)
            if ProcessInfo.processInfo.environment["NIGHT"] != nil {
                // Sun behind the planet, slightly off-axis: a thin crescent of day.
                let cam = simd_normalize(renderer.camera.position)
                renderer.sunDirection = simd_normalize(-cam + SIMD3(0.25, 0.1, 0) - simd_dot(SIMD3(0.25, 0.1, 0), cam) * cam)
            }
        }
        if ProcessInfo.processInfo.environment["NO_CIV"] != nil { renderer.spec.population = 0 }
        let sz = s.cities.map(\.size)
        print("civ: sizes top10", sz.prefix(10).map { String(format: "%.2f", $0) }.joined(separator: " "),
              "| >0.3:", sz.filter { $0 > 0.3 }.count, ">0.1:", sz.filter { $0 > 0.1 }.count, "<0.03:", sz.filter { $0 < 0.03 }.count,
              String(format: "| developed>0.5: %.0f%% of land", Double(s.region.filter { $0 > 0.5 }.count) * 100 / Double(max(land, 1))))
        print(String(format: "civ: urban>0.1 %d cells, >0.5 %d cells", s.urban.filter { $0 > 0.1 }.count, s.urban.filter { $0 > 0.5 }.count))
        // Shape of the ten largest cities: cells above 0.1 within reach, and
        // elongation (major/minor axis in the tangent plane; a disc gives ~1).
        var elong: [String] = []
        for city in s.cities.prefix(10) {
            let c0 = city.direction
            let e1 = simd_normalize(simd_cross(c0, abs(c0.y) < 0.9 ? SIMD3(0, 1, 0) : SIMD3(1, 0, 0)))
            let e2 = simd_cross(c0, e1)
            var sxx = 0.0, syy = 0.0, sxy = 0.0, w = 0.0, cells = 0
            for c in s.urban.indices where s.urban[c] > 0.1 {
                let d = f.grid.direction(c)
                guard simd_dot(d, c0) > cos(0.1) else { continue }
                let x = simd_dot(d - c0, e1), y = simd_dot(d - c0, e2), u = Double(s.urban[c])
                sxx += u * x * x; syy += u * y * y; sxy += u * x * y; w += u; cells += 1
            }
            guard w > 0 else { continue }
            let tr = (sxx + syy) / w, det = (sxx * syy - sxy * sxy) / (w * w)
            let l1 = tr / 2 + (tr * tr / 4 - det).squareRoot(), l2 = max(tr / 2 - (tr * tr / 4 - det).squareRoot(), 1e-12)
            elong.append(String(format: "%d:%.1f", cells, (l1 / l2).squareRoot()))
        }
        print("civ: top10 cells:elongation", elong.joined(separator: " "))
        // Each big city alone: built-up cells, and fill = cells / disc of its
        // farthest reach (a disc gives ~1, fingers and lobes much less).
        let nb = f.grid.neighbours()
        let landMask = f.heights.indices.map { f.heights[$0] > f.seaLevel && f.lake[$0] < -1e8 }
        let coastMask = f.heights.indices.map { c in landMask[c] && (0..<8).contains { !landMask[Int(nb[c * 8 + $0])] } }
        let roadSet = Set(s.roads.map { Int64(min($0.0, $0.1)) << 32 | Int64(max($0.0, $0.1)) })
        let cellRad = 2.0 / Double(f.grid.n)
        var fills: [String] = []
        for city in s.cities.prefix(8) {
            let u1 = Settlements.urbanShare(cities: [city], grid: f.grid, heights: f.heights, land: landMask, coastal: coastMask,
                                            river: f.river, nb: nb, kmPerUnit: f.kmPerUnit, roads: roadSet)
            let cells = u1.indices.filter { u1[$0] > 0.1 }
            var reach = 0.0
            for c in cells { reach = max(reach, acos(min(1, simd_dot(f.grid.direction(c), city.direction))) / cellRad) }
            let disc = Double.pi * (reach + 0.5) * (reach + 0.5)
            fills.append(String(format: "%d/%.2f", cells.count, Double(cells.count) / max(disc, 1)))
        }
        print("civ: top8 cells/fill", fills.joined(separator: " "))
        // City centres (packed for the GPU).
        let centres = PlanetRenderer.cityCentres(f)
        print("civ: centre cells \(centres.filter { $0.w != 0 }.count), coastal \(centres.filter { $0.w < 0 }.count)")
    }
    if ProcessInfo.processInfo.environment["DEBUG"] != nil {
        print(renderer.debugSummary)
        try renderer.writeAlbedoMap(to: outDir.appendingPathComponent("\(shot.name)-map.png"))
    }
    let url = outDir.appendingPathComponent("\(shot.name).png")
    // Debug: global-layer map (heights, rivers) and drainage statistics.
    if ProcessInfo.processInfo.environment["GLOBAL"] != nil {
        let t0 = Date()
        let n = Int(ProcessInfo.processInfo.environment["GLOBAL_N"] ?? "256") ?? 256
        let f = renderer.computeGlobalFields(n: n)
        let dt = Date().timeIntervalSince(t0)
        try GlobalMap.write(f, to: outDir.appendingPathComponent("\(shot.name)-global.png"))
        let land = f.heights.indices.filter { f.heights[$0] > f.seaLevel }
        let filled = land.filter { f.hydrology.filled[$0] - f.heights[$0] > 1e-4 }.count
        let maxAcc = land.map { f.hydrology.accumulation[$0] }.max() ?? 0
        do {
            let landIdx = f.rawHeights.indices.filter { f.rawHeights[$0] > f.seaLevel }
            let nearRaw = landIdx.filter { f.rawHeights[$0] - f.seaLevel < 0.03 }.count
            let nearEro = landIdx.filter { f.heights[$0] - f.seaLevel < 0.03 }.count
            let dh = landIdx.map { f.heights[$0] - f.rawHeights[$0] }
            print(String(format: "erosion: lowland (<0.03 above sea) raw %.1f%% eroded %.1f%%, dh min %.3f mean %.4f",
                         Double(nearRaw) / Double(landIdx.count) * 100, Double(nearEro) / Double(landIdx.count) * 100,
                         dh.min() ?? 0, dh.reduce(0, +) / Float(max(dh.count, 1))))
        }
        do {
            let rc = f.river.indices.filter { f.river[$0] > 0 }
            let withDown = rc.filter { f.hydrology.downstream[$0] >= 0 }.count
            // Confluences: river cells with two or more river cells flowing in.
            var inflow = [Int](repeating: 0, count: f.river.count)
            for c in rc { let d = Int(f.hydrology.downstream[c]); if d >= 0 && f.river[d] > 0 { inflow[d] += 1 } }
            let conf = inflow.filter { $0 >= 2 }.count
            let thin = rc.filter { f.river[$0] < 0.4 }.count
            let heads = rc.filter { inflow[$0] == 0 }.count
            let mouths = rc.filter { let d = Int(f.hydrology.downstream[$0]); return d < 0 || f.river[d] == 0 }.count
            // Land drainage pattern: mean number of upstream land neighbours per land cell.
            var upN = [Int](repeating: 0, count: f.river.count)
            for c in f.heights.indices where f.heights[c] > f.seaLevel { let d = Int(f.hydrology.downstream[c]); if d >= 0 { upN[d] += 1 } }
            let land = f.heights.indices.filter { f.heights[$0] > f.seaLevel }
            let multi = land.filter { upN[$0] >= 2 }.count
            do {
                let land = f.heights.indices.filter { f.heights[$0] > f.seaLevel }
                let depth = land.map { f.hydrology.filled[$0] - f.heights[$0] }
                for t: Float in [1e-4, 1e-3, 5e-3, 1e-2, 3e-2] {
                    print(String(format: "lake depth > %.4f: %.1f%% of land", t, Double(depth.filter { $0 > t }.count) / Double(land.count) * 100))
                }
                let inLake = rc.filter { f.hydrology.filled[$0] - f.heights[$0] > 1e-4 }.count
                print("river cells inside filled depressions: \(inLake) of \(rc.count)")
                // Every drawn river must end in the ocean, a lake, or a drawn river.
                var deadEnds = 0
                for c in rc {
                    let d = Int(f.hydrology.downstream[c])
                    if d < 0 || f.heights[d] <= f.seaLevel || f.river[d] > 0 || f.lake[d] > -1e8 { continue }
                    deadEnds += 1
                }
                let lakeCells = f.lake.filter { $0 > -1e8 }.count
                print("lakes \(lakeCells) cells (\(String(format: "%.1f", Double(lakeCells) / Double(land.count) * 100))% of land), dead-end river cells \(deadEnds)")
            }
            print("heads \(heads) mouths \(mouths); land cells with >=2 inflows \(multi) of \(land.count)")
            print("river cells \(rc.count) of \(f.river.count) (\(withDown) drain), confluences \(conf), thin \(thin)")
        }
        var hist: [String: Int] = [:]
        for b in f.biomes where b != .ocean { hist[b.name, default: 0] += 1 }
        let landN = Double(max(f.biomes.filter { $0 != .ocean }.count, 1))
        print(hist.sorted { $0.value > $1.value }.map { String(format: "%@ %.0f%%", $0.key, Double($0.value) / landN * 100) }.joined(separator: ", "))
        let t = f.climate.temperature
        print(String(format: "temp min %.0f max %.0f mean %.1f °C, global fields %.2fs", t.min()!, t.max()!, t.reduce(0, +) / Float(t.count), f.seconds))
        print(String(format: "%@ global n=%d  %.2fs  land %.1f%%  lake cells %.1f%% of land  largest basin %.1f%% of land",
                     shot.name, n, dt, Double(land.count) / Double(f.grid.cellCount) * 100,
                     Double(filled) / Double(max(land.count, 1)) * 100, Double(maxAcc) / Double(max(land.count, 1)) * 100))
        continue
    }
    // Debug: fast pan in real time; reports how many patches show coarse stand-ins.
    if let n = ProcessInfo.processInfo.environment["PAN_FRAMES"].flatMap(Int.init) {
        if let g = ProcessInfo.processInfo.environment["GEN_PER_FRAME"].flatMap(Int.init) { renderer.maxPatchGenerationsPerFrame = g }
        try renderer.capturePNG(to: url, width: width, height: height) // converge at the start
        let speed = Double(ProcessInfo.processInfo.environment["PAN_SPEED"] ?? "40") ?? 40
        let res = try renderer.simulateMove(width: width, height: height, frames: n) { cam, _ in
            cam.drag(dx: speed, dy: 0, k: 0.004 * min(1.0, cam.altitude * 2 + 0.002))
        }
        let fb = res.map(\.0), def = res.map(\.1), sw = res.map(\.2)
        let bad = fb.filter { $0 > 0 }.count
        print(String(format: "%@ pan: frames with stand-ins %d/%d, mean stand-ins %.1f, mean missing levels %.1f, screen-weighted %.2f",
                     shot.name, bad, n, Double(fb.reduce(0, +)) / Double(n), Double(def.reduce(0, +)) / Double(n), sw.reduce(0, +) / Double(n)))
        let ms = renderer.lastMoveFrameMs.sorted()
        print(String(format: "  render GPU ms: median %.1f  p95 %.1f  max %.1f", ms[ms.count / 2], ms[Int(Double(ms.count) * 0.95)], ms.last ?? 0))
        continue
    }
    // Debug: slow zoom sequence for popping analysis (consecutive frames are diffed).
    if let n = ProcessInfo.processInfo.environment["ZOOM_FRAMES"].flatMap(Int.init) {
        renderer.geomorph = ProcessInfo.processInfo.environment["NO_MORPH"] == nil
        let a0 = renderer.camera.altitude
        for i in 0..<n {
            renderer.camera.altitude = a0 * pow(0.985, Double(i))
            try renderer.capturePNG(to: outDir.appendingPathComponent(String(format: "%@-z%03d.png", shot.name, i)),
                                    width: width, height: height)
        }
        continue
    }
    // BLOOM=off|low|high (#24) for image and GPU timing comparisons; default high.
    if let q = ProcessInfo.processInfo.environment["BLOOM"].flatMap(PresentationSettings.Quality.init(rawValue:)) {
        renderer.presentation = q == .off ? .off : PresentationSettings(quality: q)
    }
    try renderer.capturePNG(to: url, width: width, height: height)
    let t0 = Date()
    let frameMs = try renderer.benchmark(width: width, height: height, frames: 30)
    print(String(format: "%@  patches=%d clouds=%d  converge=%.1fs  frame=%.1fms (%.0f fps)",
                 shot.name, renderer.patchCount, renderer.cloudPatchCount, t0.timeIntervalSince(start), frameMs, 1000 / frameMs))
}
