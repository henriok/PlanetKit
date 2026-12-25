import Metal
import PlanetCore
import simd

extension SystemRenderer {
    /// Planet maps, glow maps and ring profiles as texture arrays, one layer per body.
    func uploadTextures() throws {
        guard let first = summaries.first else { maps = nil; glows = nil; rings = nil; return }
        let w = first.mapWidth, h = first.mapHeight, n = summaries.count
        func array(_ format: MTLPixelFormat, _ w: Int, _ h: Int, mip: Bool) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: w, height: h, mipmapped: mip)
            d.textureType = .type2DArray
            d.arrayLength = n
            d.usage = .shaderRead
            d.storageMode = .shared
            return device.makeTexture(descriptor: d)
        }
        guard let m = array(.rgba8Unorm_srgb, w, h, mip: true), let g = array(.rgba8Unorm_srgb, w, h, mip: true),
              let r = array(.r32Float, 512, 1, mip: false) else { throw RenderError.noDevice }
        let black = [UInt8](repeating: 0, count: w * h * 4)
        let empty = [Float](repeating: 0, count: 512)
        for (i, s) in summaries.enumerated() {
            precondition(s.mapWidth == w && s.mapHeight == h, "All summaries in a system need the same map size")
            let region = MTLRegionMake2D(0, 0, w, h)
            s.map.withUnsafeBytes { m.replace(region: region, mipmapLevel: 0, slice: i, withBytes: $0.baseAddress!, bytesPerRow: w * 4, bytesPerImage: 0) }
            (s.emission.isEmpty ? black : s.emission).withUnsafeBytes {
                g.replace(region: region, mipmapLevel: 0, slice: i, withBytes: $0.baseAddress!, bytesPerRow: w * 4, bytesPerImage: 0)
            }
            let prof = s.ringDensity.count == 512 ? s.ringDensity : empty
            prof.withUnsafeBytes { r.replace(region: MTLRegionMake2D(0, 0, 512, 1), mipmapLevel: 0, slice: i, withBytes: $0.baseAddress!, bytesPerRow: 512 * 4, bytesPerImage: 0) }
        }
        if let cmd = queue.makeCommandBuffer(), let blit = cmd.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: m)
            blit.generateMipmaps(for: g)
            blit.endEncoding()
            cmd.commit(); cmd.waitUntilCompleted()
        }
        maps = m; glows = g; rings = r
    }

    /// Replaces one layer in place (same map size); false when a full upload is needed.
    func uploadLayer(_ i: Int) -> Bool {
        guard let m = maps, let g = glows, let r = rings, i < m.arrayLength, i < summaries.count else { return false }
        let s = summaries[i]
        guard s.mapWidth == m.width, s.mapHeight == m.height else { return false }
        let w = s.mapWidth, h = s.mapHeight
        let region = MTLRegionMake2D(0, 0, w, h)
        s.map.withUnsafeBytes { m.replace(region: region, mipmapLevel: 0, slice: i, withBytes: $0.baseAddress!, bytesPerRow: w * 4, bytesPerImage: 0) }
        let glow = s.emission.isEmpty ? [UInt8](repeating: 0, count: w * h * 4) : s.emission
        glow.withUnsafeBytes { g.replace(region: region, mipmapLevel: 0, slice: i, withBytes: $0.baseAddress!, bytesPerRow: w * 4, bytesPerImage: 0) }
        let prof = s.ringDensity.count == 512 ? s.ringDensity : [Float](repeating: 0, count: 512)
        prof.withUnsafeBytes { r.replace(region: MTLRegionMake2D(0, 0, 512, 1), mipmapLevel: 0, slice: i, withBytes: $0.baseAddress!, bytesPerRow: 512 * 4, bytesPerImage: 0) }
        // Mipmaps are regenerated on the render queue, ordered before the next frame.
        if let cmd = queue.makeCommandBuffer(), let blit = cmd.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: m)
            blit.generateMipmaps(for: g)
            blit.endEncoding()
            cmd.commit()
        }
        return true
    }

    /// One closed line strip per orbit (#101). The shapes only depend on the
    /// system, so they are built once; per frame, child orbits are moved to
    /// their parent's current position (a local orbit traced over one period
    /// is the same closed curve at any time).
    func buildOrbits() {
        let cache = orbitCache ?? OrbitCache(system: system, segments: orbitSegments)
        orbitCache = cache
        var pts = cache.points
        if cache.hasChildren {
            let stride = orbitSegments + 1
            for (i, parent) in cache.parents.enumerated() {
                guard let parent else { continue }
                let c = SIMD3<Float>(SystemLayout.displayPosition(ofId: parent, in: system, years: years))
                for k in i * stride..<(i + 1) * stride { pts[k] += c }
            }
        }
        let length = pts.count * MemoryLayout<Float>.stride * 3
        if let ob = orbitBuffer, ob.length == length, length > 0 {
            let dst = ob.contents().assumingMemoryBound(to: Float.self)
            for (k, p) in pts.enumerated() { dst[3 * k] = p.x; dst[3 * k + 1] = p.y; dst[3 * k + 2] = p.z }
        } else if pts.isEmpty {
            orbitBuffer = nil
        } else {
            let flat = pts.flatMap { [$0.x, $0.y, $0.z] }
            orbitBuffer = device.makeBuffer(bytes: flat, length: length)
        }
    }

    /// Display position of body `i` now.
    func displayPosition(_ i: Int) -> SIMD3<Double> {
        SystemLayout.displayPosition(ofId: system.bodies[i].id, in: system, years: years)
    }

    func viewProjection(size: CGSize) -> float4x4 {
        let (proj, view) = projectionAndView(size: size)
        return proj * view
    }

    func projectionAndView(size: CGSize) -> (float4x4, float4x4) {
        let aspect = Float(size.width / max(size.height, 1))
        let eye = SIMD3<Float>(camera.position)
        let proj = reversedInfinitePerspective(fovY: 45 * .pi / 180, aspect: aspect, near: 0.05)
        return (proj, lookAt(eye: eye, target: SIMD3<Float>(camera.target), up: SIMD3(0, 1, 0)))
    }

    /// Per-body uniforms for the current time. Without marker rings, bodies
    /// below `smallBodyMinPixels` are drawn at that size (#107).
    func bodyUniforms(size: CGSize) -> [SysBody] {
        let vp = viewProjection(size: size)
        let minPx = showsSmallBodyMarkers ? 0 : smallBodyMinPixels
        return system.bodies.enumerated().map { i, b in
            let s = i < summaries.count ? summaries[i] : nil
            var r = Float(SystemLayout.displayRadius(ofId: b.id, in: system))
            let p = SIMD3<Float>(displayPosition(i))
            if minPx > 0 {
                let w = (vp * SIMD4<Float>(p, 1)).w
                if w > 0 { r = max(r, Float(minPx / size.height / 1.2) * w) }   // ~45° fov, as markerRings
            }
            let tilt = simd_quatf(angle: b.spec.axialTiltDeg * .pi / 180, axis: SIMD3(1, 0, 0))
            // Each body spins at its own rate so they do not turn in lockstep.
            let rate = 1 + Double(i % 5) * 0.37
            let turn = simd_quatf(angle: Float((spin * rate).truncatingRemainder(dividingBy: 1) * 2 * .pi), axis: SIMD3(0, 1, 0))
            var m = float4x4(tilt * turn)
            m.columns.0 *= r; m.columns.1 *= r; m.columns.2 *= r
            m.columns.3 = SIMD4(p, 1)
            var u = SysBody()
            u.model = m
            u.centre = p
            u.radius = r
            u.atmoColor = b.spec.atmosphereColor
            u.atmoDensity = b.spec.fab.isGiant ? 0.35 : min(b.spec.atmosphereDensity, 1.5)
            if let s, s.hasRings { u.ringInner = s.ringInner; u.ringOuter = s.ringOuter; u.ringColor = s.ringColor }
            u.hasEmission = (s?.emission.isEmpty ?? true) ? 0 : 1
            return u
        }
    }

    func encode(cmd: MTLCommandBuffer, pass: MTLRenderPassDescriptor, size: CGSize, pso: SystemPipelines) {
        pass.depthAttachment.clearDepth = 0
        var frame = SysFrame()
        frame.viewProj = viewProjection(size: size)
        frame.camPos = SIMD3<Float>(camera.position)
        frame.starRadius = Float(SystemLayout.starRadius(solar: system.starRadiusSolar))
        frame.starColor = StarColor.rgb(kelvin: system.starTemperatureK)
        if let v = starState, let vari = system.variability {
            if vari.kind == .eclipsing {
                // #54: planets are not on the line of sight; they get the
                // uneclipsed light. With a drawn companion the eclipse is the
                // occultation seen from the camera; without one the disc dims.
                if !vari.hasCompanion { frame.starFlux = Float(v.luminosity) }
            } else {
                // #55: brightness follows the light curve (disc and halo
                // scale with flux relative to the cycle's peak, so the
                // brightest frame is the light maximum); the radius
                // pulsation is kept but softened so it stays secondary.
                // Planets are lit by the current flux, softened (^0.7).
                let peak = max(vari.lightCurve(samples: 96).max() ?? 1, 1e-6)
                let light = Float(pow(v.luminosity, 0.7))
                frame.starRadius *= Float(pow(v.radius, 0.4))
                frame.starColor = StarColor.rgb(kelvin: system.starTemperatureK + Float(v.temperatureOffsetK)) * light
                frame.starFlux = Float(pow(v.luminosity / peak, 0.9)) / max(light, 1e-4)
            }
        }
        if system.isHierarchical { buildOrbits() }
        if let cb = system.closeBinary {
            // #113: the star's point follows the binary's light curve.
            // Built in the background (`warmBinaryCurve`); steady until then.
            if binaryCurve == nil, cb.hasCachedLightCurve(samples: Self.binaryCurveSamples, grid: Self.binaryCurveGrid) {
                binaryCurve = cb.lightCurve(samples: Self.binaryCurveSamples, grid: Self.binaryCurveGrid)
            }
            if let curve = binaryCurve, !curve.isEmpty {
                let x = cb.phase(seconds: variabilityTime) * Double(curve.count)
                let i = Int(x) % curve.count, f = x - x.rounded(.down)
                frame.starFlux = Float(curve[i] * (1 - f) + curve[(i + 1) % curve.count] * f)
            }
        }
        if let d = system.protoplanetaryDisk {
            // #114: T Tauri accretion flicker.
            frame.starFlux *= Float(d.flickerFactor(seconds: variabilityTime))
        }
        if let w = system.starWind, w.outburstRate > 0 {
            // #112: luminous blue variable outbursts brighten the star.
            frame.starFlux *= Float(w.fluxFactor(seconds: variabilityTime))
        }
        if let ns = system.neutronStar {
            // #75: the central point flashes with the pulse; a faint steady
            // glow remains between pulses. Planets keep steady light.
            let pulse = ns.pulseIntensity(phase: ns.spinPhase(seconds: variabilityTime))
            let light = Float(0.25 + 1.6 * pulse + 2 * ns.flareIntensity(seconds: variabilityTime))
            frame.starFlux = light
        }
        let bodies = bodyUniforms(size: size)
        let n = bodies.count
        bodies.withUnsafeBytes { raw in
            if let base = raw.baseAddress { bodyBuffer.contents().copyMemory(from: base, byteCount: raw.count) }
        }
        guard let enc = cmd.makeRenderCommandEncoder(descriptor: pass) else { return }
        enc.setFragmentBytes(&frame, length: MemoryLayout<SysFrame>.stride, index: 1)
        enc.setVertexBytes(&frame, length: MemoryLayout<SysFrame>.stride, index: 1)
        enc.setVertexBuffer(bodyBuffer, offset: 0, index: 2)
        enc.setFragmentBuffer(bodyBuffer, offset: 0, index: 2)
        enc.setFragmentTexture(maps, index: 0)
        enc.setFragmentTexture(glows, index: 1)
        enc.setFragmentTexture(rings, index: 2)
        if n > 0, maps != nil {
            enc.setRenderPipelineState(pso.sphere)
            enc.setDepthStencilState(pso.depthWrite)
            enc.setCullMode(.none)
            enc.setVertexBuffer(sphere, offset: 0, index: 0)
            enc.drawIndexedPrimitives(type: .triangle, indexCount: sphereIndexCount, indexType: .uint32,
                                      indexBuffer: sphereIndices, indexBufferOffset: 0, instanceCount: n)
        }
        // Orbits, then the star, rings and halos (all depth-tested, no depth writes).
        enc.setDepthStencilState(pso.depthRead)
        enc.setCullMode(.none)
        if showOrbits, let ob = orbitBuffer, let strips = orbitCache?.ids {
            enc.setRenderPipelineState(pso.orbit)
            enc.setVertexBuffer(ob, offset: 0, index: 0)
            for (i, id) in strips.enumerated() {
                let focused = i < n ? focus == i : focusedBarycentre == id
                var c = SIMD4<Float>(0.45, 0.55, 0.75, 1) * (focused ? 0.6 : 0.28)
                enc.setVertexBytes(&c, length: 16, index: 3)
                enc.drawPrimitives(type: .lineStrip, vertexStart: i * (orbitSegments + 1), vertexCount: orbitSegments + 1)
            }
        }
        encodeBelts(enc, pso: pso)
        encodeComets(enc, pso: pso)
        encodeHabitableMarkers(enc, pso: pso, size: size)
        // Tiny bodies: a faint screen-space ring keeps them findable without
        // inflating their sphere (#36).
        let marks = markerRings(size: size)
        if !marks.isEmpty {
            enc.setRenderPipelineState(pso.orbit)
            marks.withUnsafeBytes { raw in enc.setVertexBytes(raw.baseAddress!, length: raw.count, index: 0) }
            var c = SIMD4<Float>(0.55, 0.65, 0.85, 1) * 0.45
            enc.setVertexBytes(&c, length: 16, index: 3)
            for k in 0..<(marks.count / 3 / (markerSegments + 1)) {
                enc.drawPrimitives(type: .lineStrip, vertexStart: k * (markerSegments + 1), vertexCount: markerSegments + 1)
            }
        }
        if drawStar {
            enc.setRenderPipelineState(pso.star)
            let bb = billboard()
            var comp: (SIMD3<Float>, Float, SIMD3<Float>)?
            if let c = companionBillboard(primaryRadius: frame.starRadius) { comp = c }
            // #54: the star nearer the camera is drawn last and its opaque
            // disc covers the other, so eclipses follow the camera.
            let eye = SIMD3<Float>(camera.position)
            let compNearer = comp.map { simd_length($0.0 - eye) < simd_length(eye) } ?? false
            func drawPrimary() {
                var m = bb
                enc.setVertexBytes(&m, length: MemoryLayout<float4x4>.stride, index: 3)
                enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            }
            func drawCompanion(_ c: (SIMD3<Float>, Float, SIMD3<Float>)) {
                var cf = frame
                cf.starRadius = c.1
                cf.starColor = c.2
                cf.starFlux = 1
                enc.setVertexBytes(&cf, length: MemoryLayout<SysFrame>.stride, index: 1)
                enc.setFragmentBytes(&cf, length: MemoryLayout<SysFrame>.stride, index: 1)
                var m = bb
                m.columns.3 = SIMD4(c.0, 1)
                enc.setVertexBytes(&m, length: MemoryLayout<float4x4>.stride, index: 3)
                enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
                enc.setVertexBytes(&frame, length: MemoryLayout<SysFrame>.stride, index: 1)
                enc.setFragmentBytes(&frame, length: MemoryLayout<SysFrame>.stride, index: 1)
            }
            if let c = comp, !compNearer { drawCompanion(c) }
            drawPrimary()
            if let c = comp, compNearer { drawCompanion(c) }
        }
        if n > 0, maps != nil {
            enc.setRenderPipelineState(pso.ring)
            enc.setVertexBuffer(ring, offset: 0, index: 0)
            enc.drawIndexedPrimitives(type: .triangle, indexCount: ringIndexCount, indexType: .uint32,
                                      indexBuffer: ringIndices, indexBufferOffset: 0, instanceCount: n)
            // Halo: the same sphere scaled up slightly, back faces only.
            var halo = bodies
            for i in halo.indices {
                let k: Float = 1.06
                halo[i].model.columns.0 *= k; halo[i].model.columns.1 *= k; halo[i].model.columns.2 *= k
            }
            enc.setRenderPipelineState(pso.halo)
            enc.setCullMode(.front)   // back faces: the halo stays behind and around the planet
            enc.setVertexBytes(halo, length: MemoryLayout<SysBody>.stride * n, index: 2)
            enc.setFragmentBytes(halo, length: MemoryLayout<SysBody>.stride * n, index: 2)
            enc.setVertexBuffer(sphere, offset: 0, index: 0)
            enc.drawIndexedPrimitives(type: .triangle, indexCount: sphereIndexCount, indexType: .uint32,
                                      indexBuffer: sphereIndices, indexBufferOffset: 0, instanceCount: n)
        }
        enc.endEncoding()
    }

    /// Eclipsing companion (#51) in scene units: position, display radius and
    /// colour (dimmer by its temperature, T⁴ softened like the primary).
    func companionBillboard(primaryRadius: Float) -> (SIMD3<Float>, Float, SIMD3<Float>)? {
        guard let v = system.variability, let st = starState, let off = v.companionOffset(phase: st.companionPhase) else { return nil }
        let rel = pow(v.companionTemperatureK / Double(system.starTemperatureK), 4)
        let color = StarColor.rgb(kelvin: Float(v.companionTemperatureK)) * Float(pow(rel, 0.5))
        return (SIMD3<Float>(off) * primaryRadius, primaryRadius * Float(v.companionRadiusRatio), color)
    }

    var markerSegments: Int { 24 }

    /// Bodies smaller on screen than `markerMinPixels` get a camera-facing
    /// ring of that pixel radius (line-strip points, world space).
    func markerRings(size: CGSize) -> [Float] {
        guard showsSmallBodyMarkers else { return [] }
        let vp = viewProjection(size: size)
        let f = simd_normalize(SIMD3<Float>(camera.position - camera.target) + SIMD3(0, 1e-6, 0))
        let right = simd_normalize(simd_cross(SIMD3<Float>(0, 1, 0), f) + SIMD3(1e-6, 0, 0))
        let up = simd_cross(f, right)
        var pts: [Float] = []
        for (i, b) in system.bodies.enumerated() {
            let p = SIMD3<Float>(displayPosition(i))
            let c = vp * SIMD4<Float>(p, 1)
            guard c.w > 0 else { continue }
            let r = Float(SystemLayout.displayRadius(ofId: b.id, in: system))
            let pixels = Double(r / c.w) * size.height * 1.2   // ~projected radius at 45° fov
            guard pixels < Self.markerMinPixels else { continue }
            let world = Float(Self.markerMinPixels / size.height / 1.2) * c.w
            for k in 0...markerSegments {
                let a = Float(k) / Float(markerSegments) * 2 * .pi
                let q = p + (right * cos(a) + up * sin(a)) * world
                pts += [q.x, q.y, q.z]
            }
        }
        return pts
    }

    /// Camera-facing frame at the origin for the star billboard.
    func billboard() -> float4x4 {
        let f = simd_normalize(SIMD3<Float>(camera.position))
        let right = simd_normalize(simd_cross(SIMD3<Float>(0, 1, 0), f) + SIMD3(1e-6, 0, 0))
        let up = simd_cross(f, right)
        return float4x4(columns: (SIMD4(right, 0), SIMD4(up, 0), SIMD4(f, 0), SIMD4(0, 0, 0, 1)))
    }
}
