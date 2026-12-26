import CoreGraphics
import Foundation
import ImageIO
import Metal
import UniformTypeIdentifiers

/// Single-sample sRGB target every offscreen capture renders into, cleared to black.
func captureTarget(device: MTLDevice, width: Int, height: Int) throws -> (MTLRenderPassDescriptor, MTLTexture) {
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: width, height: height,
                                                     mipmapped: false)
    d.usage = [.renderTarget, .shaderRead]
    d.storageMode = .shared
    guard let rt = device.makeTexture(descriptor: d) else {
        throw RenderError.allocationFailed("capture target \(width)×\(height)")
    }
    let pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = rt
    pass.colorAttachments[0].loadAction = .clear
    pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
    pass.colorAttachments[0].storeAction = .store
    return (pass, rt)
}

/// Reads a finished `.bgra8Unorm_srgb` capture target back as a `CGImage`.
func readImage(_ texture: MTLTexture) throws -> CGImage {
    let w = texture.width, h = texture.height
    var bytes = [UInt8](repeating: 0, count: w * h * 4)
    texture.getBytes(&bytes, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
    let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let ctx = CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                              space: space, bitmapInfo: info.rawValue),
          let image = ctx.makeImage() else { throw RenderError.allocationFailed("capture image") }
    return image
}

/// Renders `frames` frames into a capture target with `encode` and returns
/// the last one plus the average GPU time per frame in ms.
func captureFrames(device: MTLDevice, queue: MTLCommandQueue, width: Int, height: Int, frames: Int = 1,
                   encode: (MTLCommandBuffer, MTLRenderPassDescriptor) throws -> Void) throws -> (CGImage, Double) {
    let (pass, rt) = try captureTarget(device: device, width: width, height: height)
    var total = 0.0
    let n = max(frames, 1)
    for _ in 0..<n {
        guard let cmd = queue.makeCommandBuffer() else { throw RenderError.allocationFailed("command buffer") }
        try encode(cmd, pass)
        cmd.commit()
        cmd.waitUntilCompleted()
        total += (cmd.gpuEndTime - cmd.gpuStartTime) * 1000
    }
    return (try readImage(rt), total / Double(n))
}

func writePNG(_ image: CGImage, to url: URL) throws {
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        throw RenderError.allocationFailed("PNG destination \(url.lastPathComponent)")
    }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else { throw RenderError.allocationFailed("PNG \(url.lastPathComponent)") }
}
