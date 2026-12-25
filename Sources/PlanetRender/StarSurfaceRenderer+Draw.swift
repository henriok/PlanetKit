import CoreGraphics
import Foundation
import ImageIO
import Metal
import MetalKit
import PlanetCore
import QuartzCore
import simd
import UniformTypeIdentifiers

extension StarSurfaceRenderer {
    /// Flare brightness 0…1 now and where: flares light up every
    /// 60 / flareRate seconds for ~3 s with a fast rise and slow decay.
    func flareState() -> (Float, SIMD3<Float>) {
        guard surface.flareRate > 0, surface.convective else { return (0, SIMD3(1, 0, 0)) }
        let period = 60 / surface.flareRate
        let k = floor(time / period)
        let t = time - k * period
        let h = fract(sin(k * 12.9898 + Double(surface.seed)) * 43758.5453)
        let start = h * max(period - 4, 0)
        let dt = t - start
        guard dt > 0, dt < 4 else { return (0, SIMD3(1, 0, 0)) }
        let b = dt < 0.3 ? dt / 0.3 : exp(-(dt - 0.3) / 0.9)
        let lat = (h > 0.5 ? 1.0 : -1.0) * surface.spotLatitudeRadians
        let lon = h * 40 + rotationAngle
        return (Float(b * surface.activity), SIMD3(Float(cos(lat) * cos(lon)), Float(sin(lat)), Float(cos(lat) * sin(lon))))
    }

    func frameParams(size: CGSize) -> StarGPUParams {
        let aspect = Float(size.width / max(size.height, 1))
        // A pulsating star is drawn as a larger unit sphere: move the eye in.
        let state = starState
        let eye = SIMD3<Float>(camera.position / (state?.radius ?? 1))
        let proj = reversedInfinitePerspective(fovY: 40 * .pi / 180, aspect: aspect, near: 0.01)
        let view = lookAt(eye: eye, target: SIMD3(0, 0, 0), up: SIMD3(0, 1, 0))
        var p = StarGPUParams()
        p.invViewProj = (proj * view).inverse
        p.camPos = eye
        p.time = Float(time.truncatingRemainder(dividingBy: 10_000))
        p.color = color
        if let v = state, let vari = variability {
            if let off = vari.companionOffset(phase: v.companionPhase) {
                // The companion covers the primary geometrically, so the
                // surface keeps its brightness; the eclipse is the occultation.
                p.compRadius = Float(vari.companionRadiusRatio)
                p.compPos = SIMD3<Float>(off)
                // Radiance ∝ T⁴ relative to the primary, softened like the rest.
                let rel = pow(vari.companionTemperatureK / Double(temperatureK), 4)
                p.compColor = StarColor.display(kelvin: Float(vari.companionTemperatureK)) * Float(pow(rel, 0.5)) * 0.9
            } else {
                // Surface brightness ∝ L / R² (∝ T⁴); eclipses without a drawn companion dim the disc.
                let sb = v.luminosity / (v.radius * v.radius)
                p.color = StarColor.display(kelvin: temperatureK + Float(v.temperatureOffsetK)) * Float(pow(sb, 0.7))
            }
        }
        p.rotation = Float(rotationAngle.truncatingRemainder(dividingBy: 2 * .pi * 1000))
        p.activity = Float(surface.activity)
        p.differential = Float(surface.differentialRotation)
        p.granScale = Float(surface.granulationScale)
        p.convective = surface.convective ? 1 : 0
        p.spotLat = Float(surface.spotLatitudeRadians)
        p.spotCount = Int32(surface.spotGroupCount)
        p.promCount = surface.convective ? Int32(surface.prominenceCount) : 0
        let (f, fp) = flareState()
        p.flare = f; p.flarePos = fp
        p.seed = Float(surface.seed % 1000)
        p.coronaGain = surface.convective ? Float(0.6 + 0.8 * surface.activity) : 0.3
        // Granulation fades out when the cells get smaller than a pixel: at
        // ~40 star radii a 1000-px view shows only spots and limb darkening.
        p.detail = Float(min(max((40 * max(1, surface.granulationScale / 4) - camera.distanceRadii) / 30, 0), 1))
        switch style {
        case .realistic: p.cinematic = 0
        case .cinematic: p.cinematic = 1
        case .system: p.cinematic = 2
        }
        p.exposure = presentation.exposureScale
        // Fast rotator (#112): flattened outline and gravity darkening.
        let w = surface.rotationFraction
        if w > 0 {
            p.oblate = Float(surface.oblateness)
            p.omega2 = Float(8.0 / 27.0 * w * w)
            p.gdMean = Float(surface.meanGravityDarkening)
        }
        if let w = wind {
            p.windDensity = Float(w.density)
            p.windExtent = Float(w.extentRadii)
            p.windSpeed = Float(min(max(w.terminalVelocityKmS / 2000, 0.05), 1.5))
            p.dust = Float(w.dust)
            p.pinwheel = w.pinwheel ? 1 : 0
            p.pinwheelPeriod = Float(w.pinwheelPeriodSeconds)
            p.lumpy = w.kind == .redSupergiant ? 1 : 0
            p.outburst = Float(w.outburst(seconds: time))
        }
        return p
    }

    func encodeHDR(cmd: MTLCommandBuffer, destination: MTLRenderPassDescriptor, format: MTLPixelFormat,
                   depth: MTLPixelFormat = .invalid, samples: Int, size: CGSize, tonemap: Bool) throws {
        let post = try postProcessor()
        let scene = try post.scenePass(size: size, sampleCount: Self.sceneSamples, depthFormat: .depth32Float)
        var params = frameParams(size: size)
        guard let enc = cmd.makeRenderCommandEncoder(descriptor: scene) else { return }
        enc.setRenderPipelineState(try pipeline())
        enc.setFragmentBytes(&params, length: MemoryLayout<StarGPUParams>.stride, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
        try post.finish(cmd: cmd, destination: destination, destinationFormat: format, destinationDepth: depth,
                        destinationSamples: samples, settings: presentation, tonemap: tonemap)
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

    /// Offscreen capture (tests, `planet-shots`).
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

private func fract(_ x: Double) -> Double { x - floor(x) }
