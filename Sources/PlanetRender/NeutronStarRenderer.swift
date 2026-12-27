import CoreGraphics
import Foundation
import ImageIO
import Metal
import MetalKit
import PlanetCore
import QuartzCore
import simd
import UniformTypeIdentifiers

/// GPU parameters for NeutronStarShaders (layout matches `NSParams`).
struct NSGPUParams {
    var invViewProj = float4x4(1)
    var camPos = SIMD3<Float>(0, 0, 20)
    var radius: Float = 2.9
    var spinAxis = SIMD3<Float>(0, 1, 0)
    var time: Float = 0
    var magAxis = SIMD3<Float>(0, 1, 0)
    var exposure: Float = 1
    var surfaceColor = SIMD3<Float>(1, 1, 1)
    var beamWidth: Float = 0.2
    var capColor = SIMD3<Float>(1, 1, 1)
    var beamGain: Float = 1
    var beamColor = SIMD3<Float>(0.6, 0.75, 1)
    var flare: Float = 0
    var magnetosphere: Float = 0.02
    var maxSteps: Int32 = 400
    var pad0: Float = 0
    var pad1: Float = 0
}

/// Orbit camera around a neutron star, distance in Schwarzschild radii.
public struct NeutronStarCamera: Sendable {
    /// Distances `zoom` keeps to, in Schwarzschild radii.
    public static let distanceRange: ClosedRange<Double> = 6...400
    /// Horizontal angle around the star, radians.
    public var yaw = 0.0
    /// Elevation above the spin equator, radians.
    public var pitch = 0.0
    /// Distance from the star in Schwarzschild radii.
    public var distanceRs = 24.0

    /// The default view: in the equatorial plane at 24 Rs.
    public init() {}

    /// Camera position in Schwarzschild radii, star at the origin.
    public var position: SIMD3<Double> {
        SIMD3(cos(pitch) * sin(yaw), sin(pitch), cos(pitch) * cos(yaw)) * distanceRs
    }

    /// Orbits the camera by a drag in points (x right, y down).
    public mutating func drag(dx: Double, dy: Double) {
        yaw += dx * 0.006
        pitch = min(1.45, max(-1.45, pitch + dy * 0.006))
    }

    /// Multiplies the distance by `factor`, clamped to `distanceRange`.
    public mutating func zoom(_ factor: Double) {
        distanceRs = min(Self.distanceRange.upperBound, max(Self.distanceRange.lowerBound, distanceRs * factor))
    }
}

/// Close-up of a neutron star or pulsar (#75): a lensed hot surface with
/// polar caps, two beams sweeping like a lighthouse, a magnetosphere glow,
/// and magnetar flares. Same patterns as `BlackHoleRenderer`:
/// `configure(view:)`, `prepareHost` / `encode(into:)`, `capture`.
@MainActor
public final class NeutronStarRenderer: NSObject, MTKViewDelegate {
    /// The star drawn; apply a preset or a system's `neutronStar`.
    public var star = NeutronStarSystem.vela
    /// Orbit camera around the star.
    public var camera = NeutronStarCamera()
    /// Display seconds (spin, flares, starfield twinkle).
    public var time: Double = 0
    /// Spin clock multiplier; 0 freezes the beams.
    public var spinTimeScale: Double = 1
    /// Resolution and ray-march step budget (#132, #141). Battery: half
    /// resolution, 200 steps (about a quarter of the cost); balanced: three
    /// quarters, 300 steps; high: full, 400; ultra: full, 500 steps.
    public var quality = RenderQuality.high
    var maxSteps: Int { quality.pick(200, 300, 400, 500) }
    public var presentation = PresentationSettings(exposureEV: -0.5, bloomIntensity: 0.6, bloomThreshold: 0.5)
    public internal(set) var fps: Double = 0
    var frameCounter = FrameRateCounter()

    let device: MTLDevice
    let queue: MTLCommandQueue
    let library: MTLLibrary
    var pso: MTLRenderPipelineState?
    var post: PostProcessor?
    var hostFormat: RenderTargetFormat?
    var spinTime: Double = 0
    var lastTime = CACurrentMediaTime()
    static let sceneSamples = 4

    /// Compiles the shaders on `device`.
    /// - Throws: `RenderError` when the shaders or a Metal object cannot be created.
    public init(device: MTLDevice) throws {
        self.device = device
        queue = try device.makeQueue()
        library = try ShaderLibrary.make(device: device, folder: "NeutronStarShaders")
        super.init()
    }

    /// Takes the neutron star from a system (no change without one).
    public func apply(_ system: PlanetSystem) {
        if let ns = system.neutronStar { star = ns }
    }

    public func advance(dt: Double) {
        time += dt
        spinTime += dt * spinTimeScale
    }

    /// Spin phase now, 0 … 1 (phase 0: the north magnetic pole faces +z).
    public var spinPhase: Double { star.spinPhase(seconds: spinTime) }

    /// Beam intensity the camera receives now, 0 … 1 (`pulseIntensity` for
    /// the camera's direction instead of the catalogue view angle).
    public var receivedPulse: Double {
        let view = simd_normalize(camera.position)
        let m = magneticAxis
        let w = Double(star.beamWidthDeg) * .pi / 180
        let d = acos(min(1, abs(simd_dot(view, m))))
        return exp(-(d * d) / (2 * w * w))
    }

    /// Magnetic axis in world space: tilted from the spin axis (+y) and
    /// turning with the spin.
    var magneticAxis: SIMD3<Double> {
        let t = Double(star.magneticTiltDeg) * .pi / 180
        let a = 2 * .pi * spinPhase
        return SIMD3(sin(t) * sin(a), cos(t), sin(t) * cos(a))
    }

    func pipeline() throws -> MTLRenderPipelineState {
        if let pso { return pso }
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = try library.function("nsVertex")
        d.fragmentFunction = try library.function("nsFragment")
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

    var effectivePresentation: PresentationSettings {
        var p = presentation
        p.exposureEV += star.exposureBiasEV
        return p
    }
}
