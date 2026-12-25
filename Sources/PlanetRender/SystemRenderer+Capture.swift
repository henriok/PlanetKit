import CoreGraphics
import Foundation
import ImageIO
import Metal
import UniformTypeIdentifiers

extension SystemRenderer {
    /// Renders one frame offscreen and returns it with the average GPU time
    /// of `frames` frames in ms (tests, screenshots, self-test).
    public func capture(width: Int, height: Int, frames: Int = 1) throws -> (image: CGImage, gpuMs: Double) {
        // Offscreen frames are deterministic: no waiting for the background curve.
        if binaryCurve == nil, let cb = system.closeBinary {
            binaryCurve = cb.lightCurve(samples: Self.binaryCurveSamples, grid: Self.binaryCurveGrid)
        }
        if offscreenPSO == nil {
            offscreenPSO = try SystemPipelines(device: device, library: library, color: hdrSceneFormat, depth: .depth32Float,
                                               samples: Self.sceneSamples)
        }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: width, height: height, mipmapped: false)
        d.usage = [.renderTarget]
        d.storageMode = .shared
        guard let rt = device.makeTexture(descriptor: d) else { throw RenderError.noDevice }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = rt
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        var total = 0.0
        for _ in 0..<max(frames, 1) {
            guard let cmd = queue.makeCommandBuffer() else { break }
            try encodeHDR(cmd: cmd, destination: pass, format: .bgra8Unorm_srgb, samples: 1,
                          size: CGSize(width: width, height: height), pso: offscreenPSO!, tonemap: true)
            cmd.commit(); cmd.waitUntilCompleted()
            total += (cmd.gpuEndTime - cmd.gpuStartTime) * 1000
        }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        rt.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        guard let ctx = CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info.rawValue),
              let image = ctx.makeImage() else { throw RenderError.noDevice }
        return (image, total / Double(max(frames, 1)))
    }

    public func capturePNG(to url: URL, width: Int, height: Int) throws {
        let image = try capture(width: width, height: height).image
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw RenderError.noDevice
        }
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
    }

    /// Moves the simulation on without a view (scripted shots).
    public func step(seconds: Double) { advance(dt: seconds) }
}
