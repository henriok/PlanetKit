import Metal
import PlanetCore
import simd

/// Device, queue and compiled planet shaders. Metal objects are thread-safe
/// for this use (one command buffer per call), so this can cross actors.
struct GPUContext: @unchecked Sendable {
    let device: MTLDevice
    let queue: MTLCommandQueue
    let library: MTLLibrary

    init(device: MTLDevice, library: MTLLibrary) throws {
        self.init(device: device, queue: try device.makeQueue(), library: library)
    }

    init(device: MTLDevice, queue: MTLCommandQueue, library: MTLLibrary) {
        self.device = device
        self.queue = queue
        self.library = library
    }

    /// Runs one compute kernel synchronously.
    func run(_ kernel: String, threads: MTLSize, group: MTLSize,
             _ bind: (MTLComputeCommandEncoder) -> Void) -> Bool {
        guard let fn = library.makeFunction(name: kernel),
              let pso = try? device.makeComputePipelineState(function: fn),
              let cmd = queue.makeCommandBuffer(), let enc = cmd.makeComputeCommandEncoder() else { return false }
        enc.setComputePipelineState(pso)
        bind(enc)
        enc.dispatchThreads(threads, threadsPerThreadgroup: group)
        enc.endEncoding()
        cmd.commit(); cmd.waitUntilCompleted()
        return true
    }
}

/// GPU and CPU steps behind a planet's look, free of the renderer's main-actor
/// state so summaries can be built in the background.
enum PlanetCompute {
    static func platesBuffer(_ spec: PlanetSpec, ctx: GPUContext) throws -> MTLBuffer {
        let buf = try ctx.device.makeBuffer(length: FeatureBuffer.platesLength, label: "plates")
        FeatureBuffer.fill(buf, spec: spec)
        return buf
    }

    static func emptyField(ctx: GPUContext) throws -> MTLBuffer {
        try ctx.device.makeBuffer(length: 64, options: .storageModeShared, label: "global field")
    }

    /// Sea level for the requested water coverage, from sampled heights.
    static func waterLevel(_ spec: PlanetSpec, ctx: GPUContext, plates: MTLBuffer, field: MTLBuffer,
                           params: GPUPlanetParams) -> Float {
        guard spec.fab.kind == .solid || spec.fab.kind == .micro, spec.waterCoverage > 0.001 else { return -10 }
        if FeatureBuffer.hasAuthoredLand(spec) { return 0 }
        let count = 8192
        guard let out = ctx.device.makeBuffer(length: count * 4, options: .storageModeShared) else { return 0 }
        var p = params
        let ok = ctx.run("sampleHeights", threads: MTLSize(width: count, height: 1, depth: 1),
                         group: MTLSize(width: 64, height: 1, depth: 1)) { enc in
            enc.setBytes(&p, length: MemoryLayout<GPUPlanetParams>.stride, index: 0)
            enc.setBuffer(plates, offset: 0, index: 1)
            enc.setBuffer(plates, offset: FeatureBuffer.offset, index: 7)
            enc.setBuffer(field, offset: 0, index: 6)
            enc.setBuffer(out, offset: 0, index: 2)
        }
        guard ok else { return 0 }
        let values = UnsafeBufferPointer(start: out.contents().assumingMemoryBound(to: Float.self), count: count).sorted()
        return values[min(count - 1, Int(Float(count) * spec.waterCoverage))]
    }

    /// Terrain heights for many directions in one pass (`octaves` 0 = global layer only).
    static func terrainHeights(at dirs: [SIMD3<Float>], octaves: Int, ctx: GPUContext, plates: MTLBuffer,
                               field: MTLBuffer, params: GPUPlanetParams) -> [Float] {
        sample("heightsAt", at: dirs, octaves: octaves, ctx: ctx, plates: plates, field: field, params: params)
    }

    /// Melt share 0…1 of a solid protoplanet's magma ocean (#105), as in the summary emission map.
    static func melt(at dirs: [SIMD3<Float>], ctx: GPUContext, plates: MTLBuffer,
                     field: MTLBuffer, params: GPUPlanetParams) -> [Float] {
        sample("meltAt", at: dirs, octaves: 0, ctx: ctx, plates: plates, field: field, params: params)
    }

    /// One float per direction from a kernel with the `heightsAt` bindings.
    private static func sample(_ kernel: String, at dirs: [SIMD3<Float>], octaves: Int, ctx: GPUContext, plates: MTLBuffer,
                               field: MTLBuffer, params: GPUPlanetParams) -> [Float] {
        guard !dirs.isEmpty,
              let din = ctx.device.makeBuffer(length: dirs.count * 16, options: .storageModeShared),
              let out = ctx.device.makeBuffer(length: dirs.count * 4, options: .storageModeShared) else { return [] }
        let p4 = din.contents().assumingMemoryBound(to: SIMD4<Float>.self)
        for (i, d) in dirs.enumerated() { p4[i] = SIMD4(d, 0) }
        var p = params
        var oct = Int32(octaves)
        let ok = ctx.run(kernel, threads: MTLSize(width: dirs.count, height: 1, depth: 1),
                         group: MTLSize(width: 64, height: 1, depth: 1)) { enc in
            enc.setBytes(&p, length: MemoryLayout<GPUPlanetParams>.stride, index: 0)
            enc.setBuffer(plates, offset: 0, index: 1)
            enc.setBuffer(plates, offset: FeatureBuffer.offset, index: 7)
            enc.setBuffer(field, offset: 0, index: 6)
            enc.setBuffer(din, offset: 0, index: 2)
            enc.setBuffer(out, offset: 0, index: 3)
            enc.setBytes(&oct, length: 4, index: 4)
        }
        guard ok else { return [] }
        return Array(UnsafeBufferPointer(start: out.contents().assumingMemoryBound(to: Float.self), count: dirs.count))
    }
}
