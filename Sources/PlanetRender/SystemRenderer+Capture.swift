import CoreGraphics
import Foundation
import ImageIO
import Metal
import UniformTypeIdentifiers

extension SystemRenderer {
    /// Renders one frame offscreen and returns it with the average GPU time
    /// of `frames` frames in ms (tests, screenshots, self-test).
    public func capture(width: Int, height: Int, frames: Int = 1) throws -> (image: CGImage, gpuMs: Double) {
        let samples = 4
        if offscreenPSO == nil {
            offscreenPSO = try SystemPipelines(device: device, library: library, color: .bgra8Unorm_srgb, depth: .depth32Float, samples: samples)
        }
        func tex(_ f: MTLPixelFormat, ms: Bool, shared: Bool) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: width, height: height, mipmapped: false)
            d.usage = [.renderTarget]
            d.storageMode = shared ? .shared : .private
            if ms { d.textureType = .type2DMultisample; d.sampleCount = samples }
            return device.makeTexture(descriptor: d)
        }
        guard let ct = tex(.bgra8Unorm_srgb, ms: true, shared: false), let rt = tex(.bgra8Unorm_srgb, ms: false, shared: true),
              let dt = tex(.depth32Float, ms: true, shared: false) else { throw RenderError.noDevice }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = ct
        pass.colorAttachments[0].resolveTexture = rt
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .multisampleResolve
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        pass.depthAttachment.texture = dt
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare
        var total = 0.0
        for _ in 0..<max(frames, 1) {
            guard let cmd = queue.makeCommandBuffer() else { break }
            encode(cmd: cmd, pass: pass, size: CGSize(width: width, height: height), pso: offscreenPSO!)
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
