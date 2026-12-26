import CoreGraphics
import Foundation
import ImageIO
import Metal
import UniformTypeIdentifiers

extension PlanetRenderer {
    /// Computes an equirectangular colour map (RGBA8) of the whole planet.
    public func albedoMap(width: Int, height: Int) -> [UInt8] {
        let count = width * height * 4
        guard let out = device.makeBuffer(length: count, options: .storageModeShared),
              let pso = try? device.makeComputePipelineState(function: library.function("albedoMap")),
              let cmd = queue.makeCommandBuffer(), let enc = cmd.makeComputeCommandEncoder() else { return [] }
        var p = baseParams()
        var size = SIMD2<UInt32>(UInt32(width), UInt32(height))
        enc.setComputePipelineState(pso)
        enc.setBytes(&p, length: MemoryLayout<GPUPlanetParams>.stride, index: 0)
        enc.setBuffer(platesBuffer, offset: 0, index: 1)
        enc.setBuffer(platesBuffer, offset: FeatureBuffer.offset, index: 7)
        enc.setBuffer(fieldBuffer, offset: 0, index: 6)
        enc.setBuffer(out, offset: 0, index: 2)
        enc.setBytes(&size, length: 8, index: 3)
        enc.setBuffer(stormsBuffer, offset: 0, index: 5)
        enc.dispatchThreads(MTLSize(width: width, height: height, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        enc.endEncoding()
        cmd.commit(); cmd.waitUntilCompleted()
        return Array(UnsafeBufferPointer(start: out.contents().assumingMemoryBound(to: UInt8.self), count: count))
    }

    /// Writes the equirectangular surface colour map as PNG (longitude −180…180°, north up).
    public func writeAlbedoMap(to url: URL, width: Int = 1024, height: Int = 512) throws {
        var px = albedoMap(width: width, height: height)
        guard let ctx = CGContext(data: &px, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let image = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw RenderError.noDevice
        }
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
    }
}
