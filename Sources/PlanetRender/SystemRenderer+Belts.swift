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
