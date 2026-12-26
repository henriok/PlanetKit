import Metal
import MetalKit
import PlanetCore
import simd

/// What the system view's camera follows (#56).
public enum SystemFocus: Sendable, Equatable {
    /// A body, by index in `system.bodies`.
    case body(Int)
    /// A barycentre, by `Barycentre.id` (e.g. "pluto-charon").
    case barycentre(String)
}

/// Camera for the system view: orbits the star (or a focused planet).
public struct SystemCamera: Sendable {
    /// Horizontal angle around the target, radians.
    public var yaw: Double = 0.8
    /// Elevation above the system plane, radians.
    public var pitch: Double = 0.45
    /// Distance from the target in scene units.
    public var distance: Double = 70
    /// Point the camera looks at (star at the origin, or a planet).
    public var target = SIMD3<Double>()
    /// The default overview of the inner system.
    public init() {}

    /// Camera position in scene units.
    public var position: SIMD3<Double> {
        target + SIMD3(cos(pitch) * cos(yaw), sin(pitch), cos(pitch) * sin(yaw)) * distance
    }

    /// Orbits the camera by a drag in points (x right, y down).
    public mutating func drag(dx: Double, dy: Double) {
        yaw += dx * 0.006
        pitch = min(1.5, max(-1.5, pitch + dy * 0.006))
    }

    /// Multiplies the distance by `factor`, clamped to 1.5…400 scene units.
    public mutating func zoom(_ factor: Double) { distance = min(400, max(1.5, distance * factor)) }
}

// Swift mirrors of System.metal structs.
struct SysFrame {
    var viewProj = float4x4(1)
    var camPos = SIMD3<Float>()
    var starRadius: Float = 1
    var starColor = SIMD3<Float>(1, 1, 1)
    var exposure: Float = 1
    /// Extra brightness of the star billboard on top of `starColor` (#55).
    var starFlux: Float = 1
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
    /// The system drawn; replace it with `setSystem`.
    public private(set) var system: PlanetSystem {
        didSet { orbitCache = nil; binaryCurve = nil; warmBinaryCurve() }
    }
    /// Close-binary light curve (#113), computed once per system.
    var binaryCurve: [Double]?
    static let binaryCurveSamples = 48, binaryCurveGrid = 24

