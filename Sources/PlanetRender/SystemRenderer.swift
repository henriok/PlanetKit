import Metal
import MetalKit
import PlanetCore
import simd

/// Camera for the system view: orbits the star (or a focused planet).
public struct SystemCamera: Sendable {
    public var yaw: Double = 0.8
    public var pitch: Double = 0.45
    /// Distance from the target in scene units.
    public var distance: Double = 70
    /// Point the camera looks at (star at the origin, or a planet).
    public var target = SIMD3<Double>()
    public init() {}

    public var position: SIMD3<Double> {
        target + SIMD3(cos(pitch) * cos(yaw), sin(pitch), cos(pitch) * sin(yaw)) * distance
    }

    public mutating func drag(dx: Double, dy: Double) {
        yaw += dx * 0.006
        pitch = min(1.5, max(-1.5, pitch + dy * 0.006))
    }

    public mutating func zoom(_ factor: Double) { distance = min(400, max(1.5, distance * factor)) }
}

// Swift mirrors of System.metal structs.
struct SysFrame {
    var viewProj = float4x4(1)
    var camPos = SIMD3<Float>()
    var starRadius: Float = 1
    var starColor = SIMD3<Float>(1, 1, 1)
    var exposure: Float = 1
}

struct SysBody {
    var model = float4x4(1)
    var centre = SIMD3<Float>()
    var radius: Float = 1
    var atmoColor = SIMD3<Float>()
    var atmoDensity: Float = 0
    var ringInner: Float = 0
    var ringOuter: Float = 0
    var hasEmission: Int32 = 0
    var pad: Float = 0
    var ringColor = SIMD3<Float>()
    var pad2: Float = 0
}

/// Draws one star system (view 1): the star, its planets as textured spheres
/// from their `PlanetSummary`, rings and orbit lines. Built for up to a few
/// dozen bodies; all planets are drawn with one instanced call.
@MainActor
public final class SystemRenderer: NSObject, MTKViewDelegate {
    public private(set) var system: PlanetSystem
    public private(set) var summaries: [PlanetSummary] = []
    public var camera = SystemCamera()
    /// Simulated time in years; advanced by `yearsPerSecond` each frame.
    public var years: Double = 0
    public var yearsPerSecond: Double = 0.05
    /// Planet spin, in turns per simulated second (display only).
    public var spinPerSecond: Double = 0.02
    public var showOrbits = true
    /// Body the camera follows, or nil for the star.
    public var focus: Int? { didSet { focusBlend = 0 } }
    public internal(set) var fps: Double = 0
    /// Time to build all summaries, in milliseconds (last `setSystem`).
    public internal(set) var buildMs: Double = 0

    let device: MTLDevice
    let queue: MTLCommandQueue
    let library: MTLLibrary
    let sphere: MTLBuffer, sphereIndices: MTLBuffer, sphereIndexCount: Int
    let ring: MTLBuffer, ringIndices: MTLBuffer, ringIndexCount: Int
    var bodyBuffer: MTLBuffer
    var orbitBuffer: MTLBuffer?
    let orbitSegments = 256
    var maps: MTLTexture?, glows: MTLTexture?, rings: MTLTexture?
    var pso: SystemPipelines?
    var offscreenPSO: SystemPipelines?
    var hostPSO: SystemPipelines?
    public internal(set) var hostFormat: RenderTargetFormat?
    /// Host mode can leave the star billboard out.
    var drawStar = true
    var spin: Double = 0
    var focusBlend: Double = 1
    var lastTime = CACurrentMediaTime()
    var frameTimes: [Double] = []

    /// Global-layer grid for summaries: rivers and biomes at map scale only.
    public static let summaryFieldResolution = 64

    public init(device: MTLDevice, system: PlanetSystem, mapWidth: Int = 512) throws {
        self.device = device
        self.system = system
        queue = device.makeCommandQueue()!
        library = try ShaderLibrary.make(device: device, folder: "SystemShaders")
        (sphere, sphereIndices, sphereIndexCount) = Self.makeSphere(device: device, n: 48)
        (ring, ringIndices, ringIndexCount) = Self.makeRing(device: device)
        bodyBuffer = device.makeBuffer(length: MemoryLayout<SysBody>.stride * 64)!
        super.init()
        try setSystem(system, mapWidth: mapWidth)
        frameSystem()
    }

