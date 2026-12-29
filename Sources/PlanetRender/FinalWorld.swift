import Foundation
import Metal
import PlanetCore
import simd

/// The world at full detail for final renders (#158): the global layer
/// simulated on a fine field and the GPU buffers both final-render modes
/// sample (`worldSample` in `70_World.metal`). Build once per planet and
/// seed; building takes seconds (N = 768: ~15 s on an M1), so call it off
/// the main actor.
@_spi(Diagnostics) public final class FinalWorld: @unchecked Sendable {
    public let spec: PlanetSpec
    public let fields: GlobalFields?
    let ctx: GPUContext
    let plates: MTLBuffer
    let field: MTLBuffer
    let storms: MTLBuffer
    let params: GPUPlanetParams

    /// Field size for final renders: 4× the real-time default (≈ 13 km cells
    /// on an Earth-sized planet instead of ≈ 52 km).
    public static let defaultFieldResolution = 768

    public init(device: MTLDevice, spec: PlanetSpec, fieldResolution n: Int = FinalWorld.defaultFieldResolution) throws {
        self.spec = spec
        let ctx = try GPUContext(device: device, library: try ShaderLibrary.make(device: device))
        self.ctx = ctx
        plates = try PlanetCompute.platesBuffer(spec, ctx: ctx)
        let empty = try PlanetCompute.emptyField(ctx: ctx)
        let sun = SIMD3<Double>(1, 0.15, 0.35)
        var p = PlanetRenderer.params(spec: spec, waterLevel: 0, fieldN: 0, sunDirection: sun)
        let water = PlanetCompute.waterLevel(spec, ctx: ctx, plates: plates, field: empty, params: p)
        p = PlanetRenderer.params(spec: spec, waterLevel: water, fieldN: 0, sunDirection: sun)
        var buf = empty
        var f: GlobalFields?
        if spec.fab.kind == .solid || spec.fab.kind == .micro {
            let inputs = PlanetRenderer.globalInputs(spec: spec, n: n, waterLevel: water, ctx: ctx,
                                                     plates: plates, field: empty, params: p)
            let sim = PlanetRenderer.simulate(inputs)
            if let b = PlanetRenderer.packFields(sim, spec: spec, device: device) {
                buf = b
                p.fieldN = Int32(sim.grid.n)
                f = sim
            }
        }
        fields = f
        field = buf
        params = p
        storms = try GiantStormBuffer.make(device: device, spec: spec).buffer
    }

    /// Full-detail maps on an equirectangular grid (height = width / 2).
    public struct Maps: Sendable {
        public let width: Int, height: Int
        /// Linear RGB albedo and water mask (A), 4 floats per texel.
        public let albedo: [Float]
        /// Planet-frame normal (xyz) and built-up share (w).
        public let normal: [Float]
        /// Height (x) and night emission (y).
        public let heightLights: [Float]
    }

    /// Bakes the maps in bands of rows, one short command buffer each, so a
    /// large bake never trips the GPU watchdog. `progress` gets 0…1.
    public func bakeMaps(width: Int, progress: ((Double) -> Void)? = nil) throws -> Maps {
        let w = max(width, 16), h = w / 2
        func tex(_ f: MTLPixelFormat) throws -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: w, height: h, mipmapped: false)
            d.usage = [.shaderWrite, .shaderRead]
            d.storageMode = .shared
            guard let t = ctx.device.makeTexture(descriptor: d) else { throw RenderError.allocationFailed("final world map") }
            return t
        }
        let albedo = try tex(.rgba16Float), normal = try tex(.rgba16Float), height = try tex(.rg32Float)
        guard let fn = ctx.library.makeFunction(name: "worldMaps") else { throw RenderError.missingFunction("worldMaps") }
        let pso = try ctx.device.makeComputePipelineState(function: fn)
        // ~2M texels per band keeps each buffer well under a second on an M1.
        let band = max(1, min(h, 2_000_000 / w))
        var p = params
        var y0 = 0
        while y0 < h {
            let rows = min(band, h - y0)
            guard let cmd = ctx.queue.makeCommandBuffer(), let enc = cmd.makeComputeCommandEncoder() else {
                throw RenderError.allocationFailed("command buffer")
            }
            var size = SIMD3<UInt32>(UInt32(w), UInt32(h), UInt32(y0))
            enc.setComputePipelineState(pso)
            enc.setBytes(&p, length: MemoryLayout<GPUPlanetParams>.stride, index: 0)
            enc.setBuffer(plates, offset: 0, index: 1)
            enc.setBuffer(plates, offset: FeatureBuffer.offset, index: 7)
            enc.setBuffer(field, offset: 0, index: 6)
            enc.setBuffer(storms, offset: 0, index: 5)
            enc.setBytes(&size, length: MemoryLayout<SIMD3<UInt32>>.stride, index: 3)
            enc.setTexture(albedo, index: 0)
            enc.setTexture(normal, index: 1)
            enc.setTexture(height, index: 2)
            enc.dispatchThreads(MTLSize(width: w, height: rows, depth: 1),
                                threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
            enc.endEncoding()
            cmd.commit(); cmd.waitUntilCompleted()
            if let e = cmd.error { throw e }
            y0 += rows
            progress?(Double(y0) / Double(h))
        }
        func read(_ t: MTLTexture, channels: Int, half: Bool) -> [Float] {
            let n = w * h * channels
            if half {
                var raw = [Float16](repeating: 0, count: n)
                raw.withUnsafeMutableBytes { t.getBytes($0.baseAddress!, bytesPerRow: w * channels * 2,
                                                       from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0) }
                return raw.map(Float.init)
            }
            var raw = [Float](repeating: 0, count: n)
            raw.withUnsafeMutableBytes { t.getBytes($0.baseAddress!, bytesPerRow: w * channels * 4,
                                                   from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0) }
            return raw
        }
        return Maps(width: w, height: h, albedo: read(albedo, channels: 4, half: true),
                    normal: read(normal, channels: 4, half: true), heightLights: read(height, channels: 2, half: false))
    }
}
