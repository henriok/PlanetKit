import CoreGraphics
import Foundation
import Metal
import PlanetCore
import simd

/// Final render photo (#159): a still image of a paused planet view, path
/// traced on the full-detail world (`FinalWorld`). Renders in tiles of short
/// command buffers and accumulates samples, so a long render never trips the
/// GPU watchdog and can report progress or stop early.
@_spi(Diagnostics) public final class FinalPhoto: @unchecked Sendable {
    public struct View: Sendable {
        public var cameraPosition: SIMD3<Double>     // world, planet radii
        public var forward: SIMD3<Double>
        public var up: SIMD3<Double>
        public var fovYDeg: Double = 50
        public var sunDirection: SIMD3<Double>
        public var planetRotation: simd_float4x4
        public var weatherDays: Float = 0
    }

    let world: FinalWorld
    let pso: MTLComputePipelineState

    public init(world: FinalWorld) throws {
        self.world = world
        guard let fn = world.ctx.library.makeFunction(name: "photoPass") else { throw RenderError.missingFunction("photoPass") }
        pso = try world.ctx.device.makeComputePipelineState(function: fn)
    }

    struct Uniforms {
        var camToWorld: simd_float4x4
        var camPos: SIMD3<Float>
        var tanHalfFov: Float
        var size: SIMD2<UInt32>
        var tileOrigin: SIMD2<UInt32>
        var pass: UInt32
        var aspect: Float
        var exposure: Float
        var cloudGain: Float = Float(ProcessInfo.processInfo.environment["PHOTO_CLOUD_GAIN"] ?? "") ?? 1
    }

