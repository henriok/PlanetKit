import CoreGraphics
import Foundation
import Metal
@testable import PlanetRender
import PlanetCore
import Testing

/// Nebula frame cost per preset (#148). PlanetGen's adaptive view falls to
/// half scale (713×423) before giving up; `.high` should hold 30 fps there
/// on an M1, so each preset gets a GPU budget of 25 ms at that size
/// (about 20 ms measured; was 40–55 ms for Cas A, Veil and Crab).
@MainActor struct NebulaPerfTests {
    @Test func everyPresetFitsTheHighBudget() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let queue = try device.makeQueue()
        let (w, h) = (713, 423)
        let size = CGSize(width: w, height: h)
        let r = try NebulaRenderer(device: device)
        var lines: [String] = []
        var worst = 0.0
        for n in Nebula.allPresets {
            r.nebula = n
            var row = n.name
            for q in [RenderQuality.battery, .high] {
                r.quality = q
                let encode: (MTLCommandBuffer, MTLRenderPassDescriptor) throws -> Void = { cmd, pass in
                    try r.encodeHDR(cmd: cmd, destination: pass, format: .bgra8Unorm_srgb, samples: 1, size: size, tonemap: true)
                }
                _ = try captureFrames(device: device, queue: queue, width: w, height: h, encode: encode)
                let ms = try captureFrames(device: device, queue: queue, width: w, height: h, frames: 6, encode: encode).1
                row += String(format: "  %@ %.1f ms", q.rawValue, ms)
                if q == .high { worst = max(worst, ms) }
            }
            lines.append(row)
        }
        print("NEBULA GPU (\(w)×\(h))\n" + lines.joined(separator: "\n"))
        #expect(worst < PerfBudget.ms(25), "slowest nebula on .high: \(worst) ms")
    }
}
