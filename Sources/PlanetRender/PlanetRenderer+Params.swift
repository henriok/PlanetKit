import Metal
import MetalKit
import PlanetCore
import simd

extension PlanetRenderer {
    /// Maps the requested water coverage to a sea level by sampling heights on the GPU.
    func computeWaterLevel() -> Float {
        guard spec.fab.kind == .solid || spec.fab.kind == .micro, spec.waterCoverage > 0.001 else { return -10 }
        // Authored land draws the coastline itself (#94): sea level at the datum.
        if FeatureBuffer.hasAuthoredLand(spec) { return 0 }
        let count = 8192
        guard let out = device.makeBuffer(length: count * 4, options: .storageModeShared),
              let pso = try? device.makeComputePipelineState(function: library.makeFunction(name: "sampleHeights")!),
              let cmd = queue.makeCommandBuffer(), let enc = cmd.makeComputeCommandEncoder() else { return 0 }
        var p = baseParams()
        enc.setComputePipelineState(pso)
        enc.setBytes(&p, length: MemoryLayout<GPUPlanetParams>.stride, index: 0)
        enc.setBuffer(platesBuffer, offset: 0, index: 1)
        enc.setBuffer(platesBuffer, offset: FeatureBuffer.offset, index: 7)
        enc.setBuffer(fieldBuffer, offset: 0, index: 6)
        enc.setBuffer(out, offset: 0, index: 2)
        enc.dispatchThreads(MTLSize(width: count, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 64, height: 1, depth: 1))
        enc.endEncoding()
        cmd.commit(); cmd.waitUntilCompleted()
        let values = UnsafeBufferPointer(start: out.contents().assumingMemoryBound(to: Float.self), count: count).sorted()
        let i = min(count - 1, Int(Float(count) * spec.waterCoverage))
        return values[i]
    }

    /// Terrain height under a direction (normalised units), evaluated on the GPU.
    func surfaceHeight(at dir: SIMD3<Double>) -> Float {
        guard spec.fab.kind == .solid || spec.fab.kind == .micro,
              let io = device.makeBuffer(length: 32, options: .storageModeShared),
              let pso = try? device.makeComputePipelineState(function: library.makeFunction(name: "heightAt")!),
              let cmd = queue.makeCommandBuffer(), let enc = cmd.makeComputeCommandEncoder() else { return 0 }
        io.contents().assumingMemoryBound(to: SIMD4<Float>.self)[0] = SIMD4(SIMD3<Float>(dir), 0)
        var p = baseParams()
        enc.setComputePipelineState(pso)
        enc.setBytes(&p, length: MemoryLayout<GPUPlanetParams>.stride, index: 0)
        enc.setBuffer(platesBuffer, offset: 0, index: 1)
        enc.setBuffer(platesBuffer, offset: FeatureBuffer.offset, index: 7)
        enc.setBuffer(fieldBuffer, offset: 0, index: 6)
        enc.setBuffer(io, offset: 0, index: 2)
        enc.dispatchThreads(MTLSize(width: 1, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 1, height: 1, depth: 1))
        enc.endEncoding()
        cmd.commit(); cmd.waitUntilCompleted()
        return io.contents().assumingMemoryBound(to: SIMD4<Float>.self)[1].x
    }

    /// Terrain heights (normalised units) for many directions in one GPU pass.
    /// `octaves` 0 evaluates only the global layer without fractal detail.
    public func terrainHeights(at dirs: [SIMD3<Float>], octaves: Int) -> [Float] {
        guard !dirs.isEmpty,
              let din = device.makeBuffer(length: dirs.count * 16, options: .storageModeShared),
              let out = device.makeBuffer(length: dirs.count * 4, options: .storageModeShared),
              let pso = try? device.makeComputePipelineState(function: library.makeFunction(name: "heightsAt")!),
              let cmd = queue.makeCommandBuffer(), let enc = cmd.makeComputeCommandEncoder() else { return [] }
        let p4 = din.contents().assumingMemoryBound(to: SIMD4<Float>.self)
        for (i, d) in dirs.enumerated() { p4[i] = SIMD4(d, 0) }
        var p = baseParams()
        var oct = Int32(octaves)
        enc.setComputePipelineState(pso)
        enc.setBytes(&p, length: MemoryLayout<GPUPlanetParams>.stride, index: 0)
        enc.setBuffer(platesBuffer, offset: 0, index: 1)
        enc.setBuffer(platesBuffer, offset: FeatureBuffer.offset, index: 7)
        enc.setBuffer(fieldBuffer, offset: 0, index: 6)
        enc.setBuffer(din, offset: 0, index: 2)
        enc.setBuffer(out, offset: 0, index: 3)
        enc.setBytes(&oct, length: 4, index: 4)
        enc.dispatchThreads(MTLSize(width: dirs.count, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 64, height: 1, depth: 1))
        enc.endEncoding()
        cmd.commit(); cmd.waitUntilCompleted()
        return Array(UnsafeBufferPointer(start: out.contents().assumingMemoryBound(to: Float.self), count: dirs.count))
    }

