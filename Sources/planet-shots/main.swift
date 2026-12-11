import Foundation
import Metal
import PlanetCore
import PlanetRender

// Renders reference shots for the visual review without the app UI.
// Usage: planet-shots <output-dir> [width height]
let args = CommandLine.arguments
let outDir = URL(fileURLWithPath: args.count > 1 ? args[1] : "builds/demo-shots")
let width = args.count > 3 ? Int(args[2]) ?? 1600 : 1600
let height = args.count > 3 ? Int(args[3]) ?? 1000 : 1000
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

guard let device = MTLCreateSystemDefaultDevice() else { fatalError("No Metal device") }

struct Shot { let name: String; let fab: String; let altitude: Double; let yaw: Double; let pitch: Double; let tilt: Double }
let shots: [Shot] = [
    // Sun near azimuth 0.33 rad; close shots sit nearer the terminator for raking light.
    Shot(name: "A1-FAC-orbit", fab: "FAC", altitude: 1.3, yaw: 0.9, pitch: 0.25, tilt: 0),
    Shot(name: "A2-FAC-continent", fab: "FAC", altitude: 0.35, yaw: 1.1, pitch: 0.3, tilt: 0),
    Shot(name: "A3-FAC-region", fab: "FAC", altitude: 0.04, yaw: 1.35, pitch: 0.35, tilt: 0),
    Shot(name: "A4-FAC-lowflight", fab: "FAC", altitude: 0.0015, yaw: 1.35, pitch: 0.35, tilt: 1),
    Shot(name: "B1-ACA-orbit", fab: "ACA", altitude: 1.3, yaw: 1.2, pitch: 0.2, tilt: 0),
    Shot(name: "B2-ACA-close", fab: "ACA", altitude: 0.03, yaw: 1.55, pitch: 0.2, tilt: 0.6),
    Shot(name: "B3-SFA-rings", fab: "SFA", altitude: 3.5, yaw: 0.9, pitch: 0.35, tilt: 0),
    Shot(name: "B4-TFA-jupiter", fab: "TFA", altitude: 1.4, yaw: 0.9, pitch: 0.1, tilt: 0)
]
let only = ProcessInfo.processInfo.environment["SHOT"]
for shot in shots where only == nil || shot.name.hasPrefix(only!) {
    var spec = PlanetSpec.preset(FABCode(shot.fab)!, seed: 0x5EED)
    if shot.fab == "SFA" { spec.axialTiltDeg = 22 }
    // Debug: inspect the ground without clouds or air.
    if ProcessInfo.processInfo.environment["NO_CLOUDS"] != nil { spec.cloudCoverage = 0 }
    if ProcessInfo.processInfo.environment["NO_AIR"] != nil { spec.atmosphereDensity = 0 }
    let renderer = try PlanetRenderer(device: device, spec: spec)
    try renderer.prepareOffscreen()
    renderer.camera.altitude = shot.altitude
    renderer.camera.yaw = shot.yaw
    renderer.camera.pitch = shot.pitch
    renderer.camera.horizonTilt = shot.tilt
    renderer.spinSpeed = 0
    // Debug: orientation guides and a free vertical drag (points) to look over a pole.
    if ProcessInfo.processInfo.environment["GUIDES"] != nil { renderer.showGuides = true }
    if let dy = ProcessInfo.processInfo.environment["DRAG_DY"].flatMap(Double.init) {
        renderer.camera.drag(dx: 0, dy: dy, k: 0.004)
    }
    let start = Date()
    if ProcessInfo.processInfo.environment["DEBUG"] != nil {
        print(renderer.debugSummary)
        try renderer.writeAlbedoMap(to: outDir.appendingPathComponent("\(shot.name)-map.png"))
    }
    let url = outDir.appendingPathComponent("\(shot.name).png")
    try renderer.capturePNG(to: url, width: width, height: height)
    let t0 = Date()
    let frameMs = try renderer.benchmark(width: width, height: height, frames: 30)
    print(String(format: "%@  patches=%d  converge=%.1fs  frame=%.1fms (%.0f fps)",
                 shot.name, renderer.patchCount, t0.timeIntervalSince(start), frameMs, 1000 / frameMs))
}
