import Metal
import MetalKit
import PlanetCore
import simd

/// Render passes that can be left out for profiling (`PlanetRenderer.skippedPasses`).
public enum RenderPass: String, CaseIterable, Sendable {
    /// Background stars.
    case stars
    /// The star's disc.
    case sun
    /// Terrain and ocean.
    case surface
    /// Cloud layer.
    case clouds
    /// Atmospheric scattering.
    case atmosphere
    /// Rings.
    case rings
}

extension PlanetRenderer {
    public func draw(in view: MTKView) {
        inflight.wait()
        let now = CACurrentMediaTime()
        let dt = now - lastFrameTime
        lastFrameTime = now
        frameTimes.append(dt)
        if frameTimes.count > 60 { frameTimes.removeFirst() }
        fps = Double(frameTimes.count) / frameTimes.reduce(0, +)
        advance(dt: dt)

        guard let pipelines, let pass = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let cmd = queue.makeCommandBuffer() else { inflight.signal(); return }
        try? encodeHDR(cmd: cmd, destination: pass, format: view.colorPixelFormat, samples: view.sampleCount,
                       size: view.drawableSize, using: pipelines, tonemap: true)
        cmd.present(drawable)
        let sem = inflight
        cmd.addCompletedHandler { [gpuTimer] cb in
            gpuTimer.record((cb.gpuEndTime - cb.gpuStartTime) * 1000)
            sem.signal()
        }
        cmd.commit()
        adaptDetail(gpuMs: gpuTimer.latest)
        onFrame?(self)
    }

    /// HDR frame (#24): scene into PlanetKit's linear target (4× MSAA,
    /// resolved), bloom from the resolved, occluded image, then one composite
    /// into `destination` (tone mapped, or linear HDR for a host).
    func encodeHDR(cmd: MTLCommandBuffer, destination: MTLRenderPassDescriptor, format: MTLPixelFormat, samples: Int,
                   size: CGSize, using pipelines: Pipelines, tonemap: Bool) throws {
        let post = try postProcessor()
        let scene = try post.scenePass(size: size, sampleCount: Self.sceneSamples, depthFormat: .depth32Float)
        encode(cmd: cmd, pass: scene, size: size, using: pipelines)
        try post.finish(cmd: cmd, destination: destination, destinationFormat: format, destinationSamples: samples,
                        settings: presentation.at(quality), tonemap: tonemap)
    }

    /// Smoothly coarsens geometry when the GPU is over budget and refines it
    /// again when there is headroom.
    func adaptDetail(gpuMs: Double) {
        lastGPUms = lastGPUms * 0.8 + gpuMs * 0.2
        guard adaptiveDetail else { qualityScale = 1; return }
        if lastGPUms > gpuBudgetMs { qualityScale = min(3.0, qualityScale * 1.03) }
        else if lastGPUms < gpuBudgetMs * 0.7 { qualityScale = max(1.0, qualityScale / 1.01) }
    }

    /// Camera and planet frame for one frame at the given drawable size.
    struct FrameSetup {
        var rot: simd_float4x4
        var rotD: simd_double3x3
        var camPos: SIMD3<Double>
        var camLocal: SIMD3<Double>
        var altitude: Double
        var near: Float
        var aspect: Float
        var proj: simd_float4x4
        var view: simd_float4x4
        var forward: SIMD3<Double>
    }

