import Metal
import PlanetCore
import simd

/// Generates and caches patch geometry on the GPU. Generation runs on a
/// separate command queue so it overlaps with rendering of the current frame.
/// Unchecked Sendable: mutable state shared with GPU completion handlers
/// (entries, pending) is only touched under `lock`.
final class PatchCache: @unchecked Sendable {
    static let grid = 33
    static var vertexCount: Int { grid * grid + 4 * grid }

    struct Entry {
        let buffer: MTLBuffer
        let centre: SIMD3<Double>
        var lastUsed: Int
        var ready: Bool
    }

    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let heights: MTLComputePipelineState
    private let vertices: MTLComputePipelineState
    private var entries: [PatchKey: Entry] = [:]
    private var pending = Set<PatchKey>()
    /// Bumped by `invalidate`; completions from older generations are ignored,
    /// so a late command buffer cannot mark a newer entry with the same key ready.
    private var epoch = 0
    private let lock = NSLock()
    private var frame = 0
    let indexBuffer: MTLBuffer
    let indexCount: Int
    /// Indices of the grid only (no skirts), used by the cloud layer.
    var gridIndexCount: Int { (Self.grid - 1) * (Self.grid - 1) * 6 }
    var maxEntries = 24000
    var maxGenerationsPerFrame = 256 {
        didSet { maxGenerationsPerFrame = max(1, maxGenerationsPerFrame) }
    }

    init(device: MTLDevice, library: MTLLibrary) throws {
        self.device = device
        queue = device.makeCommandQueue()!
        queue.label = "Patch generation"
        heights = try device.makeComputePipelineState(function: library.makeFunction(name: "patchHeights")!)
        vertices = try device.makeComputePipelineState(function: library.makeFunction(name: "patchVertices")!)
        let (buf, count) = Self.makeIndices(device: device)
        indexBuffer = buf; indexCount = count
    }

    func invalidate() {
        lock.lock(); entries.removeAll(); pending.removeAll(); epoch += 1; lock.unlock()
    }

    /// Requested patches drawn with a coarser ancestor in the last `resolve` call.
    private(set) var lastFallbackCount = 0
    /// Depth levels missing, summed over all fallbacks (how coarse the stand-ins are).
    private(set) var lastFallbackDepthDeficit = 0
    /// Screen-size weighted stand-ins (sum of arc size / distance), when a camera is given.
    private(set) var lastFallbackScreenWeight = 0.0

    /// Returns the drawable entry for each key, falling back to the nearest
    /// cached ancestor while a child is still being generated. `camera`
    /// (planet frame) is only used for the screen-weighted stand-in metric.
    func resolve(_ keys: [PatchKey], params: GPUPlanetParams, plates: MTLBuffer, field: MTLBuffer,
                 storms: MTLBuffer, camera: SIMD3<Double>? = nil) -> [(PatchKey, Entry)] {
        frame += 1
        var toGenerate: [PatchKey] = []
        var out: [PatchKey: Entry] = [:]
        var fallbacks = 0, deficit = 0, weight = 0.0
        lock.lock()
        for key in keys {
            var k = key
            var found: Entry?
            while true {
                if var e = entries[k], e.ready { e.lastUsed = frame; entries[k] = e; found = e; break }
                if k == key && !pending.contains(k) { toGenerate.append(k) }
                guard k.depth > 0 else { break }
                k = PatchKey(face: k.face, depth: k.depth - 1, x: k.x / 2, y: k.y / 2)
                if entries[k] == nil && !pending.contains(k) { toGenerate.append(k) }
            }
            if k != key {
                fallbacks += 1; deficit += key.depth - k.depth
                if let cam = camera { weight += key.arcSize / max(simd_distance(key.centre, cam), 1e-6) }
            }
            if let found { out[k] = found }
        }
        lock.unlock()
        lastFallbackCount = fallbacks
        lastFallbackDepthDeficit = deficit
        lastFallbackScreenWeight = weight
        let unique = Array(Set(toGenerate))
        // Coarse patches first so the fallback chain fills in quickly. Ordering
        // by on-screen size was measured and gave more stand-ins, not fewer.
        let ordered = unique.sorted { $0.depth < $1.depth }
        let batch = ordered.prefix(maxGenerationsPerFrame)
        if !batch.isEmpty { generate(Array(batch), params: params, plates: plates, field: field, storms: storms) }
        evict()
        return out.map { ($0.key, $0.value) }
    }