    /// Builds the close-binary light curve off the main thread (#123); the
    /// star's point stays steady until it is ready.
    func warmBinaryCurve() {
        guard let cb = system.closeBinary else { return }
        let n = Self.binaryCurveSamples, g = Self.binaryCurveGrid
        if cb.hasCachedLightCurve(samples: n, grid: g) { binaryCurve = cb.lightCurve(samples: n, grid: g); return }
        Task { @MainActor [weak self] in
            let curve = await Task.detached(priority: .userInitiated) { cb.lightCurve(samples: n, grid: g) }.value
            guard let self, self.system.closeBinary == cb else { return }
            self.binaryCurve = curve
        }
    }
    /// One summary per body, in `system.bodies` order.
    public private(set) var summaries: [PlanetSummary] = []
    /// Orbit camera around the star or the focused body.
    public var camera = SystemCamera()
    /// Simulated time in years; advanced by `yearsPerSecond` each frame.
    public var years: Double = 0
    /// Simulated years per display second.
    public var yearsPerSecond: Double = 0.05
    /// Planet spin, in turns per simulated second (display only).
    public var spinPerSecond: Double = 0.02
    /// Draws the orbit lines.
    public var showOrbits = true
    /// Asteroid belts and debris disks (#46): particles plus a faint dust band.
    public var showBelts = true
    /// Habitable zone (Kopparapu et al. 2014) as a tinted annulus in the
    /// ecliptic: optimistic margins soft, conservative zone fuller, with thin
    /// lines at the conservative limits. Off by default.
    public var showHabitableZone = false
    /// Rings around the bodies that lie inside the habitable zone (drawn only
    /// while `showHabitableZone` is on). Turn off to show just the zone, e.g.
    /// when the host marks habitable bodies in its own UI.
    public var showsHabitableMarkers = true
    /// Faint rings around bodies smaller on screen than about 5 px, so they
    /// stay findable at whole-system zoom (#36). Turn off when the host marks
    /// bodies in its own UI (#107); picking still finds tiny bodies, and they
    /// are then drawn at least `smallBodyMinPixels` across in radius so none
    /// disappears.
    public var showsSmallBodyMarkers = true
    /// Smallest on-screen radius in pixels of a body while
    /// `showsSmallBodyMarkers` is off (presentation only; 0 = true size).
    public var smallBodyMinPixels: Double = 1.5
    /// Strength of the habitable-zone overlay (presentation only).
    public var habitableZoneIntensity: Float = 0.05
    /// Display seconds (#51, #131): drives variable stars (one cycle per
    /// `StarVariability.displayCycleSeconds`), pulsars and flicker,
    /// independent of `yearsPerSecond`. Orbits run on `years`.
    public var time: Double = 0
    /// Current state of a variable star, nil for a steady one.
    public var starState: StarVariability.State? { system.variableState(seconds: time) }
    /// Star flux as this camera sees it now (#54), nil for a steady star:
    /// for an eclipsing pair the overlap of the two discs from the camera's
    /// direction, otherwise the light curve. `StarVariability.lightCurve(
    /// samples:viewDirection:primaryTemperatureK:)` gives the matching curve.
    public var observedStarFlux: Double? {
        system.observedStarFlux(seconds: time, viewDirection: camera.position)
    }
    /// Body the camera follows, or nil for the star (or a barycentre, see
    /// `focusTarget`). Setting it clears a barycentre focus.
    public var focus: Int? { didSet { focusBlend = 0; if focus != nil { focusedBarycentre = nil } } }
    /// Barycentre id the camera follows (#56), set by `focus(on: SystemFocus)`.
    public internal(set) var focusedBarycentre: String? { didSet { focusBlend = 0 } }
    /// What the camera follows now: a body, a barycentre, or nil for the star.
    public var focusTarget: SystemFocus? {
        if let id = focusedBarycentre { return .barycentre(id) }
        return focus.map { .body($0) }
    }
    public internal(set) var fps: Double = 0
    /// Time to build all summaries, in milliseconds (last `setSystem` / `loadSystem`).
    public internal(set) var buildMs: Double = 0
    /// True while `loadSystem` is still building summaries in the background.
    public internal(set) var isBuildingSummaries = false
    var loadGeneration = 0
    var builder: SummaryBuilder?

    let device: MTLDevice
    let queue: MTLCommandQueue
    let library: MTLLibrary
    let sphere: MTLBuffer, sphereIndices: MTLBuffer, sphereIndexCount: Int
    let ring: MTLBuffer, ringIndices: MTLBuffer, ringIndexCount: Int
    var bodyBuffer: MTLBuffer
    var orbitBuffer: MTLBuffer?
    /// Orbit shapes for the current `system` (#101): absolute for top-level
    /// bodies, relative to the parent for children. Dropped when `system` changes.
    var orbitCache: OrbitCache?
    /// Belt particles, one range per belt (built in `setSystem` / `loadSystem`).
    var beltBuffer: MTLBuffer?
    var beltRanges: [Range<Int>] = []
    let orbitSegments = 256
    /// Minimum on-screen radius in pixels below which a body gets a marker ring.
    static let markerMinPixels = 5.0
    var maps: MTLTexture?, glows: MTLTexture?, rings: MTLTexture?
    var pso: SystemPipelines?
    var offscreenPSO: SystemPipelines?
    var hostPSO: SystemPipelines?
    var post: PostProcessor?
    /// Exposure and bloom (#24). Presentation only; never stored in documents.
    public var presentation = PresentationSettings.standard
    /// Cost versus quality (#132). The system view is cheap; battery and
    /// balanced build fewer bloom levels, ultra draws like high.
    public var quality = RenderQuality.high
    static let sceneSamples = 4

    func postProcessor() throws -> PostProcessor {
        if let post { return post }
        let p = try PostProcessor(device: device)
        post = p
        return p
    }