    func frameSetup(size: CGSize) -> FrameSetup {
        // Planet orientation: axial tilt, then spin about the tilted axis.
        let tilt = rotation(axis: [0, 0, 1], angle: spec.axialTiltDeg * .pi / 180)
        let spin = rotation(axis: [0, 1, 0], angle: Float(time * spinSpeed))
        let rot = tilt * spin
        let rotD = simd_double3x3(
            SIMD3<Double>(Double(rot.columns.0.x), Double(rot.columns.0.y), Double(rot.columns.0.z)),
            SIMD3<Double>(Double(rot.columns.1.x), Double(rot.columns.1.y), Double(rot.columns.1.z)),
            SIMD3<Double>(Double(rot.columns.2.x), Double(rot.columns.2.y), Double(rot.columns.2.z)))
        if let s = surface { return surfaceFrameSetup(s, size: size, rot: rot, rotD: rotD) }

        // Camera in world (double precision), never below the terrain.
        var camPos = camera.position
        let ground = 1.0 + Double(max(surfaceHeightCached(rotD.transpose * simd_normalize(camPos)), waterLevel) * mountainScale)
        let minAlt = 0.3 / spec.radiusKm // 300 m clearance
        if simd_length(camPos) < ground + minAlt { camPos = simd_normalize(camPos) * (ground + minAlt) }
        let camLocal = rotD.transpose * camPos

        // View-projection with camera at origin (camera-relative rendering).
        // Near plane from the clearance above the local ground, not from height above
        // sea level: on a 28 km peak the sea-level altitude would clip the slope below.
        let altitude = simd_length(camPos) - 1
        let clearance = max(simd_length(camPos) - ground, 0)
        let near = Float(max(min(altitude * 0.25, clearance * 0.5), 2e-6))
        let aspect = Float(size.width / max(size.height, 1))
        let proj = reversedInfinitePerspective(fovY: 50 * .pi / 180, aspect: aspect, near: near)
        // Look at the planet centre from orbit, tilt towards the horizon close up.
        let toCentre = simd_normalize(-camPos)
        let upW = simd_normalize(camPos)
        // Screen-up from the free orbit camera (north for the default view).
        let north = camera.up
        let horizonBlend = camera.horizonTilt * max(0, 1 - altitude * 8)
        let forward = simd_normalize(toCentre * (1 - horizonBlend) + north * horizonBlend * 1.2)
        let view = lookAt(eye: .zero, target: SIMD3<Float>(forward), up: SIMD3<Float>(horizonBlend > 0.2 ? upW : north))
        return FrameSetup(rot: rot, rotD: rotD, camPos: camPos, camLocal: camLocal, altitude: altitude,
                          near: near, aspect: aspect, proj: proj, view: view, forward: forward)
    }

