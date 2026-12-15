import CoreGraphics
import Metal
import PlanetCore
import simd

/// Host mode: the app owns the frame, PlanetKit draws into a pass it provides.
extension PlanetRenderer {
    /// Builds pipelines for the host's render target. Call once (and again if the format changes).
    public func prepareHost(format: RenderTargetFormat = .standard) throws {
        hostPipelines = try Pipelines(device: device, library: library, colorFormat: format.color,
                                      depthFormat: format.depth, sampleCount: format.sampleCount)
        hostFormat = format
    }

    /// Encodes the planet into the host's command buffer and pass. Does not
    /// present or commit and does not advance time (call `advance(dt:)`).
    ///
    /// Set `pass.colorAttachments[0].loadAction = .load` to keep a background
    /// the host drew earlier in the same command buffer. Depth must be cleared
    /// to 0 (reversed-Z); this sets `clearDepth = 0` on the pass.
    public func encode(into commandBuffer: MTLCommandBuffer, pass: MTLRenderPassDescriptor, size: CGSize,
                       options: HostFrameOptions = HostFrameOptions()) throws {
        guard let pipes = hostPipelines else { throw HostModeError.notPrepared }
        pass.depthAttachment.clearDepth = 0
        let saved = skippedPasses
        if !options.drawStars { skippedPasses.insert(.stars) }
        if !options.drawSun { skippedPasses.insert(.sun) }
        skyTransmittance = options.skyTransmittance
        defer { skippedPasses = saved; skyTransmittance = false }
        encode(cmd: commandBuffer, pass: pass, size: size, using: pipes)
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
        hostPSO = try SystemPipelines(device: device, library: library, color: format.color,
                                      depth: format.depth, samples: format.sampleCount)
        hostFormat = format
    }

    /// Encodes the system into the host's command buffer and pass, without
    /// presenting, committing or advancing time (call `advance(dt:)`).
    /// Use `loadAction = .load` on colour to keep a host-drawn background.
    public func encode(into commandBuffer: MTLCommandBuffer, pass: MTLRenderPassDescriptor, size: CGSize,
                       options: HostFrameOptions = HostFrameOptions()) throws {
        guard let pso = hostPSO else { throw HostModeError.notPrepared }
        drawStar = options.drawSun
        defer { drawStar = true }
        encode(cmd: commandBuffer, pass: pass, size: size, pso: pso)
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
        let p = SystemLayout.position(of: system.bodies[index], in: system, years: years)
        return simd_length(p) > 0 ? simd_normalize(-p) : SIMD3(1, 0, 0)
    }

    /// World position of a body now, in system units.
    public func position(ofBody index: Int) -> SIMD3<Double>? {
        guard system.bodies.indices.contains(index) else { return nil }
        return SystemLayout.position(of: system.bodies[index], in: system, years: years)
    }
}