    /// Normalised mountain amplitude in planet radii.
    var mountainScale: Float { Self.mountainScale(spec) }

    nonisolated static func mountainScale(_ spec: PlanetSpec) -> Float {
        let km = spec.fab.isGiant ? 0 : spec.mountainHeightKm
        return km / Float(spec.radiusKm)
    }

    func baseParams() -> GPUPlanetParams {
        Self.params(spec: spec, waterLevel: waterLevel, fieldN: fieldN, sunDirection: sunDirection)
    }

    /// Shader parameters for a spec; pure, so summaries can be built off the main actor.
    nonisolated static func params(spec s: PlanetSpec, waterLevel: Float, fieldN: Int32,
                                   sunDirection: SIMD3<Double>) -> GPUPlanetParams {
        var p = GPUPlanetParams()
        let mountainScale = Self.mountainScale(s)
        var rng = SplitMix(seed: s.seed)
        p.seedOffset = SIMD3(Float(rng.unit() * 200), Float(rng.unit() * 200), Float(rng.unit() * 200))
        p.radiusKm = Float(s.radiusKm)
        p.waterLevel = waterLevel
        p.mountainScale = mountainScale
        p.rockColor = s.rockColor
        p.vegetation = s.vegetation
        p.vegColor = s.vegetationColor
        p.craterDensity = s.craterDensity
        p.oceanColor = s.oceanColor
        p.cloudCoverage = s.cloudCoverage
        p.atmoColor = s.atmosphereColor
        p.atmoDensity = s.atmosphereDensity
        p.bandA = s.bandColorA
        p.bandB = s.bandColorB
        p.iceCoverage = s.iceCoverage
        p.kind = s.fab.kind == .gasGiant || s.fab.kind == .brownDwarf ? 1 : (s.fab.kind == .iceGiant ? 2 : 0)
        p.plateCount = Int32(s.fab.isGiant ? 0 : min(s.plateCount, 64))
        p.ringInner = s.ringInnerRadii
        p.ringOuter = s.ringOuterRadii
        p.hasRings = s.hasRings ? 1 : 0
        p.fieldN = fieldN
        p.population = s.fab.isGiant ? 0 : s.population
        p.techLevel = s.techLevel
        if s.fab.isGiant, let i = Array("QRSTUVW").firstIndex(of: s.fab.physical) { p.giantClass = Int32(i) }
        // Protoplanets: no settlements; F:O uses Jupiter-like banding (class T) plus its own glow.
        p.proto = s.fab.physical == "N" ? 1 : (s.fab.physical == "O" ? 2 : 0)
        if p.proto != 0 { p.population = 0 }
        if p.proto == 2 { p.giantClass = 4 }
        p.cloudColor = s.cloudColor
        p.haze = s.haze
        p.volcanism = s.fab.isGiant ? 0 : s.volcanism
        p.aurora = s.aurora
        // Dry rocky worlds with air but no water (F:E/I): wind-shaped deserts.
        // Icy worlds (F:C/D/H/L): a cracked ice shell instead of rock.
        if !s.fab.isGiant && p.proto == 0 {
            if "AEI".contains(s.fab.physical) && s.atmosphereDensity > 0.05 && s.waterCoverage < 0.02 { p.surfaceStyle = 1 }
            if "CDHL".contains(s.fab.physical) && s.waterCoverage < 0.02 { p.surfaceStyle = 2 }
        }
        p.sunColor = StarColor.rgb(kelvin: s.starTemperatureK) * StarLook.sunLightGain * Self.daylightScale(insolation: s.insolation)
        p.sunDir = SIMD3<Float>(simd_normalize(sunDirection))
        p.sunAngularRadius = s.starAngularDiameterDeg * .pi / 360
        p.stormCount = s.fab.isGiant ? Int32(GiantStorms.storms(for: s).count) : 0
        applyAuthoredLook(s, to: &p)
        return p
    }