    /// Encodes one frame. Shared by the on-screen view, offscreen capture and host mode.
    func encode(cmd: MTLCommandBuffer, pass: MTLRenderPassDescriptor, size: CGSize, using pipelines: Pipelines) {
        var p = baseParams()
        p.time = Float(time)
        p.weatherDays = Float((weatherDays ?? time * spinSpeed / (2 * .pi)).truncatingRemainder(dividingBy: 100_000))
        let f = frameSetup(size: size)
        let rotD = f.rotD, camPos = f.camPos, camLocal = f.camLocal, altitude = f.altitude
        let aspect = f.aspect, proj = f.proj, view = f.view, forward = f.forward
        p.planetRot = f.rot
        p.viewProj = proj * view
        p.cameraRel = SIMD3<Float>(camPos)

        // Select and resolve patches. Split until one grid cell covers about
        // `pixelsPerCell` pixels, so all detail is real geometry.
        let halfFov = min(max(surface?.fovYDeg ?? 50, 5), 120) / 2 * .pi / 180
        let focalPx = Double(size.height) * 0.5 / tan(halfFov)
        selector.grazingFloor = grazingDetailFloor
        selector.detail = focalPx / Double(PatchCache.grid - 1) / (pixelsPerCell * qualityScale)
        // View cone in the planet frame: half the screen diagonal plus margin.
        let halfDiag = atan(tan(halfFov) * (1 + Double(aspect * aspect)).squareRoot()) + 0.05
        let keys = selector.select(cameraLocal: camLocal, forward: rotD.transpose * forward, halfAngle: halfDiag)
        let drawn = cache.resolve(keys, params: p, plates: platesBuffer, field: fieldBuffer,
                                  storms: stormsBuffer, camera: camLocal)
        patchCount = drawn.count
        fallbackCount = cache.lastFallbackCount
        fallbackDepthDeficit = cache.lastFallbackDepthDeficit
        fallbackScreenWeight = cache.lastFallbackScreenWeight

        guard let enc = cmd.makeRenderCommandEncoder(descriptor: pass) else { return }
        enc.setFrontFacing(.counterClockwise)

        // Stars (infinitely far, no depth).
        if !skippedPasses.contains(.stars) {
        enc.setRenderPipelineState(pipelines.stars)
        enc.setDepthStencilState(pipelines.noDepth)
        var starParams = p
        starParams.viewProj = proj * view
        enc.setVertexBuffer(meshes.stars, offset: 0, index: 0)
        enc.setVertexBytes(&starParams, length: MemoryLayout<GPUPlanetParams>.stride, index: 1)
        enc.drawPrimitives(type: .point, vertexStart: 0, vertexCount: meshes.starCount)
        }

        // The star's disc at its angular size; the planet drawn next covers it.
        // Surface view (#4): share of the physical surface sky (0 in orbit).
        let skyWeight = surface.map { SurfaceCamera.skyWeight(heightAboveGroundM: $0.heightAboveGroundM) } ?? 0
        if !skippedPasses.contains(.sun) {
            // Seen from the ground, the disc shines through the air: dim and redden it.
            // From orbit the shell already handles the limb.
            var sunP = p
            if surface != nil && skyWeight > 0 {
                let tr = sunTransmittance(camPos: camPos)
                sunP.sunColor *= simd_mix(SIMD3<Float>(repeating: 1), tr, SIMD3(repeating: Float(skyWeight)))
            }
            enc.setRenderPipelineState(pipelines.sun)
            enc.setDepthStencilState(pipelines.noDepth)
            enc.setCullMode(.none)
            enc.setVertexBytes(&sunP, length: MemoryLayout<GPUPlanetParams>.stride, index: 1)
            enc.setFragmentBytes(&sunP, length: MemoryLayout<GPUPlanetParams>.stride, index: 1)
            enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }

        let camRelCentre = SIMD3<Float>(-camPos)
        // Surface view (#4): physical sky from inside the atmosphere, added over the
        // stars. Between 1 and 20 km it shares the light with the orbital shell.
        if skyWeight > 0.001 && spec.atmosphereDensity > 0.01 && !skippedPasses.contains(.atmosphere) {
            var s = skyUniforms(invViewProj: (proj * view).inverse, camRelCentre: camRelCentre)
            s.weight = Float(skyWeight)
            s.transmit = skyTransmittance ? 1 : 0
            enc.setRenderPipelineState(pipelines.sky)
            enc.setDepthStencilState(pipelines.noDepth)
            enc.setCullMode(.none)
            enc.setFragmentBytes(&p, length: MemoryLayout<GPUPlanetParams>.stride, index: 1)
            enc.setFragmentBytes(&s, length: MemoryLayout<GPUSkyUniforms>.stride, index: 2)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
        // Rings behind the planet are drawn with depth test, so order does not matter much.
        // Surface patches.
        if !skippedPasses.contains(.surface) {
        enc.setRenderPipelineState(pipelines.surface)
        enc.setDepthStencilState(pipelines.depthWrite)
        enc.setCullMode(.none)
        enc.setVertexBytes(&p, length: MemoryLayout<GPUPlanetParams>.stride, index: 1)
        enc.setFragmentBytes(&p, length: MemoryLayout<GPUPlanetParams>.stride, index: 1)
        // Global field: city character (climate, coast, trunk roads) per pixel.
        enc.setFragmentBuffer(fieldBuffer, offset: 0, index: 2)
        // Front to back (finest, nearest patches first), so early depth testing skips
        // the expensive surface shading of everything hidden behind them.
        // Street detail (#100): a patch whose nearest point is so far that every
        // pixel is wider than ~0.8 km uses the pipeline without city fabric and
        // the exact road search; both are invisible at that size. Conservative:
        // the shader's footprint is never smaller than distance × pixel angle.
        let pixelAngle = 2 * tan(halfFov) / Double(max(size.height, 1))
        var bound = pipelines.surface
        for (key, entry) in drawn.sorted(by: { $0.0.depth > $1.0.depth }) {
            let reach = 1.6 / Double(1 << key.depth) + Double(mountainScale) * 0.02
            let nearest = max(simd_length(rotD * entry.centre - camPos) - reach, 0)
            let pso = spec.population > 0.001 && nearest * pixelAngle * spec.radiusKm > 0.8
                ? (surfaceDetail == .low ? pipelines.surfaceLow : pipelines.surfaceFar) : pipelines.surface
            if pso !== bound { enc.setRenderPipelineState(pso); bound = pso }
            // Patch centre rotated and offset in doubles, then rounded once to float.
            var d = GPUDrawPatch(centreRel: SIMD3<Float>(rotD * entry.centre - camPos),
                                 centreLocal: SIMD3<Float>(entry.centre), depth: Int32(key.depth),
                                 lodDetail: geomorph ? Float(selector.detail) : 0,
                                 grazingFloor: Float(selector.grazingFloor))
            enc.setVertexBuffer(entry.buffer, offset: 0, index: 0)
            enc.setVertexBytes(&d, length: MemoryLayout<GPUDrawPatch>.stride, index: 2)
            enc.drawIndexedPrimitives(type: .triangle, indexCount: cache.indexCount, indexType: .uint32,
                                      indexBuffer: cache.indexBuffer, indexBufferOffset: 0)
        }
        }

        // Clouds on the quadtree patches, offset to cloud altitude.
        if spec.cloudCoverage > 0.01 && !spec.fab.isGiant && !skippedPasses.contains(.clouds) {
            enc.setRenderPipelineState(pipelines.cloud)
            enc.setDepthStencilState(pipelines.depthRead)
            enc.setCullMode(.none)
            let cloudAlt = 9.0 / spec.radiusKm + Double(mountainScale) * 0.2
            var u = GPUShellUniforms(camRelCentre: camRelCentre, radius: Float(1 + cloudAlt), mode: 0)
            enc.setVertexBytes(&p, length: MemoryLayout<GPUPlanetParams>.stride, index: 1)
            enc.setVertexBytes(&u, length: MemoryLayout<GPUShellUniforms>.stride, index: 3)
            // Clouds are soft, so they get their own, coarser patch set: selected
            // against the cloud shell with `cloudDetailFactor` of the ground detail.
            var cloudSelector = selector
            cloudSelector.detail = selector.detail * cloudDetailFactor
            let cloudKeys = cloudSelector.select(cameraLocal: camLocal / (1 + cloudAlt),
                                                 forward: rotD.transpose * forward, halfAngle: halfDiag)
            let cloudDrawn = cache.resolve(cloudKeys, params: p, plates: platesBuffer, field: fieldBuffer,
                                           storms: stormsBuffer, camera: camLocal / (1 + cloudAlt))
            cloudPatchCount = cloudDrawn.count
            for (key, entry) in cloudDrawn {
                // Cloud-shell centre computed in doubles relative to the camera.
                let c = rotD * entry.centre
                var d = GPUDrawPatch(centreRel: SIMD3<Float>(c * (1 + cloudAlt) - camPos),
                                     centreLocal: SIMD3<Float>(entry.centre), depth: Int32(key.depth),
                                     pad: Float(liveWeatherNear))
                enc.setVertexBuffer(entry.buffer, offset: 0, index: 0)
                enc.setVertexBytes(&d, length: MemoryLayout<GPUDrawPatch>.stride, index: 2)
                enc.drawIndexedPrimitives(type: .triangle, indexCount: cache.gridIndexCount, indexType: .uint32,
                                          indexBuffer: cache.indexBuffer, indexBufferOffset: 0)
            }
        }

        // Atmosphere glow (additive, view-dependent).
        if spec.atmosphereDensity > 0.01 && skyWeight < 0.999 && !skippedPasses.contains(.atmosphere) {
            enc.setRenderPipelineState(pipelines.atmosphere)
            enc.setDepthStencilState(pipelines.depthRead)
            enc.setCullMode(.none)
            // Shell bounds the ray only; density fades exponentially inside it,
            // so it can be generous without a visible top edge.
            let thickness = Float(min(0.03 + Double(spec.atmosphereDensity) * 0.008, 0.07))
            var u = GPUShellUniforms(camRelCentre: camRelCentre, radius: 1 + thickness, mode: 1,
                                     weight: Float(1 - skyWeight))
            // Back faces: the camera may be inside the shell (low flight).
            enc.setCullMode(.front)
            enc.setFragmentBytes(&u, length: MemoryLayout<GPUShellUniforms>.stride, index: 2)
            enc.setFragmentBytes(&p, length: MemoryLayout<GPUPlanetParams>.stride, index: 1)
            drawShell(enc: enc, params: &p, uniforms: &u)
        }

        // Rings.
        if spec.hasRings && !skippedPasses.contains(.rings) {
            enc.setRenderPipelineState(pipelines.ring)
            enc.setDepthStencilState(pipelines.depthRead)
            enc.setCullMode(.none)
            var u = GPUShellUniforms(camRelCentre: camRelCentre, radius: 1, mode: 2)
            enc.setVertexBuffer(meshes.ring, offset: 0, index: 0)
            enc.setVertexBytes(&p, length: MemoryLayout<GPUPlanetParams>.stride, index: 1)
            enc.setVertexBytes(&u, length: MemoryLayout<GPUShellUniforms>.stride, index: 2)
            enc.setFragmentBytes(&p, length: MemoryLayout<GPUPlanetParams>.stride, index: 1)
            enc.drawIndexedPrimitives(type: .triangle, indexCount: meshes.ringIndexCount, indexType: .uint32,
                                      indexBuffer: meshes.ringIndices, indexBufferOffset: 0)
        }

        // Orientation guides: equator ring and spin axis, locked to the planet frame.
        if showGuides {
            enc.setRenderPipelineState(pipelines.guides)
            enc.setDepthStencilState(pipelines.noDepth)
            enc.setCullMode(.none)
            // `radius` carries the guide opacity; fade out in low flight where they would clutter.
            let opacity = Float(min(1, max(0, (altitude - 0.002) / 0.02)))
            var u = GPUShellUniforms(camRelCentre: camRelCentre, radius: opacity, mode: 3)
            enc.setVertexBuffer(meshes.guides, offset: 0, index: 0)
            enc.setVertexBytes(&p, length: MemoryLayout<GPUPlanetParams>.stride, index: 1)
            enc.setVertexBytes(&u, length: MemoryLayout<GPUShellUniforms>.stride, index: 2)
            enc.drawPrimitives(type: .lineStrip, vertexStart: 0, vertexCount: meshes.equatorVertexCount)
            enc.drawPrimitives(type: .lineStrip, vertexStart: meshes.equatorVertexCount, vertexCount: meshes.axisVertexCount)
        }
        enc.endEncoding()
    }

    private func drawShell(enc: MTLRenderCommandEncoder, params: inout GPUPlanetParams, uniforms: inout GPUShellUniforms) {
        enc.setVertexBuffer(meshes.sphere, offset: 0, index: 0)
        enc.setVertexBytes(&params, length: MemoryLayout<GPUPlanetParams>.stride, index: 1)
        enc.setVertexBytes(&uniforms, length: MemoryLayout<GPUShellUniforms>.stride, index: 2)
        enc.drawIndexedPrimitives(type: .triangle, indexCount: meshes.sphereIndexCount, indexType: .uint32,
                                  indexBuffer: meshes.sphereIndices, indexBufferOffset: 0)
    }

    /// Ground height lookups are synchronous GPU calls; reuse the last value
    /// while the camera direction barely changes. Returns the highest point in a
    /// small neighbourhood, not just straight below: on steep high mountains the
    /// slope beside the camera can rise above a point-sampled clearance.
    func surfaceHeightCached(_ dir: SIMD3<Double>) -> Float {
        if let last = heightProbe, simd_distance(last.dir, dir) < 1e-6 { return last.h }
        let d = simd_normalize(dir)
        let t1 = simd_normalize(simd_cross(abs(d.y) < 0.9 ? SIMD3<Double>(0, 1, 0) : SIMD3(1, 0, 0), d))
        let t2 = simd_cross(d, t1)
        var dirs: [SIMD3<Float>] = [SIMD3<Float>(d)]
        for km in [0.5, 1.5, 3.0] {
            let r = km / spec.radiusKm
            for i in 0..<8 {
                let a = Double(i) / 8 * 2 * .pi
                dirs.append(SIMD3<Float>(simd_normalize(d + (t1 * cos(a) + t2 * sin(a)) * r)))
            }
        }
        let hs = terrainHeights(at: dirs, octaves: 13)
        let h = hs.max() ?? surfaceHeight(at: dir)
        heightProbe = (dir, h)
        return h
    }
}