    /// Diagnostics: the synoptic weather field (cloud fraction, towers) as an
    /// equirectangular map of `width` × `width / 2`.
    public func weatherMap(width: Int) throws -> [SIMD2<Float>] {
        let ctx = world.ctx
        let h = width / 2
        guard let fn = ctx.library.makeFunction(name: "photoWeatherMap") else { throw RenderError.missingFunction("photoWeatherMap") }
        let pso = try ctx.device.makeComputePipelineState(function: fn)
        guard let out = ctx.device.makeBuffer(length: width * h * 8, options: .storageModeShared),
              let cmd = ctx.queue.makeCommandBuffer(), let enc = cmd.makeComputeCommandEncoder() else {
            throw RenderError.allocationFailed("weather map")
        }
        var p = world.params
        var size = SIMD2<UInt32>(UInt32(width), UInt32(h))
        enc.setComputePipelineState(pso)
        enc.setBytes(&p, length: MemoryLayout<GPUPlanetParams>.stride, index: 0)
        enc.setBuffer(world.field, offset: 0, index: 6)
        enc.setBuffer(out, offset: 0, index: 4)
        enc.setBytes(&size, length: 8, index: 3)
        enc.dispatchThreads(MTLSize(width: width, height: h, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
        enc.endEncoding()
        cmd.commit(); cmd.waitUntilCompleted()
        if let e = cmd.error { throw e }
        let a = out.contents().assumingMemoryBound(to: SIMD2<Float>.self)
        return Array(UnsafeBufferPointer(start: a, count: width * h))
    }

    /// Renders `samples` passes and returns linear radiance (RGB per pixel).
    public func render(view: View, width: Int, height: Int, samples: Int, tile: Int = 256,
                       progress: ((Double) -> Void)? = nil) throws -> [SIMD3<Float>] {
        let ctx = world.ctx
        let count = width * height
        guard let accum = ctx.device.makeBuffer(length: count * 16, options: .storageModeShared) else {
            throw RenderError.allocationFailed("photo accumulation")
        }
        memset(accum.contents(), 0, count * 16)
        var p = world.params
        p.sunDir = SIMD3<Float>(simd_normalize(view.sunDirection))
        p.planetRot = view.planetRotation
        p.cameraRel = SIMD3<Float>(view.cameraPosition)
        p.weatherDays = view.weatherDays
        let f = simd_normalize(view.forward)
        let r = simd_normalize(simd_cross(f, view.up))
        let u = simd_cross(r, f)
        let basis = simd_float4x4(SIMD4<Float>(SIMD3<Float>(r), 0), SIMD4<Float>(SIMD3<Float>(u), 0),
                                  SIMD4<Float>(SIMD3<Float>(f), 0), SIMD4<Float>(0, 0, 0, 1))
        var uni = Uniforms(camToWorld: basis, camPos: SIMD3<Float>(view.cameraPosition),
                           tanHalfFov: Float(tan(view.fovYDeg * .pi / 360)),
                           size: SIMD2(UInt32(width), UInt32(height)), tileOrigin: .zero, pass: 0,
                           aspect: Float(width) / Float(height), exposure: 1)
        let tilesX = (width + tile - 1) / tile, tilesY = (height + tile - 1) / tile
        let total = Double(samples * tilesX * tilesY)
        var done = 0.0
        for s in 0..<samples {
            uni.pass = UInt32(s)
            for ty in 0..<tilesY {
                // One command buffer per tile row keeps each submission short.
                guard let cmd = ctx.queue.makeCommandBuffer(), let enc = cmd.makeComputeCommandEncoder() else {
                    throw RenderError.allocationFailed("command buffer")
                }
                enc.setComputePipelineState(pso)
                enc.setBytes(&p, length: MemoryLayout<GPUPlanetParams>.stride, index: 0)
                enc.setBuffer(world.plates, offset: 0, index: 1)
                enc.setBuffer(world.plates, offset: FeatureBuffer.offset, index: 7)
                enc.setBuffer(world.field, offset: 0, index: 6)
                enc.setBuffer(world.storms, offset: 0, index: 5)
                enc.setBuffer(accum, offset: 0, index: 4)
                for tx in 0..<tilesX {
                    uni.tileOrigin = SIMD2(UInt32(tx * tile), UInt32(ty * tile))
                    enc.setBytes(&uni, length: MemoryLayout<Uniforms>.stride, index: 3)
                    enc.dispatchThreads(MTLSize(width: min(tile, width - tx * tile), height: min(tile, height - ty * tile), depth: 1),
                                        threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
                }
                enc.endEncoding()
                cmd.commit(); cmd.waitUntilCompleted()
                if let e = cmd.error { throw e }
                done += Double(tilesX)
                progress?(done / total)
            }
        }
        let a = accum.contents().assumingMemoryBound(to: SIMD4<Float>.self)
        return (0..<count).map { i in let v = a[i]; return SIMD3(v.x, v.y, v.z) / max(v.w, 1) }
    }

    /// Filmic tone curve (ACES fit) after exposure, a sparse star field where
    /// nothing else is, and sRGB encoding.
    public static func image(_ px: [SIMD3<Float>], width: Int, height: Int, exposure: Float, seed: UInt64 = 7) -> CGImage? {
        var out = [UInt8](repeating: 255, count: width * height * 4)
        // White balance on the brightest tenth of a percent (sunlit cloud tops),
        // as a camera balanced for daylight would render them neutral.
        let lums = px.map { simd_dot($0, SIMD3<Float>(0.2126, 0.7152, 0.0722)) }
        let cut = lums.sorted()[min(lums.count - 1, Int(Double(lums.count) * 0.995))]
        var wsum = SIMD3<Float>(), wn: Float = 0
        for i in 0..<px.count where lums[i] >= cut && lums[i] < cut * 4 { wsum += px[i]; wn += 1 }
        var wb = SIMD3<Float>(repeating: 1)
        if wn > 0, simd_reduce_min(wsum) > 0 {
            let avg = wsum / wn
            wb = SIMD3(repeating: simd_dot(avg, SIMD3(0.2126, 0.7152, 0.0722))) / avg
        }
        var rng = seed | 1
        func next() -> Double { rng ^= rng << 13; rng ^= rng >> 7; rng ^= rng << 17; return Double(rng % 1_000_000) / 1_000_000 }
        var stars = [Int: Float]()
        for _ in 0..<(width * height / 900) {
            let i = Int(next() * Double(width * height)) % (width * height)
            stars[i] = Float(pow(next(), 6) * 0.9 + 0.02)
        }
        for i in 0..<(width * height) {
            var c = px[i] * wb * exposure
            if let s = stars[i], simd_reduce_max(c) < 0.002 { c += SIMD3(repeating: s) }
            let a: Float = 2.51, b: Float = 0.03, cc: Float = 2.43, d: Float = 0.59, e: Float = 0.14
            for k in 0..<3 {
                let x = max(c[k], 0)
                let t = min(max((x * (a * x + b)) / (x * (cc * x + d) + e), 0), 1)
                let s = t <= 0.0031308 ? t * 12.92 : 1.055 * pow(t, 1 / 2.4) - 0.055
                out[i * 4 + k] = UInt8(s * 255 + 0.5)
            }
        }
        guard let cgctx = CGContext(data: &out, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        return cgctx.makeImage()
    }
}

extension PlanetRenderer {
    /// The current (paused) view as a final-render view (#159).
    @_spi(Diagnostics) public func finalPhotoView(aspect: Double) -> FinalPhoto.View {
        let f = frameSetup(size: CGSize(width: aspect * 1000, height: 1000))
        let up = simd_normalize(simd_cross(simd_cross(f.forward, camera.up), f.forward) * -1)
        return FinalPhoto.View(cameraPosition: f.camPos, forward: f.forward, up: up,
                               sunDirection: sunDirection, planetRotation: f.rot,
                               weatherDays: Float(weatherDays ?? 0))
    }
}
