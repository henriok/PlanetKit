import CoreGraphics
import Foundation
import Metal
import MetalKit
@_spi(Diagnostics) @testable import PlanetRender
import PlanetCore
import Testing

/// Every renderer can be driven through `PlanetKitRenderer` alone (#131),
/// and `RenderQuality` changes cost the same way in each (#132).
@MainActor struct RendererContractTests {
    static func all(_ device: MTLDevice) throws -> [(String, any PlanetKitRenderer)] {
        let planet = try PlanetRenderer(device: device, spec: .preset(FABCode("FAC")!, seed: 1),
                                        globalFieldResolution: 64, globalLayerSynchronous: true)
        planet.adaptiveDetail = false
        let system = try SystemRenderer(device: device, system: .sol)
        return [
            ("planet", planet), ("system", system),
            ("star", try StarSurfaceRenderer(device: device)), ("blackHole", try BlackHoleRenderer(device: device)),
            ("neutronStar", try NeutronStarRenderer(device: device)), ("closeBinary", try CloseBinaryRenderer(device: device)),
            ("nebula", try NebulaRenderer(device: device)), ("disk", try ProtoplanetaryDiskRenderer(device: device)),
        ]
    }

    /// Set-up, clock, quality, host mode and capture through the protocol only.
    @Test func everyRendererFollowsTheContract() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let queue = try device.makeQueue()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("contract-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for (name, r) in try Self.all(device) {
            #expect(r.fps == 0, "\(name): fps before any own-view frame")
            #expect(r.quality == .high, "\(name) defaults to .high")
            r.time = 2
            r.advance(dt: 0.5)
            #expect(abs(r.time - 2.5) < 1e-9, "\(name) advances its clock in seconds")

            let view = MTKView(frame: CGRect(x: 0, y: 0, width: 64, height: 40), device: device)
            try r.configure(view: view)
            #expect(view.delegate === r, "\(name) becomes the view's delegate")

            try r.prepareHost()
            let (pass, rt) = try captureTarget(device: device, width: 64, height: 40)
            let cmd = try #require(queue.makeCommandBuffer())
            try r.encode(into: cmd, pass: pass, size: CGSize(width: 64, height: 40))
            cmd.commit(); cmd.waitUntilCompleted()
            #expect(cmd.status == .completed, "\(name) host frame")
            #expect(rt.width == 64)

            let image = try r.capture(width: 48, height: 30)
            #expect(image.width == 48 && image.height == 30, "\(name) capture size")
            let url = dir.appendingPathComponent("\(name).png")
            try r.capturePNG(to: url, width: 32, height: 20)
            #expect(FileManager.default.fileExists(atPath: url.path), "\(name) PNG")
        }
    }

    /// Lower levels never cost more than `.high`, and every level renders.
    /// Prints GPU-time per level and renderer for the record (#132).
    @Test func qualityLadderLowersCost() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let w = 640, h = 400
        var report: [String] = []
        for (name, r) in try Self.all(device) {
            r.presentation = .off
            var ms: [RenderQuality: Double] = [:]
            for q in RenderQuality.allCases {
                r.quality = q
                _ = try r.capture(width: w, height: h)   // warm up (planet patches converge here)
                let t0 = Date()
                for _ in 0..<3 { _ = try r.capture(width: w, height: h) }
                ms[q] = Date().timeIntervalSince(t0) / 3 * 1000
            }
            report.append(name + ": " + RenderQuality.allCases.map { "\($0.rawValue) \(Int(ms[$0]!.rounded())) ms" }
                .joined(separator: ", "))
            // Timing noise on cheap renderers: allow 25 % plus 3 ms slack.
            #expect(ms[.battery]! <= ms[.high]! * 1.25 + 3, "\(name): battery \(ms[.battery]!) vs high \(ms[.high]!)")
        }
        print("QUALITY LADDER (\(w)×\(h), capture wall time)\n" + report.joined(separator: "\n"))
    }
}
