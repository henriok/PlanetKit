import CoreGraphics
import Foundation
import ImageIO
import Metal
import MetalKit
import PlanetCore
import QuartzCore
import simd
import UniformTypeIdentifiers

/// GPU parameters for BinaryShaders (layout matches `CBParams`).
struct CBGPUParams {
    var invViewProj = float4x4(1)
    var camPos = SIMD3<Float>(0, 0, 4)
    var q: Float = 0.5
    var omega1: Float = 3
    var omega2: Float = 3
    var l1: Float = 0.5
    var xMin: Float = -1
    var xMax: Float = 2
    var g1: Float = 1
    var g2: Float = 1
    var exposure: Float = 1
    var color1 = SIMD3<Float>(1, 1, 1)
    var time: Float = 0
    var color2 = SIMD3<Float>(1, 1, 1)
    var diskOuter: Float = 0
    var diskInner: Float = 0
    var streamCount: Int32 = 0
    var streamWidth: Float = 0.02
    var crossRadius2: Float = 0.64
    var orbitAngle: Float = 0
    var hotSpot = SIMD3<Float>(0, 0, 0)
    var stepScale: Float = 1   // ray-march density (#132)
    var streamBox = SIMD4<Float>(0, 0, 0, 0)   // xy min, xy max of the stream path (#147)
}

/// Close-up of a close binary (#113): Roche-shaped stars, contact
/// envelopes, mass-transfer streams and disks. The camera sits in the
/// inertial frame; the pair turns once per `displayCycleSeconds`.
@MainActor
public final class CloseBinaryRenderer: NSObject, MTKViewDelegate {
    /// The pair drawn; apply a preset or a system's `closeBinary`.
    public var binary = CloseBinary.wUMa { didSet { cache = nil } }
    /// Orbit camera (yaw, pitch in radians; distance in separations).
    public var yaw = 0.0
    /// Elevation above the orbital plane, radians.
    public var pitch = 0.35
    /// Camera distance in orbital separations.
    public var distance = 3.6
    public var time: Double = 0
    /// Display seconds of orbit per wall second (0 stops the pair, the clock still runs).
    public var orbitTimeScale: Double = 1
    /// Ray-march density through envelopes, streams and disks (#132):
    /// half, three quarters, the default, or 1.5× as many steps.
    public var quality = RenderQuality.high
    public var presentation = PresentationSettings(exposureEV: -0.3, bloomIntensity: 0.4, bloomThreshold: 0.6)

    let device: MTLDevice
    let queue: MTLCommandQueue
    let library: MTLLibrary
    var pso: MTLRenderPipelineState?
    var post: PostProcessor?
    var hostFormat: RenderTargetFormat?
    var orbitTime: Double = 0
    var lastTime = CACurrentMediaTime()
    var frameCounter = FrameRateCounter()
    /// Frames per second over the last 60 frames, own view or host mode (see `PlanetKitRenderer.fps`).
    public internal(set) var fps: Double = 0
    var cache: (params: CBGPUParams, stream: [SIMD4<Float>])?
    static let sceneSamples = 4

    /// Compiles the shaders on `device`.
    /// - Throws: `RenderError` when the shaders or a Metal object cannot be created.
    public init(device: MTLDevice) throws {
        self.device = device
        queue = try device.makeQueue()
        library = try ShaderLibrary.make(device: device, folder: "BinaryShaders")
        super.init()
    }

    /// Takes the system's `closeBinary`; systems without one leave the renderer unchanged.
    public func apply(_ system: PlanetSystem) { if let b = system.closeBinary { binary = b } }

    public func advance(dt: Double) {
        time += dt
        orbitTime += dt * orbitTimeScale
    }

    /// Orbital phase now (0: secondary in front of the primary from +x).
    public var phase: Double { binary.phase(seconds: orbitTime) }