    /// Authored look fields (#94 step 2): band palette, ring colour, opacity
    /// and gaps, authored ice caps. Fields left unset keep the procedural look.
    nonisolated static func applyAuthoredLook(_ s: PlanetSpec, to p: inout GPUPlanetParams) {
        if let c = s.ringColor { p.ringColor = c } else { p.ringColor = simd_mix(s.bandColorA, SIMD3(0.9, 0.85, 0.78), SIMD3(repeating: 0.5)) }
        p.ringOpacity = min(max(s.ringOpacity ?? 1, 0), 1)
        let span = max(s.ringOuterRadii - s.ringInnerRadii, 1e-4)
        let gaps = (s.ringGaps ?? []).compactMap { g -> SIMD4<Float>? in
            guard g.count >= 2 else { return nil }
            return SIMD4((g[0] - s.ringInnerRadii) / span, (g[1] - s.ringInnerRadii) / span, 0, 0)
        }.prefix(4)
        withUnsafeMutableBytes(of: &p.ringGaps) { raw in
            let ptr = raw.bindMemory(to: SIMD4<Float>.self)
            for (i, g) in gaps.enumerated() { ptr[i] = g }
        }
        p.ringGapCount = Int32(gaps.count)
        let palette = (s.bandColors ?? []).prefix(6)
        withUnsafeMutableBytes(of: &p.bandPalette) { raw in
            let ptr = raw.bindMemory(to: SIMD4<Float>.self)
            for (i, c) in palette.enumerated() { ptr[i] = SIMD4(c, 0) }
        }
        p.bandPaletteCount = palette.count >= 2 ? Int32(palette.count) : 0
        if let t = s.bandTurbulence { p.bandTurbulence = max(t, 0) }
        // Galaxy Simulator counts belts and zones per hemisphere pair; the
        // shader's band frequency is per radian of latitude-sine.
        if let n = s.bandCount, n > 0 { p.bandCountOverride = Float(n) * 1.6 }
        if let cap = s.features.first(where: { $0.kind == .iceCap }), let lat = cap.latitudeDeg {
            p.iceLatitude = Float(sin(min(max(abs(lat), 1), 89.9) * .pi / 180))
        }
        if let h = s.highlandColor { p.highland = SIMD4(h, 1) }
        p.featureCount = Int32(FeatureBuffer.gpuFeatures(for: s).count)
    }

    /// Daylight brightness relative to Earth for a stellar flux (1 = Earth).
    /// Compressed (like an eye that adapts partly) so dim and bright stars stay
    /// readable: TRAPPIST-1e (0.66) looks dimmer, Mercury (6.7) brighter.
    nonisolated static func daylightScale(insolation: Float) -> Float {
        min(StarLook.daylightMax, max(StarLook.daylightMin, pow(max(insolation, 0), StarLook.daylightExponent)))
    }
}

enum StarColor: Sendable {
    /// Approximate blackbody colour (Tanner Helland fit), normalised.
    nonisolated static func rgb(kelvin: Float) -> SIMD3<Float> {
        let t = kelvin / 100
        var r: Float, g: Float, b: Float
        if t <= 66 { r = 255; g = 99.47 * log(t) - 161.12 } else {
            r = 329.7 * pow(t - 60, -0.1332); g = 288.12 * pow(t - 60, -0.0755)
        }
        if t >= 66 { b = 255 } else if t <= 19 { b = 0 } else { b = 138.52 * log(t - 10) - 305.04 }
        let c = SIMD3<Float>(r, g, b).clamped(lowerBound: .zero, upperBound: SIMD3(repeating: 255)) / 255
        return c / max(c.max(), 0.001)
    }

    /// The colour a star is *shown* in, shared by every view (system view,
    /// realistic and cinematic close-ups): the pale blackbody hue pushed
    /// towards the conventional spectral-class colours (G yellow-white,
    /// K orange, M red-orange, A white-blue, O/B blue). Normalised (max 1).
    /// Shaders derive the rest of the palette from it (`starGlow`,
    /// `starEmber`). Planet lighting keeps the physical `rgb`.
    nonisolated static func display(kelvin: Float) -> SIMD3<Float> {
        let c = rgb(kelvin: kelvin), e = c.z > c.x ? StarLook.tintExponentHot : StarLook.tintExponent
        let t = SIMD3<Float>(pow(c.x, e), pow(c.y, e), pow(c.z, e))
        return t / max(t.max(), 0.001)
    }
}
