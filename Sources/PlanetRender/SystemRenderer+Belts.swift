import Metal
import PlanetCore
import simd

// Swift mirrors of SystemBelts.metal structs.
struct BeltFrame {
    var years: Float = 0
    var starMass: Float = 1
    var pointScale: Float = 2.5
    var brightness: Float = 1
}

struct BandParams {
    var r0: Float = 0, r1: Float = 1
    var l0: Float = 0, l1: Float = 0, l2: Float = 0, l3: Float = 0
    var intensity: Float = 0
    var mode: Int32 = 0
    var tint = SIMD3<Float>()
    var pad: Float = 0
}

extension SystemRenderer {
    /// Particle orbits for every belt, one contiguous range each.
    func buildBelts() {
        var flat: [Float] = []
        var ranges: [Range<Int>] = []
        for belt in system.belts {
            let start = flat.count / 8
            let kind: Float = belt.composition == .rocky ? 0 : belt.composition == .icy ? 1 : 2
            for p in BeltParticles.generate(belt, in: system) {
                flat += [Float(p.a), Float(p.e), Float(p.inclination), Float(p.node), Float(p.periapsis),
                         Float(p.meanAnomaly), Float(p.size), kind]
            }
            ranges.append(start..<(flat.count / 8))
        }
        beltRanges = ranges
        beltBuffer = flat.isEmpty ? nil : device.makeBuffer(bytes: flat, length: flat.count * 4)
    }

    /// Belts (dust band + particles) and the habitable zone; called after the
    /// opaque planets with depth reads only, all additive.
    func encodeBelts(_ enc: MTLRenderCommandEncoder, pso: SystemPipelines) {
        if showHabitableZone, system.blackHole == nil {
            let hz = system.habitableZone
            var p = BandParams()
            p.r0 = Float(hz.optimisticInnerAU); p.r1 = Float(hz.optimisticOuterAU)
            p.l0 = p.r0; p.l1 = Float(hz.conservativeInnerAU); p.l2 = Float(hz.conservativeOuterAU); p.l3 = p.r1
            p.intensity = habitableZoneIntensity
            p.mode = 1
            drawBand(enc, pso: pso, &p)
        }
        guard showBelts, !system.belts.isEmpty else { return }
        for (i, belt) in system.belts.enumerated() {
            var p = BandParams()
            p.r0 = Float(belt.innerAU); p.r1 = Float(belt.outerAU)
            p.l0 = p.r0; p.l1 = p.r1
            // Dust brightness grows slowly with mass; debris disks glow most.
            let base: Float = belt.composition == .dusty ? 0.05 : 0.012
            p.intensity = base * Float(min(max(1 + log10(max(belt.massEarth, 1e-6) / 1e-3) * 0.25, 0.4), 2))
            p.tint = belt.composition == .icy ? SIMD3(0.55, 0.6, 0.7) : belt.composition == .dusty ? SIMD3(1, 0.7, 0.5) : SIMD3(0.7, 0.62, 0.52)
            drawBand(enc, pso: pso, &p)
            guard let buf = beltBuffer, beltRanges.indices.contains(i), !beltRanges[i].isEmpty else { continue }
            var f = BeltFrame()
            f.years = Float(years)
            f.starMass = Float(system.starMassSolar)
            f.brightness = belt.composition == .dusty ? 0.5 : 0.8
            enc.setRenderPipelineState(pso.belt)
            enc.setVertexBuffer(buf, offset: 0, index: 0)
            enc.setVertexBytes(&f, length: MemoryLayout<BeltFrame>.stride, index: 3)
            enc.drawPrimitives(type: .point, vertexStart: beltRanges[i].lowerBound, vertexCount: beltRanges[i].count)
        }
    }

    private func drawBand(_ enc: MTLRenderCommandEncoder, pso: SystemPipelines, _ p: inout BandParams) {
        enc.setRenderPipelineState(pso.band)
        enc.setVertexBuffer(ring, offset: 0, index: 0)
        enc.setVertexBytes(&p, length: MemoryLayout<BandParams>.stride, index: 3)
        enc.setFragmentBytes(&p, length: MemoryLayout<BandParams>.stride, index: 3)
        enc.drawIndexedPrimitives(type: .triangle, indexCount: ringIndexCount, indexType: .uint32,
                                  indexBuffer: ringIndices, indexBufferOffset: 0)
    }
}