    /// Replaces the system and rebuilds every planet's summary on the GPU.
    public func setSystem(_ s: PlanetSystem, mapWidth: Int = 512) throws {
        let t0 = CACurrentMediaTime()
        system = s
        var list: [PlanetSummary] = []
        for b in s.bodies {
            let r = try PlanetRenderer(device: device, spec: s.spec(of: b), globalFieldResolution: Self.summaryFieldResolution)
            list.append(r.summary(mapWidth: mapWidth))
        }
        try setSummaries(list)
        buildMs = (CACurrentMediaTime() - t0) * 1000
    }

    /// Focuses a body and turns the camera towards its day side, a little off
    /// the star direction so the terminator shows. nil frames the whole system.
    public func focus(on index: Int?, distance: Double? = nil) {
        guard let i = index, i < system.bodies.count else { frameSystem(); return }
        let b = system.bodies[i]
        let p = SystemLayout.position(of: b, in: system, years: years)
        camera.yaw = atan2(-p.z, -p.x) + 0.75
        camera.pitch = 0.3
        let r = SystemLayout.planetRadius(km: b.spec.radiusKm)
        let extent = summaries.indices.contains(i) && summaries[i].hasRings ? Double(summaries[i].ringOuter) : 1.3
        camera.distance = distance ?? r * extent * 4.5
        focus = i
    }

    /// Distance that fits the outermost orbit in view.
    public func frameSystem() {
        let outer = system.bodies.map { SystemLayout.orbitRadius(au: $0.orbitAU) }.max() ?? 10
        camera.distance = outer * 2.1
        focus = nil
    }

    /// Uses summaries built elsewhere (cached or computed in the background).
    /// Must match `system.bodies` in order and count.
    public func setSummaries(_ list: [PlanetSummary]) throws {
        summaries = list
        if list.count * MemoryLayout<SysBody>.stride > bodyBuffer.length {
            bodyBuffer = device.makeBuffer(length: MemoryLayout<SysBody>.stride * list.count * 2)!
        }
        try uploadTextures()
        buildOrbits()
    }

    public func configure(view: MTKView) throws {
        view.device = device
        view.colorPixelFormat = .bgra8Unorm_srgb
        view.depthStencilPixelFormat = .depth32Float
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        view.preferredFramesPerSecond = 120
        view.sampleCount = 4
        pso = try SystemPipelines(device: device, library: library, color: view.colorPixelFormat,
                                  depth: view.depthStencilPixelFormat, samples: view.sampleCount)
        view.delegate = self
    }

    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    public func draw(in view: MTKView) {
        guard let pso, let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let cmd = queue.makeCommandBuffer() else { return }
        let now = CACurrentMediaTime()
        let dt = min(now - lastTime, 0.1)
        lastTime = now
        advance(dt: dt)
        frameTimes.append(dt)
        if frameTimes.count > 60 { frameTimes.removeFirst() }
        fps = Double(frameTimes.count) / max(frameTimes.reduce(0, +), 1e-6)
        encode(cmd: cmd, pass: pass, size: view.drawableSize, pso: pso)
        cmd.present(drawable)
        cmd.commit()
    }

    /// Moves simulated time, spin and the focus transition on by `dt` seconds.
    /// The `MTKView` path calls this each frame; in host mode the host does.
    public func advance(dt: Double) {
        years += dt * yearsPerSecond
        spin += dt * spinPerSecond
        if focusBlend < 1 { focusBlend = min(1, focusBlend + dt * 1.5) }
        let goal = focus.flatMap { $0 < system.bodies.count ? SystemLayout.position(of: system.bodies[$0], in: system, years: years) : nil } ?? .zero
        let k = focusBlend < 1 ? focusBlend * focusBlend * (3 - 2 * focusBlend) : 1
        camera.target = camera.target + (goal - camera.target) * k
    }

    /// Screen-space hit test: index of the body under a point in the view
    /// (pixels, origin top left), or nil.
    public func body(at point: CGPoint, viewSize: CGSize) -> Int? {
        let vp = viewProjection(size: viewSize)
        var best: (Int, Double)?
        for (i, b) in system.bodies.enumerated() {
            let p = SystemLayout.position(of: b, in: system, years: years)
            let c = vp * SIMD4<Float>(SIMD3<Float>(p), 1)
            guard c.w > 0 else { continue }
            let sx = (Double(c.x / c.w) * 0.5 + 0.5) * viewSize.width
            let sy = (0.5 - Double(c.y / c.w) * 0.5) * viewSize.height
            let r = SystemLayout.planetRadius(km: b.spec.radiusKm)
            let pr = max(14, r / Double(c.w) * viewSize.height * 1.1)
            let d = hypot(sx - point.x, sy - point.y)
            if d < pr && d < (best?.1 ?? .infinity) { best = (i, d) }
        }
        return best?.0
    }
}
