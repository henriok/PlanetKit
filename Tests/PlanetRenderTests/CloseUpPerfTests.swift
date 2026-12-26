import CoreGraphics
import Foundation
import Metal
@_spi(Diagnostics) @testable import PlanetRender
import PlanetCore
import Testing

/// Close-up frame cost at PlanetGen's window size (#141). Prints GPU ms per
/// quality level; the budget is 30 fps on M1 with room for the host.
@MainActor struct CloseUpPerfTests {
    static let w = 1425, h = 845

    static func gpuMs(_ device: MTLDevice, _ queue: MTLCommandQueue,
                      _ encode: (MTLCommandBuffer, MTLRenderPassDescriptor) throws -> Void) throws -> Double {
        _ = try captureFrames(device: device, queue: queue, width: w, height: h, encode: encode)  // warm up
        return try captureFrames(device: device, queue: queue, width: w, height: h, frames: 6, encode: encode).1
    }

    @Test func closeUpCostPerLevel() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let queue = try device.makeQueue()
        let size = CGSize(width: Self.w, height: Self.h)
        let disk = try ProtoplanetaryDiskRenderer(device: device)
        disk.disk = .hlTauri
        let ns = try NeutronStarRenderer(device: device)
        let cb = try CloseBinaryRenderer(device: device)
        var lines: [String] = []
        var diskMs: [RenderQuality: Double] = [:]
        for q in RenderQuality.allCases {
            disk.quality = q; ns.quality = q; cb.quality = q
            let d = try Self.gpuMs(device, queue) { cmd, pass in
                try disk.encodeHDR(cmd: cmd, destination: pass, format: .bgra8Unorm_srgb, samples: 1, size: size, tonemap: true)
            }
            let n = try Self.gpuMs(device, queue) { cmd, pass in
                try ns.encodeHDR(cmd: cmd, destination: pass, format: .bgra8Unorm_srgb, samples: 1, size: size, tonemap: true)
            }
            let c = try Self.gpuMs(device, queue) { cmd, pass in
                try cb.encodeHDR(cmd: cmd, destination: pass, format: .bgra8Unorm_srgb, samples: 1, size: size, tonemap: true)
            }
            diskMs[q] = d
            lines.append(String(format: "%@: disk %.1f ms, neutron star %.1f ms, close binary %.1f ms", q.rawValue, d, n, c))
        }
        print("CLOSE-UP GPU (\(Self.w)×\(Self.h))\n" + lines.joined(separator: "\n"))
        #expect(diskMs[.battery]! < diskMs[.high]!)
    }
}
