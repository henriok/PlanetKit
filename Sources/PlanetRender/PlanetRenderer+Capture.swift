import CoreGraphics
import Foundation
import ImageIO
import Metal
import UniformTypeIdentifiers

extension PlanetRenderer {
    /// Renders offscreen at the given size and writes a PNG. Frames are
    /// repeated until patch generation has converged so detail is complete.
    public func capturePNG(to url: URL, width: Int, height: Int, sampleCount: Int = 4, maxFrames: Int = 240) throws {
        let image = try captureImage(width: width, height: height, sampleCount: sampleCount, maxFrames: maxFrames)
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw RenderError.noDevice
        }
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
    }

    /// Renders until patch generation settles and returns the frame (used by
    /// screenshots and the Quick Look extension). Call `prepareOffscreen` first.
    public func captureImage(width: Int, height: Int, sampleCount: Int = 4, maxFrames: Int = 240) throws -> CGImage {
        let color = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: width, height: height, mipmapped: false)
        color.usage = [.renderTarget]
        color.storageMode = .private
        color.textureType = .type2DMultisample
        color.sampleCount = sampleCount
        let resolve = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: width, height: height, mipmapped: false)
        resolve.usage = [.renderTarget, .shaderRead]
        resolve.storageMode = .shared
        let depth = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: width, height: height, mipmapped: false)
        depth.usage = [.renderTarget]
        depth.storageMode = .private
        depth.textureType = .type2DMultisample
        depth.sampleCount = sampleCount
        guard let ct = device.makeTexture(descriptor: color), let rt = device.makeTexture(descriptor: resolve),
              let dt = device.makeTexture(descriptor: depth) else { throw RenderError.noDevice }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = ct
        pass.colorAttachments[0].resolveTexture = rt
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .multisampleResolve
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        pass.depthAttachment.texture = dt
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare
        pass.depthAttachment.clearDepth = 0

        var stable = 0
        for _ in 0..<maxFrames {
            let before = cache.entryCount
            guard let cmd = queue.makeCommandBuffer() else { break }
            encode(cmd: cmd, pass: pass, size: CGSize(width: width, height: height), using: offscreen!)
            cmd.commit(); cmd.waitUntilCompleted()
            while !cache.isIdle { usleep(1000) }
            stable = cache.entryCount == before ? stable + 1 : 0
            if stable >= 3 { break }
        }
        return try makeImage(texture: rt)
    }

    private func makeImage(texture: MTLTexture) throws -> CGImage {
        let w = texture.width, h = texture.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        texture.getBytes(&bytes, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        guard let ctx = CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info.rawValue),
              let image = ctx.makeImage() else {
            throw RenderError.noDevice
        }
        return image
    }

    /// Average GPU frame time in ms for a converged view (no generation).
    public func benchmark(width: Int, height: Int, frames: Int) throws -> Double {
        let color = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: width, height: height, mipmapped: false)
        color.usage = [.renderTarget]; color.storageMode = .private
        color.textureType = .type2DMultisample; color.sampleCount = 4
        let depth = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: width, height: height, mipmapped: false)
        depth.usage = [.renderTarget]; depth.storageMode = .private
        depth.textureType = .type2DMultisample; depth.sampleCount = 4
        guard let ct = device.makeTexture(descriptor: color), let dt = device.makeTexture(descriptor: depth) else { throw RenderError.noDevice }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = ct
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .dontCare
        pass.depthAttachment.texture = dt
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 0
        var total = 0.0
        for _ in 0..<frames {
            guard let cmd = queue.makeCommandBuffer() else { break }
            encode(cmd: cmd, pass: pass, size: CGSize(width: width, height: height), using: offscreen!)
            cmd.commit(); cmd.waitUntilCompleted()
            total += (cmd.gpuEndTime - cmd.gpuStartTime) * 1000
        }
        return total / Double(frames)
    }

    /// Simulates a camera move in real time: `step` is applied before each
    /// frame and frames are not held back for patch generation, as in the app.
    /// Returns per-frame (fallback patches, summed missing depth levels, screen-weighted stand-ins).
    public func simulateMove(width: Int, height: Int, frames: Int,
                             step: (inout OrbitCamera, Int) -> Void) throws -> [(Int, Int, Double)] {
        let color = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: width, height: height, mipmapped: false)
        color.usage = [.renderTarget]; color.storageMode = .private
        color.textureType = .type2DMultisample; color.sampleCount = 4
        let depth = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: width, height: height, mipmapped: false)
        depth.usage = [.renderTarget]; depth.storageMode = .private
        depth.textureType = .type2DMultisample; depth.sampleCount = 4
        guard let ct = device.makeTexture(descriptor: color), let dt = device.makeTexture(descriptor: depth) else { throw RenderError.noDevice }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = ct
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .dontCare
        pass.depthAttachment.texture = dt
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 0
        var out: [(Int, Int, Double)] = []
        lastMoveFrameMs = []
        for i in 0..<frames {
            step(&camera, i)
            guard let cmd = queue.makeCommandBuffer() else { break }
            encode(cmd: cmd, pass: pass, size: CGSize(width: width, height: height), using: offscreen!)
            cmd.commit(); cmd.waitUntilCompleted()
            out.append((fallbackCount, fallbackDepthDeficit, fallbackScreenWeight))
            lastMoveFrameMs.append((cmd.gpuEndTime - cmd.gpuStartTime) * 1000)
            // Pace like a 60 Hz display so generation gets real time between frames.
            usleep(16_000)
        }
        return out
    }

    /// Creates pipelines for offscreen use without an MTKView.
    public func prepareOffscreen(sampleCount: Int = 4) throws {
        offscreen = try Pipelines(device: device, library: library, colorFormat: .bgra8Unorm_srgb, depthFormat: .depth32Float, sampleCount: sampleCount)
    }
}
