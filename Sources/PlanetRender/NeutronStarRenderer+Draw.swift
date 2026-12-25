import CoreGraphics
import Foundation
import ImageIO
import Metal
import MetalKit
import PlanetCore
import QuartzCore
import simd
import UniformTypeIdentifiers

extension NeutronStarRenderer {
    func frameParams(size: CGSize) -> NSGPUParams {
        let aspect = Float(size.width / max(size.height, 1))
        let eye = SIMD3<Float>(camera.position)
        let proj = reversedInfinitePerspective(fovY: 40 * .pi / 180, aspect: aspect, near: 0.05)
        let view = lookAt(eye: eye, target: SIMD3(0, 0, 0), up: SIMD3(0, 1, 0))
        var p = NSGPUParams()
        p.invViewProj = (proj * view).inverse
        p.camPos = eye
        p.radius = Float(star.radiusRs)
        p.magAxis = SIMD3<Float>(magneticAxis)
        p.time = Float(time.truncatingRemainder(dividingBy: 10_000))
        p.exposure = effectivePresentation.exposureScale
        // Surface: blackbody far beyond the visible range reads blue-white;
        // the polar caps (heated by return currents) a touch hotter.
        let t = Float(min(star.surfaceTemperatureK, 40_000))
        p.surfaceColor = StarColor.rgb(kelvin: t)
        p.capColor = simd_mix(p.surfaceColor, SIMD3(0.85, 0.92, 1), SIMD3(repeating: 0.6))
        p.beamWidth = Float(star.beamWidthDeg) * .pi / 180
        p.flare = Float(star.flareIntensity(seconds: time))
        switch star.kind {
        case .pulsar:
            p.beamColor = SIMD3(0.55, 0.72, 1); p.beamGain = 1; p.magnetosphere = 0.015
        case .millisecond:
            p.beamColor = SIMD3(0.75, 0.6, 1); p.beamGain = 0.8; p.magnetosphere = 0.01
        case .magnetar:
            p.beamColor = SIMD3(0.7, 0.55, 1); p.beamGain = 0.5; p.magnetosphere = 0.05
        }
        p.maxSteps = Int32(maxSteps)
        return p
    }

    func encodeHDR(cmd: MTLCommandBuffer, destination: MTLRenderPassDescriptor, format: MTLPixelFormat,
                   depth: MTLPixelFormat = .invalid, samples: Int, size: CGSize, tonemap: Bool) throws {
        let post = try postProcessor()
        let scene = try post.scenePass(size: size, sampleCount: Self.sceneSamples, depthFormat: .depth32Float)
        var params = frameParams(size: size)
        guard let enc = cmd.makeRenderCommandEncoder(descriptor: scene) else { return }
        enc.setRenderPipelineState(try pipeline())
        enc.setFragmentBytes(&params, length: MemoryLayout<NSGPUParams>.stride, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
        try post.finish(cmd: cmd, destination: destination, destinationFormat: format, destinationDepth: depth,
                        destinationSamples: samples, settings: effectivePresentation, tonemap: tonemap)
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
        fps = 0.9 * fps + 0.1 / max(dt, 1e-3)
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
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: width, height: height, mipmapped: false)
        d.usage = [.renderTarget]
        d.storageMode = .shared
        guard let rt = device.makeTexture(descriptor: d), let cmd = queue.makeCommandBuffer() else { throw RenderError.noDevice }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = rt
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        try encodeHDR(cmd: cmd, destination: pass, format: .bgra8Unorm_srgb, samples: 1,
                      size: CGSize(width: width, height: height), tonemap: true)
        cmd.commit()
        cmd.waitUntilCompleted()
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        rt.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        guard let ctx = CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info.rawValue),
              let image = ctx.makeImage() else { throw RenderError.noDevice }
        return image
    }

    public func capturePNG(to url: URL, width: Int, height: Int) throws {
        let image = try capture(width: width, height: height)
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw RenderError.noDevice
        }
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
    }
}