    /// Static per-binary values (surfaces, gravity references, stream).
    func staticParams() -> (params: CBGPUParams, stream: [SIMD4<Float>]) {
        if let cache { return cache }
        let b = binary, shape = b.shape
        var p = CBGPUParams()
        p.q = Float(b.massRatio)
        p.omega1 = Float(shape.primary); p.omega2 = Float(shape.secondary)
        p.l1 = Float(shape.l1); p.xMin = Float(shape.xMin); p.xMax = Float(shape.xMax)
        p.crossRadius2 = Float(shape.crossRadius * shape.crossRadius)
        let rp1 = b.polarRadius(potential: shape.primary, secondary: false)
        let rp2 = b.polarRadius(potential: shape.secondary, secondary: true)
        p.g1 = Float(simd_length(b.potentialGradient(SIMD3(0, 0, rp1))))
        p.g2 = Float(simd_length(b.potentialGradient(SIMD3(1, 0, rp2))))
        // Surface brightness ∝ T⁴, relative to the hotter star, softened so
        // a cool companion stays visible after tone mapping.
        let tMax = max(b.primaryTemperatureK, b.secondaryTemperatureK)
        func colour(_ t: Double) -> SIMD3<Float> {
            StarColor.rgb(kelvin: Float(min(t, 40_000))) * Float(pow(t / tMax, 2)) * 2.2
        }
        p.color1 = colour(b.primaryTemperatureK); p.color2 = colour(b.secondaryTemperatureK)
        if b.kind == .semiDetached && b.showsDisk {
            p.diskOuter = Float(b.diskOuterRadius); p.diskInner = Float(rp1 * 1.02)
        }
        // Stream: ballistic path is in a frame with the gainer at the origin
        // and the donor at (1, 0) — the same as ours.
        let path = b.streamPath(samples: 24)
        let stream = path.enumerated().map { i, v in
            SIMD4<Float>(Float(v.x), Float(v.y), 0, Float(i) / Float(max(path.count - 1, 1)))
        }
        p.streamCount = Int32(stream.count)
        p.streamWidth = Float(0.012 + 0.02 * b.massRatio)
        if let first = stream.first {
            var lo = SIMD2(first.x, first.y), hi = lo
            for s in stream { lo = simd_min(lo, SIMD2(s.x, s.y)); hi = simd_max(hi, SIMD2(s.x, s.y)) }
            p.streamBox = SIMD4(lo.x, lo.y, hi.x, hi.y)
        }
        if let end = path.last, p.diskOuter > 0 { p.hotSpot = SIMD3<Float>(Float(end.x), Float(end.y), 0) }
        cache = (p, stream)
        return (p, stream)
    }

    func frame(size: CGSize) -> (CBGPUParams, [SIMD4<Float>]) {
        var (p, stream) = staticParams()
        // Inertial camera → co-rotating frame: rotate by −orbit angle about z.
        let a = 2 * Double.pi * phase
        let rot = simd_double3x3(simd_quatd(angle: -a, axis: SIMD3(0, 0, 1)))
        let centre = SIMD3<Double>(0.5, 0, 0)
        let eyeI = SIMD3(cos(pitch) * cos(yaw), cos(pitch) * sin(yaw), sin(pitch)) * distance
        let eye = centre + rot * eyeI
        let up = rot * SIMD3(0, 0, 1)
        let aspect = Float(size.width / max(size.height, 1))
        let proj = reversedInfinitePerspective(fovY: 40 * .pi / 180, aspect: aspect, near: 0.01)
        let view = lookAt(eye: SIMD3<Float>(eye), target: SIMD3<Float>(centre), up: SIMD3<Float>(up))
        p.invViewProj = (proj * view).inverse
        p.camPos = SIMD3<Float>(eye)
        p.orbitAngle = Float(a)
        p.time = Float(time.truncatingRemainder(dividingBy: 10_000))
        p.exposure = presentation.exposureScale
        p.stepScale = Float(quality.pick(0.5, 0.75, 1, 1.5))
        return (p, stream)
    }
}
