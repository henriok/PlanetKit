import CoreGraphics
import Foundation
import Metal
import MetalKit
import PlanetCore
import QuartzCore
import simd

/// GPU parameters for DiskShaders (layout matches `PPDParams`).
struct PPDGPUParams {
    var invViewProj = float4x4(1)
    var camPos = SIMD3<Float>(0, 0.5, 2.5)
    var inner: Float = 0.01
    var dustColor = SIMD3<Float>(1, 0.7, 0.5)
    var aspect: Float = 0.1
    var starColor = SIMD3<Float>(1, 1, 1)
    var flaring: Float = 0.25
    var g0 = SIMD4<Float>(), g1 = SIMD4<Float>(), g2 = SIMD4<Float>(), g3 = SIMD4<Float>()
    var g4 = SIMD4<Float>(), g5 = SIMD4<Float>(), g6 = SIMD4<Float>(), g7 = SIMD4<Float>()
    var gapCount: Int32 = 0
    var jets: Float = 0
    var time: Float = 0
    var flicker: Float = 1
    var exposure: Float = 1
    var starSize: Float = 1
    var seed: Float = 0
    var steps: Int32 = 200
}

/// Young stars with protoplanetary disks (#114): a flared dust disk lit by
/// its star, dark rings and gaps cut by forming planets, bipolar jets and
/// T Tauri flicker. Same API pattern as the other close-up renderers.
@MainActor
public final class ProtoplanetaryDiskRenderer: NSObject, MTKViewDelegate {
    /// The disk drawn; apply a preset or a system's `protoplanetaryDisk`.
    public var disk = ProtoplanetaryDisk.hlTauri
    /// Temperature of the young star, kelvin; sets the colour of the scattered light.
    public var starTemperatureK: Float = 4000
    /// Extra viewing angles on top of the disk's own inclination (radians).
    public var yaw = 0.0
    /// Extra elevation on top of the disk's inclination, radians.
    public var pitch = 0.0
    /// Camera distance in outer radii.
    public var distance = 2.6
    public var time: Double = 0
    /// Resolution and samples per ray (#132, #141). Battery: half resolution,
    /// 96 steps (about a seventh of the cost); balanced: three quarters, 150
    /// steps (about half); high: full, 200; ultra: full, 300 steps.
    public var quality = RenderQuality.high
    var steps: Int { quality.pick(96, 150, 200, 300) }
    public var presentation = PresentationSettings(exposureEV: 0, bloomIntensity: 0.3, bloomThreshold: 0.8)

    let device: MTLDevice
    let queue: MTLCommandQueue
    let library: MTLLibrary
    var pso: MTLRenderPipelineState?
    var post: PostProcessor?
    var hostFormat: RenderTargetFormat?
    var lastTime = CACurrentMediaTime()
    var frameCounter = FrameRateCounter()
    /// Frames per second over the last 60 frames, own view or host mode (see `PlanetKitRenderer.fps`).
    public internal(set) var fps: Double = 0
    static let sceneSamples = 4

    /// Compiles the shaders on `device`.
    /// - Throws: `RenderError` when the shaders or a Metal object cannot be created.
    public init(device: MTLDevice) throws {
        self.device = device
        queue = try device.makeQueue()
        library = try ShaderLibrary.make(device: device, folder: "DiskShaders")
        super.init()
    }

    /// Takes the system's disk and star temperature; systems without a disk leave the disk unchanged.
    public func apply(_ system: PlanetSystem) {
        if let d = system.protoplanetaryDisk { disk = d }
        starTemperatureK = system.starTemperatureK
    }

    public func advance(dt: Double) { time += dt }

    /// Camera: elevation above the disk plane = 90° − inclination (+ pitch).
    var cameraPosition: SIMD3<Double> {
        let elev = min(max((90 - disk.inclinationDeg) * .pi / 180 + pitch, -1.55), 1.55)
        let az = yaw + disk.positionAngleDeg * .pi / 180
        return SIMD3(cos(elev) * sin(az), sin(elev), cos(elev) * cos(az)) * distance
    }

    func frameParams(size: CGSize) -> PPDGPUParams {
        let d = disk
        var p = PPDGPUParams()
        let aspect = Float(size.width / max(size.height, 1))
        let eye = SIMD3<Float>(cameraPosition)
        let proj = reversedInfinitePerspective(fovY: 40 * .pi / 180, aspect: aspect, near: 0.01)
        let up: SIMD3<Float> = abs(simd_normalize(eye).y) > 0.98 ? SIMD3(0, 0, -1) : SIMD3(0, 1, 0)
        let view = lookAt(eye: eye, target: .zero, up: up)
        p.invViewProj = (proj * view).inverse
        p.camPos = eye
        p.inner = Float(d.innerAU / d.outerAU)
        p.dustColor = SIMD3<Float>(d.dustColor)
        p.aspect = Float(d.scaleHeight(au: d.outerAU) / d.outerAU)
        p.flaring = Float(d.flaring)
        p.starColor = StarColor.display(kelvin: starTemperatureK)
        let gaps = d.gaps.prefix(8).map {
            SIMD4<Float>(Float($0.radiusAU / d.outerAU), Float($0.widthAU / 2 / d.outerAU), Float($0.depth), 0)
        }
        let all = gaps + Array(repeating: SIMD4<Float>(), count: 8 - gaps.count)
        (p.g0, p.g1, p.g2, p.g3, p.g4, p.g5, p.g6, p.g7) = (all[0], all[1], all[2], all[3], all[4], all[5], all[6], all[7])
        p.gapCount = Int32(gaps.count)
        p.jets = d.jets ? 1 : 0
        p.time = Float(time.truncatingRemainder(dividingBy: 10_000))
        p.flicker = Float(d.flickerFactor(seconds: time))
        p.exposure = presentation.exposureScale
        p.seed = Float(d.seed % 997) * 0.37
        p.steps = Int32(steps)
        return p
    }

    func pipeline() throws -> MTLRenderPipelineState {
        if let pso { return pso }
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = try library.function("ppdVertex")
        desc.fragmentFunction = try library.function("ppdFragment")
        desc.colorAttachments[0].pixelFormat = hdrSceneFormat
        desc.depthAttachmentPixelFormat = .depth32Float
        desc.rasterSampleCount = Self.sceneSamples
        let p = try device.makeRenderPipelineState(descriptor: desc)
        pso = p
        return p
    }

    func postProcessor() throws -> PostProcessor {
        if let post { return post }
        let p = try PostProcessor(device: device)
        post = p
        return p
    }

    var effectivePresentation: PresentationSettings { presentation }
}