    /// HDR frame (#24): scene into the linear target, bloom from the
    /// resolved (occluded) image, one composite into `destination`.
    func encodeHDR(cmd: MTLCommandBuffer, destination: MTLRenderPassDescriptor, format: MTLPixelFormat,
                   depth: MTLPixelFormat = .invalid, samples: Int, size: CGSize, pso: SystemPipelines, tonemap: Bool) throws {
        let post = try postProcessor()
        let scene = try post.scenePass(size: size, sampleCount: Self.sceneSamples, depthFormat: .depth32Float)
        encode(cmd: cmd, pass: scene, size: size, pso: pso)
        try post.finish(cmd: cmd, destination: destination, destinationFormat: format, destinationDepth: depth,
                        destinationSamples: samples, settings: presentation.at(quality), tonemap: tonemap)
    }
    /// The format set by `prepareHost(format:)`; nil outside host mode.
    public internal(set) var hostFormat: RenderTargetFormat?
    /// Host mode can leave the star billboard out.
    var drawStar = true
    var spin: Double = 0
    var focusBlend: Double = 1
    var lastTime = CACurrentMediaTime()
    var frameTimes: [Double] = []

    /// Global-layer grid for summaries: rivers and biomes at map scale only.
    public static let summaryFieldResolution = 64

    /// Builds a summary for every body, `mapWidth` pixels wide.
    /// - Throws: `RenderError` when the shaders or a Metal object cannot be created.
    public init(device: MTLDevice, system: PlanetSystem, mapWidth: Int = 512) throws {
        self.device = device
        self.system = system
        queue = try device.makeQueue()
        library = try ShaderLibrary.make(device: device, folder: "SystemShaders")
        (sphere, sphereIndices, sphereIndexCount) = try Self.makeSphere(device: device, n: 48)
        (ring, ringIndices, ringIndexCount) = try Self.makeRing(device: device)
        bodyBuffer = try device.makeBuffer(length: MemoryLayout<SysBody>.stride * 64, label: "system bodies")
        super.init()
        try setSystem(system, mapWidth: mapWidth)
        frameSystem()
    }

    /// Replaces the system and rebuilds every planet's summary on the GPU.
    /// Blocks until all are built; `loadSystem` does the same in the background.
    public func setSystem(_ s: PlanetSystem, mapWidth: Int = 512) throws {
        let t0 = CACurrentMediaTime()
        system = s
        buildBelts()
        loadGeneration += 1
        let builder = try summaryBuilder()
        let options = SummaryOptions(mapWidth: mapWidth, globalFieldResolution: Self.summaryFieldResolution)
        let list = s.bodies.map { builder.buildSync(spec: s.spec(of: $0), options: options) }
        try setSummaries(list)
        isBuildingSummaries = false
        buildMs = (CACurrentMediaTime() - t0) * 1000
    }

    /// Shows the system at once with placeholders, then builds the summaries
    /// in the background and swaps each one in as it finishes. Each body
    /// first asks `cached` (for example a disk cache keyed by
    /// `PlanetSummary.cacheKey`) and reports new ones through `built`.
    /// A later `loadSystem` or `setSystem` cancels the rest of this one.
    public func loadSystem(_ s: PlanetSystem, options: SummaryOptions = .standard,
                           optionsForBody: ((Int, SystemBody) -> SummaryOptions)? = nil,
                           cached: (@Sendable (PlanetSpec, SummaryOptions) -> PlanetSummary?)? = nil,
                           built: (@MainActor (Int, PlanetSummary) -> Void)? = nil) throws {
        let t0 = CACurrentMediaTime()
        system = s
        buildBelts()
        loadGeneration += 1
        let gen = loadGeneration
        let specs = s.bodies.map { s.spec(of: $0) }
        let opts = s.bodies.enumerated().map { optionsForBody?($0.offset, $0.element) ?? options }
        try setSummaries(specs.indices.map { PlanetSummary.placeholder(spec: specs[$0], mapWidth: opts[0].mapWidth) })
        isBuildingSummaries = !specs.isEmpty
        buildMs = 0
        let builder = try summaryBuilder()
        let width = opts.first?.mapWidth ?? options.mapWidth
        Task { @MainActor [weak self] in
            // Up to four bodies in flight; results arrive in completion order.
            await withTaskGroup(of: (Int, PlanetSummary, Bool).self) { group in
                var next = 0
                func add() {
                    guard next < specs.count else { return }
                    let i = next, spec = specs[i]
                    // Every layer shares one map size, so all bodies use the first body's width.
                    var o = opts[i]; o.mapWidth = width
                    next += 1
                    group.addTask {
                        if let hit = cached?(spec, o), hit.mapWidth == width { return (i, hit, true) }
                        return (i, builder.buildSync(spec: spec, options: o), false)
                    }
                }
                for _ in 0..<4 { add() }
                for await (i, summary, fromCache) in group {
                    guard let self, self.loadGeneration == gen else { group.cancelAll(); return }
                    self.setSummary(summary, at: i)
                    if !fromCache { built?(i, summary) }
                    add()
                }
            }
            guard let self, self.loadGeneration == gen else { return }
            self.isBuildingSummaries = false
            self.buildMs = (CACurrentMediaTime() - t0) * 1000
        }
    }