extension SystemRenderer {
    /// Distance from the star in AU of the ecliptic point under a view pixel
    /// (origin top left), or nil when the ray misses the plane or the view is
    /// nearly edge-on (the plane then gives no stable answer).
    public func eclipticAU(at point: CGPoint, viewSize: CGSize) -> Double? {
        let eye = camera.position
        let fwd = simd_normalize(camera.target - eye)
        let right = simd_normalize(simd_cross(fwd, SIMD3(0, 1, 0)))
        let up = simd_cross(right, fwd)
        let t = tan(45 * Double.pi / 180 / 2), aspect = viewSize.width / max(viewSize.height, 1)
        let x = point.x / viewSize.width * 2 - 1, y = 1 - point.y / viewSize.height * 2
        let dir = simd_normalize(fwd + right * (x * t * aspect) + up * (y * t))
        guard abs(dir.y) > 0.02 else { return nil }
        let s = -eye.y / dir.y
        guard s > 0 else { return nil }
        let hit = eye + dir * s
        return SystemLayout.au(displayRadius: simd_length(SIMD2(hit.x, hit.z)))
    }

    /// Index into `system.belts` of the belt under a view pixel, or nil.
    /// Hosts use it for hover labels; bodies take precedence (`body(at:viewSize:)`).
    public func belt(at point: CGPoint, viewSize: CGSize) -> Int? {
        guard showBelts, let au = eclipticAU(at: point, viewSize: viewSize) else { return nil }
        return system.belts.firstIndex { au >= $0.innerAU && au <= $0.outerAU }
    }

    /// Whether the habitable zone is under a view pixel (only when shown).
    public func isInHabitableZone(at point: CGPoint, viewSize: CGSize) -> Bool {
        guard showHabitableZone, system.blackHole == nil, let au = eclipticAU(at: point, viewSize: viewSize) else { return false }
        return system.habitableZone.habitability(au: au) > 0
    }

    /// Screen-space rings around bodies inside the habitable zone: a little
    /// larger than the body, never smaller than 9 px. Returns (points, level)
    /// where level is 1 (conservative) or 0.5 (optimistic) per ring.
    func habitableMarkers(size: CGSize) -> ([Float], [Double]) {
        guard showHabitableZone, showsHabitableMarkers, system.blackHole == nil else { return ([], []) }
        let vp = viewProjection(size: size)
        let f = simd_normalize(SIMD3<Float>(camera.position - camera.target) + SIMD3(0, 1e-6, 0))
        let right = simd_normalize(simd_cross(SIMD3<Float>(0, 1, 0), f) + SIMD3(1e-6, 0, 0))
        let up = simd_cross(f, right)
        var pts: [Float] = [], levels: [Double] = []
        for (i, b) in system.bodies.enumerated() {
            let h = system.habitability(of: b)
            // setVertexBytes stays under 4 KB (12 rings × 25 points × 12 B).
            guard h > 0, levels.count < 12 else { continue }
            let p = SIMD3<Float>(displayPosition(i))
            let c = vp * SIMD4<Float>(p, 1)
            guard c.w > 0 else { continue }
            let r = Float(SystemLayout.displayRadius(ofId: b.id, in: system))
            let world = max(r * 1.6, Float(9 / size.height / 1.2) * c.w)
            for k in 0...markerSegments {
                let a = Float(k) / Float(markerSegments) * 2 * .pi
                let q = p + (right * cos(a) + up * sin(a)) * world
                pts += [q.x, q.y, q.z]
            }
            levels.append(h)
        }
        return (pts, levels)
    }

    func encodeHabitableMarkers(_ enc: MTLRenderCommandEncoder, pso: SystemPipelines, size: CGSize) {
        let (pts, levels) = habitableMarkers(size: size)
        guard !pts.isEmpty else { return }
        enc.setRenderPipelineState(pso.orbit)
        pts.withUnsafeBytes { raw in enc.setVertexBytes(raw.baseAddress!, length: raw.count, index: 0) }
        for (k, h) in levels.enumerated() {
            var c = SIMD4<Float>(0.35, 0.9, 0.5, 1) * (h >= 1 ? 0.55 : 0.3)
            enc.setVertexBytes(&c, length: 16, index: 3)
            enc.drawPrimitives(type: .lineStrip, vertexStart: k * (markerSegments + 1), vertexCount: markerSegments + 1)
        }
    }
}