    private func generate(_ keys: [PatchKey], params: GPUPlanetParams, plates: MTLBuffer, field: MTLBuffer,
                          storms: MTLBuffer) {
        let n = Self.grid
        let g = n + 2
        guard let cmd = queue.makeCommandBuffer(), let enc = cmd.makeComputeCommandEncoder() else { return }
        var params = params
        var made: [(PatchKey, Entry)] = []
        for key in keys {
            let f = key.frame
            let centre = key.centre
            guard let vb = device.makeBuffer(length: Self.vertexCount * surfaceVertexStride, options: .storageModePrivate),
                  let scratch = device.makeBuffer(length: g * g * 32, options: .storageModePrivate) else { continue }
            var info = GPUPatchInfo(
                faceOrigin: SIMD3<Float>(f.o),
                faceU: SIMD3<Float>(f.u), faceV: SIMD3<Float>(f.v),
                patchCentre: SIMD3<Float>(centre),
                grid: Int32(n),
                // Only octaves the vertex spacing can resolve; capped for float precision.
                octaves: Self.octaves(depth: key.depth),
                depth: Int32(key.depth),
                coarseOctaves: Self.octaves(depth: max(key.depth - 1, 0)))
            enc.setComputePipelineState(heights)
            enc.setBytes(&params, length: MemoryLayout<GPUPlanetParams>.stride, index: 0)
            enc.setBuffer(plates, offset: 0, index: 1)
            enc.setBuffer(plates, offset: FeatureBuffer.offset, index: 7)
            enc.setBuffer(field, offset: 0, index: 6)
            enc.setBytes(&info, length: MemoryLayout<GPUPatchInfo>.stride, index: 2)
            enc.setBuffer(scratch, offset: 0, index: 3)
            enc.dispatchThreads(MTLSize(width: g, height: g, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
            enc.memoryBarrier(scope: .buffers)
            enc.setComputePipelineState(vertices)
            enc.setBuffer(vb, offset: 0, index: 4)
            enc.setBuffer(storms, offset: 0, index: 5)
            enc.dispatchThreads(MTLSize(width: n, height: n, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
            made.append((key, Entry(buffer: vb, centre: centre, lastUsed: frame, ready: false)))
        }
        enc.endEncoding()
        lock.lock()
        for (k, e) in made { pending.insert(k); entries[k] = e }
        let gen = epoch
        lock.unlock()
        let made2 = made.map { ($0.0, ObjectIdentifier($0.1.buffer)) }
        cmd.addCompletedHandler { [weak self] _ in
            guard let self else { return }
            self.lock.lock()
            // Only mark the entries this buffer filled: after `invalidate` the
            // same key may have been queued again with a newer field.
            if gen == self.epoch {
                for (k, id) in made2 where self.entries[k].map({ ObjectIdentifier($0.buffer) == id }) == true {
                    self.pending.remove(k)
                    self.entries[k]?.ready = true
                }
            }
            self.lock.unlock()
        }
        cmd.commit()
    }

    /// Only octaves the vertex spacing can resolve; capped for float precision.
    static func octaves(depth: Int) -> Int32 { Int32(min(max(depth - 2, 2), 13)) }

    private func evict() {
        lock.lock(); defer { lock.unlock() }
        guard entries.count > maxEntries else { return }
        let victims = entries.filter { $0.value.ready && $0.key.depth > 1 }
            .sorted { $0.value.lastUsed < $1.value.lastUsed }
            .prefix(entries.count - maxEntries)
        for v in victims { entries.removeValue(forKey: v.key) }
    }

    /// Shared index buffer: grid triangles plus four skirt strips.
    private static func makeIndices(device: MTLDevice) -> (MTLBuffer, Int) {
        let n = grid
        var idx: [UInt32] = []
        func v(_ x: Int, _ y: Int) -> UInt32 { UInt32(y * n + x) }
        for y in 0..<(n - 1) {
            for x in 0..<(n - 1) {
                // Alternate the diagonal to avoid directional artefacts.
                if (x + y) % 2 == 0 {
                    idx += [v(x, y), v(x + 1, y), v(x + 1, y + 1), v(x, y), v(x + 1, y + 1), v(x, y + 1)]
                } else {
                    idx += [v(x, y), v(x + 1, y), v(x, y + 1), v(x + 1, y), v(x + 1, y + 1), v(x, y + 1)]
                }
            }
        }
        let base = UInt32(n * n)
        func skirt(_ edge: Int, _ i: Int) -> UInt32 { base + UInt32(edge * n + i) }
        for i in 0..<(n - 1) {
            // Bottom (y=0), top (y=n-1), left (x=0), right (x=n-1).
            idx += [v(i, 0), skirt(0, i), skirt(0, i + 1), v(i, 0), skirt(0, i + 1), v(i + 1, 0)]
            idx += [v(i, n - 1), skirt(1, i), skirt(1, i + 1), v(i, n - 1), skirt(1, i + 1), v(i + 1, n - 1)]
            idx += [v(0, i), skirt(2, i), skirt(2, i + 1), v(0, i), skirt(2, i + 1), v(0, i + 1)]
            idx += [v(n - 1, i), skirt(3, i), skirt(3, i + 1), v(n - 1, i), skirt(3, i + 1), v(n - 1, i + 1)]
        }
        let buf = device.makeBuffer(bytes: idx, length: idx.count * 4, options: .storageModeShared)!
        return (buf, idx.count)
    }

    /// True when no generation command buffers are in flight.
    var isIdle: Bool { lock.lock(); defer { lock.unlock() }; return pending.isEmpty }
    var entryCount: Int { lock.lock(); defer { lock.unlock() }; return entries.count }
}