    /// Swaps in one body's summary. Returns false (and changes nothing) when
    /// the index is out of range or the map size differs from the others.
    @discardableResult
    public func setSummary(_ summary: PlanetSummary, at index: Int) -> Bool {
        guard summaries.indices.contains(index) else { return false }
        let old = summaries[index]
        guard summary.mapWidth == old.mapWidth, summary.mapHeight == old.mapHeight else { return false }
        summaries[index] = summary
        if !uploadLayer(index) { try? uploadTextures() }
        return true
    }

    func summaryBuilder() throws -> SummaryBuilder {
        if let b = builder { return b }
        let b = try SummaryBuilder(device: device)
        builder = b
        return b
    }

    /// Focuses a body and turns the camera towards its day side, a little off
    /// the star direction so the terminator shows. nil frames the whole system.
    public func focus(on index: Int?, distance: Double? = nil) {
        guard let i = index, i < system.bodies.count else { frameSystem(); return }
        let b = system.bodies[i]
        let p = displayPosition(i)
        camera.yaw = atan2(-p.z, -p.x) + 0.75
        camera.pitch = 0.3
        let r = SystemLayout.displayRadius(ofId: b.id, in: system)
        let extent = summaries.indices.contains(i) && summaries[i].hasRings ? Double(summaries[i].ringOuter) : 1.3
        camera.distance = distance ?? r * extent * 4.5
        focus = i
    }

    /// Focuses a body or a barycentre (#56). For a barycentre the camera
    /// holds on the pair's centre at a distance that fits its children's
    /// local orbits (the components, plus moons with `includeMoons`).
    /// Unknown ids and nil frame the whole system.
    public func focus(on target: SystemFocus?, distance: Double? = nil, includeMoons: Bool = false) {
        switch target {
        case .body(let i)?: focus(on: i, distance: distance)
        case .barycentre(let id)? where system.barycentres.contains(where: { $0.id == id }):
            let p = SystemLayout.displayPosition(ofId: id, in: system, years: years)
            camera.yaw = atan2(-p.z, -p.x) + 0.75
            camera.pitch = 0.45
            camera.distance = distance ?? barycentreFramingDistance(id, includeMoons: includeMoons)
            focus = nil
            focusedBarycentre = id
        default: frameSystem()
        }
    }

    /// Camera distance that shows a barycentre's children with some margin.
    func barycentreFramingDistance(_ id: String, includeMoons: Bool) -> Double {
        let kids = system.bodies.filter { $0.parentId == id && (includeMoons || $0.component != nil) }
        let list = kids.isEmpty ? system.bodies.filter { $0.parentId == id } : kids
        let extent = list.map { b -> Double in
            // Largest local offset over one orbit, so the framing does not pulse.
            let path = SystemLayout.orbitPath(ofId: b.id, in: system, years: years, segments: 32)
            let centre = SystemLayout.displayPosition(ofId: id, in: system, years: years)
            let reach = path.map { simd_length($0 - centre) }.max() ?? 0
            return max(reach, simd_length(SystemLayout.localOffset(ofId: b.id, in: system, years: years)))
                + SystemLayout.displayRadius(ofId: b.id, in: system)
        }.max() ?? 1
        return max(extent * 3.2, 2)
    }

    /// Scene position of the current focus target, nil for the star.
    func focusPosition() -> SIMD3<Double>? {
        if let id = focusedBarycentre { return SystemLayout.displayPosition(ofId: id, in: system, years: years) }
        return focus.flatMap { $0 < system.bodies.count ? displayPosition($0) : nil }
    }

