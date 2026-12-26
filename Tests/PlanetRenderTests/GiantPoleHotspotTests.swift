import Foundation
import Metal
import Testing
@testable import PlanetCore
@_spi(Diagnostics) @testable import PlanetRender

/// #34: pole vertices of gas/ice giants hit atan2(0, 0), which is NaN under
/// Metal fast math. The giant colour became fp16-max at the pole, and bloom
/// spread that single point into a large white blob.
@Suite @MainActor struct GiantPoleHotspotTests {
    @Test(arguments: ["TFA", "SFA", "UFA", "QFA"])
    func giantPolesStayFinite(fab: String) throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let r = try PlanetRenderer(device: device, spec: .preset(try #require(FABCode(fab))))
        try r.prepareOffscreen()
        r.skippedPasses = [.sun, .stars]
        for pitch in [1.4, -1.4, 1.5, -1.5] {
            r.camera = OrbitCamera(); r.camera.altitude = 0.48; r.camera.pitch = pitch
            _ = try r.captureImage(width: 480, height: 300, maxFrames: 4)
            let peak = try hdrPeak(r)
            #expect(peak < 20, "\(fab) pitch \(pitch): HDR peak \(peak)")
        }
    }

    /// Largest channel in the resolved linear HDR scene; non-finite counts as infinite.
    private func hdrPeak(_ r: PlanetRenderer) throws -> Float {
        let t = try #require(r.post?.resolved)
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: t.pixelFormat, width: t.width,
                                                         height: t.height, mipmapped: false)
        d.storageMode = .shared
        let dst = try #require(r.device.makeTexture(descriptor: d))
        let cmd = try #require(r.device.makeCommandQueue()?.makeCommandBuffer())
        let blit = try #require(cmd.makeBlitCommandEncoder())
        blit.copy(from: t, to: dst); blit.endEncoding(); cmd.commit(); cmd.waitUntilCompleted()
        var px = [Float16](repeating: 0, count: t.width * t.height * 4)
        dst.getBytes(&px, bytesPerRow: t.width * 8, from: MTLRegionMake2D(0, 0, t.width, t.height), mipmapLevel: 0)
        var peak: Float = 0
        for i in 0..<(t.width * t.height) {
            for c in 0..<3 {
                let v = Float(px[i * 4 + c])
                peak = max(peak, v.isFinite ? v : .infinity)
            }
        }
        return peak
    }
}
