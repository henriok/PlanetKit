import CoreGraphics
import Foundation
import Metal
@testable import PlanetRender
import PlanetCore
import Testing

/// Close binary frame cost per preset at PlanetGen's window size (#147).
/// `.high` should hold 60 fps on an M1 for every pair (budget 12 ms), and
/// `.battery` must be cheaper than `.high`.
@MainActor struct CloseBinaryPerfTests {
    static let presets: [(String, CloseBinary)] = [
        ("wUMa", .wUMa), ("awUMa", .awUMa), ("algol", .algolRoche), ("betaLyrae", .betaLyrae), ("spica", .spica),
    ]

    @Test func everyPresetFitsTheBudget() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let queue = try device.makeQueue()
        let (w, h) = (1425, 845)
        let size = CGSize(width: w, height: h)
        let r = try CloseBinaryRenderer(device: device)
        let shots = ProcessInfo.processInfo.environment["BINARY_SHOTS"].map { URL(fileURLWithPath: $0) }
        var lines: [String] = []
        var worst = 0.0
        for (name, b) in Self.presets {
            r.binary = b
            var row = name
            var ms: [RenderQuality: Double] = [:]
            for q in [RenderQuality.battery, .high] {
                r.quality = q
                let encode: (MTLCommandBuffer, MTLRenderPassDescriptor) throws -> Void = { cmd, pass in
                    try r.encodeHDR(cmd: cmd, destination: pass, format: .bgra8Unorm_srgb, samples: 1, size: size, tonemap: true)
                }
                _ = try captureFrames(device: device, queue: queue, width: w, height: h, encode: encode)
                let (image, t) = try captureFrames(device: device, queue: queue, width: w, height: h, frames: 6, encode: encode)
                ms[q] = t
                row += String(format: "  %@ %.1f ms", q.rawValue, t)
                if let shots {
                    try writePNG(image, to: shots.appendingPathComponent("cb-\(name)-\(q.rawValue).png"))
                }
            }
            worst = max(worst, ms[.high]!)
            #expect(ms[.battery]! < ms[.high]!, "\(name): battery is not cheaper")
            lines.append(row)
        }
        print("CLOSE BINARY GPU (\(w)×\(h))\n" + lines.joined(separator: "\n"))
        #expect(worst < PerfBudget.ms(12), "slowest close binary on .high: \(worst) ms")
    }
}