    /// Screen-space hit test for barycentres: id of the pair whose centre
    /// (or component orbit) is under `point`, or nil.
    public func barycentre(at point: CGPoint, viewSize: CGSize) -> String? {
        let vp = viewProjection(size: viewSize)
        func screen(_ p: SIMD3<Double>) -> CGPoint? {
            let c = vp * SIMD4<Float>(SIMD3<Float>(p), 1)
            guard c.w > 0 else { return nil }
            return CGPoint(x: (Double(c.x / c.w) * 0.5 + 0.5) * viewSize.width,
                           y: (0.5 - Double(c.y / c.w) * 0.5) * viewSize.height)
        }
        var best: (String, Double)?
        for bc in system.barycentres {
            guard let c = screen(SystemLayout.displayPosition(ofId: bc.id, in: system, years: years)) else { continue }
            // Tolerance: the larger of 14 px and the components' on-screen orbit.
            var tol = 14.0
            for b in system.bodies where b.parentId == bc.id && b.component != nil {
                if let q = screen(SystemLayout.displayPosition(ofId: b.id, in: system, years: years)) {
                    tol = max(tol, hypot(q.x - c.x, q.y - c.y) * 1.1)
                }
            }
            let d = hypot(c.x - point.x, c.y - point.y)
            if d < tol && d < (best?.1 ?? .infinity) { best = (bc.id, d) }
        }
        return best?.0
    }

    /// Distance that fits the outermost orbit in view.
    public func frameSystem() {
        focusedBarycentre = nil
        let outer = (system.bodies.map { SystemLayout.orbitRadius(au: system.heliocentricAU(of: $0)) }
                     + system.belts.map { SystemLayout.orbitRadius(au: $0.outerAU) }
                     // Comets (#115): their active inner arc, not the far aphelion.
                     + system.comets.map { SystemLayout.orbitRadius(au: min(max($0.perihelionAU * 4, 3), 30)) }).max() ?? 10
        camera.distance = outer * 2.1
        focus = nil
    }

    /// Uses summaries built elsewhere (cached or computed in the background).
    /// Must match `system.bodies` in order and count.
    public func setSummaries(_ list: [PlanetSummary]) throws {
        summaries = list
        if list.count * MemoryLayout<SysBody>.stride > bodyBuffer.length {
            bodyBuffer = try device.makeBuffer(length: MemoryLayout<SysBody>.stride * list.count * 2, label: "system bodies")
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
        // Scene: 4× MSAA HDR target owned by PlanetKit; the view gets the composite (#24).
        view.sampleCount = 1
        view.depthStencilPixelFormat = .invalid
        pso = try SystemPipelines(device: device, library: library, color: hdrSceneFormat,
                                  depth: .depth32Float, samples: Self.sceneSamples)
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
        try? encodeHDR(cmd: cmd, destination: pass, format: view.colorPixelFormat, samples: view.sampleCount,
                       size: view.drawableSize, pso: pso, tonemap: true)
        cmd.present(drawable)
        cmd.commit()
    }

    /// Moves simulated time, spin and the focus transition on by `dt` seconds.
    /// The `MTKView` path calls this each frame; in host mode the host does.
    public func advance(dt: Double) {
        years += dt * yearsPerSecond
        time += dt
        spin += dt * spinPerSecond
        if focusBlend < 1 { focusBlend = min(1, focusBlend + dt * 1.5) }
        let goal = focusPosition() ?? .zero
        let k = focusBlend < 1 ? focusBlend * focusBlend * (3 - 2 * focusBlend) : 1
        camera.target = camera.target + (goal - camera.target) * k
    }

    /// Screen-space hit test: index of the body under a point in the view
    /// (pixels, origin top left), or nil.
    public func body(at point: CGPoint, viewSize: CGSize) -> Int? {
        let vp = viewProjection(size: viewSize)
        var best: (Int, Double)?
        for (i, b) in system.bodies.enumerated() {
            let p = displayPosition(i)
            let c = vp * SIMD4<Float>(SIMD3<Float>(p), 1)
            guard c.w > 0 else { continue }
            let sx = (Double(c.x / c.w) * 0.5 + 0.5) * viewSize.width
            let sy = (0.5 - Double(c.y / c.w) * 0.5) * viewSize.height
            let r = SystemLayout.displayRadius(ofId: b.id, in: system)
            let pr = max(14, r / Double(c.w) * viewSize.height * 1.1)   // picking tolerance keeps tiny bodies clickable
            let d = hypot(sx - point.x, sy - point.y)
            if d < pr && d < (best?.1 ?? .infinity) { best = (i, d) }
        }
        return best?.0
    }
}
