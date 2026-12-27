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
/// white dwarf or neutron star as a hot point. Drive it through
/// `PlanetKitRenderer`, like the other renderers.
@MainActor
public final class NebulaRenderer: NSObject, MTKViewDelegate {
    /// The nebula drawn; apply a preset or a system's `nebula`.
    public var nebula = Nebula.ring
    /// Orbit camera: yaw, pitch (radians), distance in nebula radii.
    public var yaw = 0.0
    /// Elevation, radians.
    public var pitch = 0.0
    /// Camera distance in nebula radii.
    public var distance = 3.2
    /// Display seconds; drives expansion.
    public var time: Double = 0
    /// Resolution and samples per ray (#123, #132). Battery: half
    /// resolution, 72 steps (about a tenth of the cost, interactive);
    /// balanced: three quarters, 120 steps (about a third); high: full, 160;
    /// ultra: full, 240 steps. Gas is soft, so lower levels hold up in motion.
    public var quality = RenderQuality.high
    var steps: Int {
        let base = Double(quality.pick(72, 120, 160, 240))
        return Int((base * Self.stepCost(nebula.shape)).rounded())
    }

    /// Step budget per shape (#148): the filament web and wind-nebula cage
    /// evaluate two ridged noises per sample, about twice a shell's cost,
    /// so they take fewer steps; start jitter hides the coarser spacing.
    static func stepCost(_ shape: Nebula.Shape) -> Double {
        switch shape {
        case .filaments, .windNebula: 0.55
        default: 1
        }
    }
    public var presentation = PresentationSettings(exposureEV: 0, bloomIntensity: 0.35, bloomThreshold: 0.7)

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
        library = try ShaderLibrary.make(device: device, folder: "NebulaShaders")
        super.init()
    }

    /// Takes the system's `nebula`; systems without one leave the renderer unchanged.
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
        d.vertexFunction = try library.function("nebVertex")
        d.fragmentFunction = try library.function("nebFragment")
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
