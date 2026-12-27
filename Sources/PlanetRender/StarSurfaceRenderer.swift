import CoreGraphics
import Foundation
import ImageIO
import Metal
import MetalKit
import PlanetCore
import QuartzCore
import simd
import UniformTypeIdentifiers

/// Close-up view of a star's surface (#47): granulation, sunspots, faculae,
/// differential rotation, flares, prominences, chromosphere and corona.
/// Same patterns as `BlackHoleRenderer`: `configure(view:)` for a standalone
/// view, `prepareHost` / `encode(into:)` for host mode, `capture` offscreen.
@MainActor
public final class StarSurfaceRenderer: NSObject, MTKViewDelegate {
    /// Effective temperature, kelvin; sets the colour.
    public var temperatureK: Float = 5772 { didSet { color = StarColor.display(kelvin: temperatureK) } }
    /// Granulation, spots, faculae, flares and corona.
    public var surface = StarSurface.typical(temperatureK: 5772)
    /// Variable star (#51): radius, temperature and surface brightness follow
    /// its cycle on `time` (one cycle per `displayCycleSeconds`). nil = steady.
    public var variability: StarVariability?
    /// Supergiant dust, Wolf-Rayet and LBV wind (#112). nil = none.
    public var wind: StarWind?
    /// Current state, nil for a steady star.
    public var starState: StarVariability.State? {
        variability.map { $0.state(phase: $0.displayPhase(seconds: time)) }
    }
    /// Orbit camera around the star.
    public var camera = StarCamera()
    /// How the star is drawn. `.cinematic` (default) trades physical accuracy
    /// for a hot, turbulent, dramatic look; `.realistic` is the measured model
    /// (limb darkening, granulation, spots) for reference views and tests.
    public var style = StarRenderStyle.cinematic
    /// Seconds of animation (granulation, flares, rotation).
    public var time: Double = 0
    /// Rotation clock multiplier; 0 freezes the rotation, not the granulation.
    public var rotationTimeScale: Double = 1
    /// Cost versus quality (#132): how far out granulation is shaded (half,
    /// three quarters, the default or 1.5× the distance) and bloom levels.
    public var quality = RenderQuality.high
    public var presentation = PresentationSettings(exposureEV: -0.5, bloomIntensity: 0.35, bloomThreshold: 0.8)
    public internal(set) var fps: Double = 0
    var frameCounter = FrameRateCounter()

    let device: MTLDevice
    let queue: MTLCommandQueue
    let library: MTLLibrary
    var color = StarColor.display(kelvin: 5772)
    var rotationAngle: Double = 0
    var pso: MTLRenderPipelineState?
    var post: PostProcessor?
    var hostFormat: RenderTargetFormat?
    var lastTime = CACurrentMediaTime()
    static let sceneSamples = 4

    /// Compiles the shaders on `device`.
    /// - Throws: `RenderError` when the shaders or a Metal object cannot be created.
    public init(device: MTLDevice) throws {
        self.device = device
        queue = try device.makeQueue()
        library = try ShaderLibrary.make(device: device, folder: "StarShaders")
        super.init()
    }

    /// Takes temperature and a typical (or the given) surface from a system.
    public func apply(_ system: PlanetSystem, surface: StarSurface? = nil) {
        temperatureK = system.starTemperatureK
        variability = system.variability
        wind = system.starWind
        // Winds and dust reach well past the star: frame them.
        if let w = system.starWind { camera.distanceRadii = max(camera.distanceRadii, min(w.extentRadii * 2.2, 40)) }
        // An eclipsing pair needs the camera outside the companion's orbit.
        if let v = system.variability, v.hasCompanion {
            camera.distanceRadii = max(camera.distanceRadii, v.separationRadii * 3)
        }
        // Stable across launches (unlike `hashValue`), so spots stay put.
        let id = system.starId ?? system.name
        let seed = id.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 } % 10_007
        self.surface = surface ?? .typical(temperatureK: system.starTemperatureK,
                                           radiusSolar: system.starRadiusSolar, seed: seed)
    }

    /// Moves the clocks on by `dt` seconds.
    public func advance(dt: Double) {
        time += dt
        rotationAngle += dt * rotationTimeScale * 2 * .pi / surface.rotationPeriodSeconds
    }

    func pipeline() throws -> MTLRenderPipelineState {
        if let pso { return pso }
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = try library.function("starSurfaceVertex")
        d.fragmentFunction = try library.function("starSurfaceFragment")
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
}
