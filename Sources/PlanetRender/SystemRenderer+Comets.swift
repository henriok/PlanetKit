import Metal
import PlanetCore
import simd

/// Comets in the system view (#115): a coma, a straight blue ion tail
/// pointing away from the star and a curved yellowish dust tail lagging
/// along the orbit, both growing towards perihelion. Points are built on
/// the CPU each frame (a few hundred per comet) and drawn with the additive
/// belt-particle pipeline; positions use the compressed display distances.
extension SystemRenderer {
    /// Display-space point (x, y, z, size) and colour (r, g, b, kind) pairs,
    /// in the `BeltParticle` layout's place: see `sysCometVertex`.
    func cometPoints() -> [SIMD4<Float>] {
        var out: [SIMD4<Float>] = []
        let m = system.starMassSolar, l = system.starLuminositySolar
        func display(_ au: SIMD3<Double>) -> SIMD3<Double> {
            let d = simd_length(au)
            return d > 0 ? au / d * SystemLayout.orbitRadius(au: d) : au
        }
        for c in system.comets {
            let pAU = c.positionAU(years: years, starMassSolar: m)
            let r = simd_length(pAU)
            let act = c.activity(au: r, luminositySolar: l)
            let head = display(pAU)
            let away = simd_normalize(head)
            let vel = c.velocityDirection(years: years, starMassSolar: m)
            let len = c.tailLength(au: r, luminositySolar: l) * simd_length(head) + 0.4 * act
            // Nucleus + coma.
            out.append(SIMD4(SIMD3<Float>(head), Float(0.8 + 2.5 * act)))
            out.append(SIMD4(0.85, 0.95, 1.0, Float(0.6 + 1.4 * act)))
            guard act > 0.01 else { continue }
            // Ion tail: straight away from the star, blue.
            let n = 60
            for k in 1...n {
                let t = Double(k) / Double(n)
                let p = head + away * (len * t)
                out.append(SIMD4(SIMD3<Float>(p), Float(1.6 + 1.5 * t)))
                out.append(SIMD4(0.35, 0.6, 1.0, Float(act * 0.45 * (1 - t) * (1 - t))))
            }
            // Dust tail: away from the star, bending back against the motion.
            for k in 1...n {
                let t = Double(k) / Double(n)
                let p = head + away * (0.65 * len * t) - vel * (0.35 * len * t * t)
                out.append(SIMD4(SIMD3<Float>(p), Float(1.8 + 2.5 * t)))
                out.append(SIMD4(1.0, 0.85, 0.55, Float(act * 0.55 * (1 - t))))
            }
        }
        return out
    }

    /// Orbit lines of the comets as display-space line strips.
    func cometOrbitStrips(segments: Int = 160) -> [Float] {
        var out: [Float] = []
        for c in system.comets {
            let b = c.orbitBody
            for k in 0...segments {
                // Sample the eccentric anomaly evenly: smooth near perihelion.
                let E = Double(k) / Double(segments) * 2 * .pi
                let M = E - c.eccentricity * sin(E)
                let au = Orbit.positionAU(of: b, meanAnomaly: M)
                let d = simd_length(au)
                let p = d > 0 ? au / d * SystemLayout.orbitRadius(au: d) : au
                out += [Float(p.x), Float(p.y), Float(p.z)]
            }
        }
        return out
    }

    func encodeComets(_ enc: MTLRenderCommandEncoder, pso: SystemPipelines) {
        guard !system.comets.isEmpty else { return }
        let segments = 160
        if showOrbits {
            let strips = cometOrbitStrips(segments: segments)
            if let buf = device.makeBuffer(bytes: strips, length: strips.count * 4) {
                enc.setRenderPipelineState(pso.orbit)
                enc.setVertexBuffer(buf, offset: 0, index: 0)
                var col = SIMD4<Float>(0.55, 0.6, 0.7, 1) * 0.16
                enc.setVertexBytes(&col, length: 16, index: 3)
                for i in 0..<system.comets.count {
                    enc.drawPrimitives(type: .lineStrip, vertexStart: i * (segments + 1), vertexCount: segments + 1)
                }
            }
        }
        let pts = cometPoints()
        guard !pts.isEmpty, let buf = device.makeBuffer(bytes: pts, length: pts.count * 16) else { return }
        enc.setRenderPipelineState(pso.comet)
        enc.setVertexBuffer(buf, offset: 0, index: 0)
        enc.drawPrimitives(type: .point, vertexStart: 0, vertexCount: pts.count / 2)
    }
}
