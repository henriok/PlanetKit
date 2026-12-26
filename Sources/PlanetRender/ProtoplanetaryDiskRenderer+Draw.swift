import CoreGraphics
import Foundation
import ImageIO
import Metal
import MetalKit
import PlanetCore
import QuartzCore
import simd
import UniformTypeIdentifiers

extension ProtoplanetaryDiskRenderer {
    func encodeHDR(cmd: MTLCommandBuffer, destination: MTLRenderPassDescriptor, format: MTLPixelFormat,
                   depth: MTLPixelFormat = .invalid, samples: Int, size: CGSize, tonemap: Bool) throws {
        let post = try postProcessor()
        let inner = quality.sceneSize(for: size)
        let scene = try post.scenePass(size: inner, sampleCount: Self.sceneSamples, depthFormat: .depth32Float)
        var params = frameParams(size: inner)
        guard let enc = cmd.makeRenderCommandEncoder(descriptor: scene) else { return }
        enc.setRenderPipelineState(try pipeline())
        enc.setFragmentBytes(&params, length: MemoryLayout<PPDGPUParams>.stride, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
        try post.finish(cmd: cmd, destination: destination, destinationFormat: format, destinationDepth: depth,
                        destinationSamples: samples, settings: effectivePresentation.at(quality), tonemap: tonemap)
    }

    public func configure(view: MTKView) throws {
        view.device = device
        view.colorPixelFormat = .bgra8Unorm_srgb
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        view.preferredFramesPerSecond = 120
        view.sampleCount = 1
        view.depthStencilPixelFormat = .invalid
        _ = try pipeline()
        view.delegate = self
    }

    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    public func draw(in view: MTKView) {
        guard let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let cmd = queue.makeCommandBuffer() else { return }
        let now = CACurrentMediaTime()
        let dt = min(now - lastTime, 0.1)
        lastTime = now
        advance(dt: dt)
        frameTimes.append(dt)
        if frameTimes.count > 60 { frameTimes.removeFirst() }
        fps = Double(frameTimes.count) / max(frameTimes.reduce(0, +), 1e-6)
        try? encodeHDR(cmd: cmd, destination: pass, format: view.colorPixelFormat, samples: view.sampleCount,
                       size: view.drawableSize, tonemap: true)
        cmd.present(drawable)
        cmd.commit()
    }

    /// Host mode: build for the host's target once.
    public func prepareHost(format: RenderTargetFormat = .standard) throws {
        _ = try pipeline()
        hostFormat = format
    }

    /// Host mode: encode into the host's pass (does not advance time).
    public func encode(into commandBuffer: MTLCommandBuffer, pass: MTLRenderPassDescriptor, size: CGSize,
                       options: HostFrameOptions = HostFrameOptions()) throws {
        guard let format = hostFormat else { throw HostModeError.notPrepared }
        try encodeHDR(cmd: commandBuffer, destination: pass, format: format.color,
                      depth: pass.depthAttachment.texture == nil ? .invalid : format.depth,
                      samples: format.sampleCount, size: size, tonemap: options.output == .planetKitTonemapped)
    }

    /// Offscreen capture (tests, `planet-shots`, QuickLook).
    public func capture(width: Int, height: Int) throws -> CGImage {
        try captureFrames(device: device, queue: queue, width: width, height: height) { cmd, pass in
            try encodeHDR(cmd: cmd, destination: pass, format: .bgra8Unorm_srgb, samples: 1,
                          size: CGSize(width: width, height: height), tonemap: true)
        }.0
    }
}
