import CoreGraphics
import Foundation
import Metal
import MetalKit
import PlanetCore
import QuartzCore
import simd

/// GPU parameters for NebulaShaders (layout matches `NebParams`).
struct NebGPUParams {
    var invViewProj = float4x4(1)
    var camPos = SIMD3<Float>(0, 0, 3)
    var shape: Int32 = 0
    var axis = SIMD3<Float>(0, 1, 0)
    var thickness: Float = 0.25
    var hAlpha: Float = 1
    var nitrogen: Float = 0.4
    var oxygen: Float = 0.8
    var synchrotron: Float = 0
    var turbulence: Float = 0.5
    var scale: Float = 1
    var time: Float = 0
    var exposure: Float = 1
    var starColor = SIMD3<Float>(1, 1, 1)
    var starSize: Float = 1
    var seed: Float = 0
    var steps: Int32 = 160
    var pad0: Float = 0
    var pad1: Float = 0
}

/// Planetary nebulae and supernova remnants (#73, #111): optically thin
/// emission gas ray-marched in layers of Hα, [N II], [O III] and
/// synchrotron light, expanding slowly in display time, with the central
/// white dwarf or neutron star as a hot point. Same API pattern as the
/// other close-up renderers: `configure(view:)`, host mode, `capture`.
/// Ray-march cost versus quality for nebulae (#123), like `BlackHoleQuality`.
public struct NebulaQuality: Sendable, Equatable {
    /// Fraction of the output resolution the ray marcher runs at, 0.25…1;
    /// upsampled (bilinear) before bloom and tone mapping. Gas is soft, so
    /// half resolution is hard to tell apart in motion.
    public var renderScale: Double
    /// Samples along each ray, 32…400 (`NebulaRenderer.steps` when set).
    public var steps: Int

    public init(renderScale: Double = 1, steps: Int = 160) {
        self.renderScale = min(max(renderScale, 0.25), 1)
        self.steps = min(max(steps, 32), 400)
    }

    /// Full resolution, 160 steps (the default; stills and thumbnails).
    public static let full = NebulaQuality()
    /// Three quarters resolution, 120 steps: about a third of the cost.
    public static let balanced = NebulaQuality(renderScale: 0.75, steps: 120)
    /// Half resolution, 72 steps: about a tenth of the cost (interactive).
    public static let fast = NebulaQuality(renderScale: 0.5, steps: 72)
}

@MainActor
public final class NebulaRenderer: NSObject, MTKViewDelegate {
    public var nebula = Nebula.ring
    /// Orbit camera: yaw, pitch (radians), distance in nebula radii.
    public var yaw = 0.0
    public var pitch = 0.0
    public var distance = 3.2
    /// Display seconds; drives expansion.
    public var time: Double = 0
    /// Ray-march samples (lower for thumbnails). Follows `quality`.
    public var steps = 160
    /// Resolution and step count (#123). Setting it also sets `steps`.
    public var quality = NebulaQuality.full { didSet { steps = quality.steps } }
    public var presentation = PresentationSettings(exposureEV: 0, bloomIntensity: 0.35, bloomThreshold: 0.7)

    let device: MTLDevice
    let queue: MTLCommandQueue
    let library: MTLLibrary
    var pso: MTLRenderPipelineState?
    var post: PostProcessor?
    var hostFormat: RenderTargetFormat?
    var lastTime = CACurrentMediaTime()
    static let sceneSamples = 4

    public init(device: MTLDevice) throws {
        self.device = device
        queue = device.makeCommandQueue()!
        library = try ShaderLibrary.make(device: device, folder: "NebulaShaders")
        super.init()
    }

    public func apply(_ system: PlanetSystem) { if let n = system.nebula { nebula = n } }

    public func advance(dt: Double) { time += dt }

    /// Camera position in nebula radii (y up; the axis tilt is in the gas).
    var cameraPosition: SIMD3<Double> {
        SIMD3(cos(pitch) * sin(yaw), sin(pitch), cos(pitch) * cos(yaw)) * distance
    }

    /// Symmetry axis: tilted from the line of sight (+z towards the
    /// default camera) by `axisTiltDeg`, turned on the sky by `axisAngleDeg`.
    var axis: SIMD3<Double> {
        let t = nebula.axisTiltDeg * .pi / 180, a = nebula.axisAngleDeg * .pi / 180
        return simd_normalize(SIMD3(sin(t) * sin(a), sin(t) * cos(a), cos(t)))
    }

    func frameParams(size: CGSize) -> NebGPUParams {
        let n = nebula
        var p = NebGPUParams()
        let aspect = Float(size.width / max(size.height, 1))
        let eye = SIMD3<Float>(cameraPosition)
        let proj = reversedInfinitePerspective(fovY: 45 * .pi / 180, aspect: aspect, near: 0.01)
        let view = lookAt(eye: eye, target: .zero, up: SIMD3(0, 1, 0))
        p.invViewProj = (proj * view).inverse
        p.camPos = eye
        p.shape = Int32(Nebula.Shape.allCases.firstIndex(of: n.shape) ?? 0)
        p.axis = SIMD3<Float>(axis)
        p.thickness = Float(n.thickness)
        p.hAlpha = Float(n.hAlpha); p.nitrogen = Float(n.nitrogen); p.oxygen = Float(n.oxygen)
        p.synchrotron = Float(n.synchrotron); p.turbulence = Float(n.turbulence)
        p.scale = Float(n.displayScale(seconds: time))
        p.time = Float(time.truncatingRemainder(dividingBy: 10_000))
        p.exposure = presentation.exposureScale
        p.starColor = StarColor.rgb(kelvin: Float(min(n.centreTemperatureK, 40_000)))
        p.starSize = n.centre == .none ? 0 : (n.centre == .neutronStar ? 0.6 : 1)
        p.seed = Float(n.seed % 997) * 0.731
        p.steps = Int32(steps)
        return p
    }

    /// Ray-march target size for an output of `size` (`quality.renderScale`).
    func sceneSize(for size: CGSize) -> CGSize {
        let s = quality.renderScale
        guard s < 0.999 else { return size }
        return CGSize(width: max((size.width * s).rounded(), 1), height: max((size.height * s).rounded(), 1))
    }

    func pipeline() throws -> MTLRenderPipelineState {
        if let pso { return pso }
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: "nebVertex")
        d.fragmentFunction = library.makeFunction(name: "nebFragment")
        d.colorAttachments[0].pixelFormat = hdrSceneFormat
        d.depthAttachmentPixelFormat = .depth32Float
        d.rasterSampleCount = Self.sceneSamples
        let p = try device.makeRenderPipelineState(descriptor: d)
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
