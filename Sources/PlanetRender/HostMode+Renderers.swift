import CoreGraphics
import Metal
import PlanetCore
import simd

/// Host mode: the app owns the frame, PlanetKit draws into a pass it provides.
extension PlanetRenderer {
    /// Builds pipelines for the host's render target. Call once (and again if the format changes).
    public func prepareHost(format: RenderTargetFormat = .standard) throws {
        hostPipelines = try Pipelines(device: device, library: library, colorFormat: hdrSceneFormat,
                                      depthFormat: .depth32Float, sampleCount: Self.sceneSamples)
        hostFormat = format
    }

    /// Encodes the planet into the host's command buffer and pass. Does not
    /// present or commit and does not advance time (call `advance(dt:)`).
    ///
    /// HDR (#24): the scene is drawn into PlanetKit's own linear HDR target,
    /// bloom is built from it, and one composite pass writes into the host's
    /// pass, tone mapped (`.planetKitTonemapped`) or as linear HDR
    /// (`.linearHDR`, for a float target the host tone maps). It blends
    /// premultiplied over what the pass holds: set
    /// `pass.colorAttachments[0].loadAction = .load` to keep a background the
    /// host drew earlier in the same command buffer.
    public func encode(into commandBuffer: MTLCommandBuffer, pass: MTLRenderPassDescriptor, size: CGSize,
                       options: HostFrameOptions = HostFrameOptions()) throws {
        guard let pipes = hostPipelines, let format = hostFormat else { throw HostModeError.notPrepared }
        fps = frameCounter.tick()
        let saved = skippedPasses
        if !options.drawStars { skippedPasses.insert(.stars) }
        if !options.drawSun { skippedPasses.insert(.sun) }
        skyTransmittance = options.skyTransmittance
        defer { skippedPasses = saved; skyTransmittance = false }
        let post = try postProcessor()
        let scene = try post.scenePass(size: size, sampleCount: Self.sceneSamples, depthFormat: .depth32Float)
        encode(cmd: commandBuffer, pass: scene, size: size, using: pipes)
        try post.finish(cmd: commandBuffer, destination: pass, destinationFormat: format.color,
                        destinationDepth: pass.depthAttachment.texture == nil ? .invalid : format.depth,
                        destinationSamples: format.sampleCount, settings: presentation.at(quality),
                        tonemap: options.output == .planetKitTonemapped)
        commandBuffer.addCompletedHandler { [gpuTimer] cb in
            gpuTimer.record((cb.gpuEndTime - cb.gpuStartTime) * 1000)
        }
        adaptDetail(gpuMs: gpuTimer.latest)
    }

    /// Moves planet time on (spin, clouds). The host can pause (0) or speed up.
    public func advance(dt: Double) { time += dt }

    /// The camera `encode` uses for a frame of this size. Camera-relative:
    /// the camera is the origin of `view`; world points are in planet radii
    /// with the planet centre at the origin.
    public func cameraMatrices(size: CGSize) -> CameraMatrices {
        let f = frameSetup(size: size)
        return CameraMatrices(view: f.view, projection: f.proj, position: f.camPos,
                              fovY: (surface?.fovYDeg ?? 50) * .pi / 180, cameraRelative: true)
    }
}

extension SystemRenderer {
    /// Builds pipelines for the host's render target.
    public func prepareHost(format: RenderTargetFormat = .standard) throws {
        hostPSO = try SystemPipelines(device: device, library: library, color: hdrSceneFormat,
                                      depth: .depth32Float, samples: Self.sceneSamples)
        hostFormat = format
    }

    /// Encodes the system into the host's command buffer and pass, without
    /// presenting, committing or advancing time (call `advance(dt:)`).
    /// Same HDR contract as `PlanetRenderer.encode(into:pass:size:options:)`:
    /// one composite, tone mapped or linear (`options.output`), blended over
    /// what the pass holds (`loadAction = .load` keeps a host background).
    public func encode(into commandBuffer: MTLCommandBuffer, pass: MTLRenderPassDescriptor, size: CGSize,
                       options: HostFrameOptions = HostFrameOptions()) throws {
        guard let pso = hostPSO, let format = hostFormat else { throw HostModeError.notPrepared }
        fps = frameCounter.tick()
        drawStar = options.drawSun
        defer { drawStar = true }
        try encodeHDR(cmd: commandBuffer, destination: pass, format: format.color,
                      depth: pass.depthAttachment.texture == nil ? .invalid : format.depth,
                      samples: format.sampleCount, size: size, pso: pso, tonemap: options.output == .planetKitTonemapped)
    }

    /// The camera `encode` uses for a frame of this size (world space, star at the origin).
    public func cameraMatrices(size: CGSize) -> CameraMatrices {
        let (proj, view) = projectionAndView(size: size)
        return CameraMatrices(view: view, projection: proj, position: camera.position,
                              fovY: 45 * .pi / 180, cameraRelative: false)
    }

    /// Direction from a body towards the star, for `PlanetRenderer.sunDirection`,
    /// so the planet view is lit as in the system view.
    public func sunDirection(forBody index: Int) -> SIMD3<Double> {
        guard system.bodies.indices.contains(index) else { return SIMD3(1, 0, 0) }
        let p = displayPosition(index)
        return simd_length(p) > 0 ? simd_normalize(-p) : SIMD3(1, 0, 0)
    }

    /// World position of a body now, in system units.
    public func position(ofBody index: Int) -> SIMD3<Double>? {
        guard system.bodies.indices.contains(index) else { return nil }
        return displayPosition(index)
    }
}
