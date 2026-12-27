import Metal
import MetalKit
import PlanetCore
import simd

/// Surface detail level for patches seen from afar (#100, #90). Set through `RenderQuality`.
enum SurfaceDetail: String, Sendable, CaseIterable {
    /// Per-pixel roads and city lights at every distance.
    case full
    /// Far patches without per-pixel roads and city lights: about 11 % faster from orbit.
    case low
}

/// Renders one planet in view 2. Thread model: patch selection on the render
/// thread, patch generation on a separate GPU queue, drawing on the main queue.
@MainActor
public final class PlanetRenderer: NSObject, MTKViewDelegate {
    /// The planet drawn; changing it rebuilds the planet.
    public var spec: PlanetSpec { didSet { specChanged(old: oldValue) } }
    /// Orbit camera; ignored while `surface` is set.
    public var camera = OrbitCamera()
    public var time: Double = 0
    /// Turns per display second in the renderer's own view.
    public var spinSpeed: Double = 0.01
    /// Weather clock in planet days (#62). `nil` follows the spin: one day
    /// per turn, so a paused or frozen planet keeps a still sky.
    public var weatherDays: Double?
    /// Cloud patches closer than this (planet radii) keep their cached clouds;
    /// moving weather fades in out to twice the distance (#62).
    @_spi(Diagnostics) public var liveWeatherNear: Double = 0.05
    /// Cost versus quality (#132). Battery: twice as coarse geometry and
    /// far patches without per-pixel roads and city lights (cities show as
    /// a smooth glow, roads as night light strings); balanced: a third
    /// coarser, same far shading as battery; high: the default; ultra: a
    /// third finer geometry. Close patches always get full shading.
    public var quality = RenderQuality.high {
        didSet { surfaceDetail = quality <= .balanced ? .low : .full; pixelsPerCell = quality.pick(6, 4, 3, 2) }
    }
    /// Far shading, follows `quality` (reference scenes set it directly).
    var surfaceDetail = SurfaceDetail.full
    /// Geometry density: target on-screen size of one grid cell in pixels. Follows `quality`.
    @_spi(Diagnostics) public var pixelsPerCell: Double = 3.0
    /// Adaptive multiplier on pixelsPerCell (1 = full detail) driven by GPU time.
    @_spi(Diagnostics) public internal(set) var qualityScale: Double = 1.0
    /// GPU frame budget in ms for the adaptive detail controller (60 fps).
    @_spi(Diagnostics) public var gpuBudgetMs: Double = 14.0
    /// Lowers geometry detail when a frame exceeds `gpuBudgetMs` (own view only).
    public var adaptiveDetail = true
    /// Draws the equator ring and the spin axis.
    public var showGuides = false
    /// Surface view (#4): when set, replaces the orbit camera with an eye-height observer.
    public var surface: SurfaceCamera?
    /// Surface view: the sky pass dims what is already in the target (host
    /// stars, moons) by the air's transmittance. Set per frame by host mode.
    var skyTransmittance = false
    var lastGPUms: Double = 0
    let gpuTimer = GPUTimer()
    /// Direction towards the star in world space.
    public var sunDirection = SIMD3<Double>(1, 0.15, 0.35)
    public internal(set) var fps: Double = 0
    /// Terrain patches drawn in the last frame.
    public internal(set) var patchCount = 0
    /// Cloud patches drawn in the last frame.
    @_spi(Diagnostics) public internal(set) var cloudPatchCount = 0
    /// Cloud patch detail relative to the ground (1 = same patches as the ground).
    @_spi(Diagnostics) public var cloudDetailFactor: Double = 0.35
    /// Detail kept for patches seen edge-on, relative to face-on (1 = off).
    @_spi(Diagnostics) public var grazingDetailFloor: Double = 0.4
    /// Blend each patch towards its parent's shape near the split distance (no popping).
    @_spi(Diagnostics) public var geomorph = true
    /// Profiling only: passes left out of the frame, to measure each pass's cost.
    public var skippedPasses: Set<RenderPass> = []
    /// Ground patches drawn with a coarser stand-in in the last frame.
    @_spi(Diagnostics) public internal(set) var fallbackCount = 0
    /// Sum of missing depth levels over those stand-ins.
    @_spi(Diagnostics) public internal(set) var fallbackDepthDeficit = 0
    /// Screen-size weighted stand-ins in the last frame (lower is better).
    @_spi(Diagnostics) public internal(set) var fallbackScreenWeight = 0.0
    /// Render GPU time per frame of the last `simulateMove` run.
    @_spi(Diagnostics) public internal(set) var lastMoveFrameMs: [Double] = []
    /// Upper bound on patches generated per frame.
    @_spi(Diagnostics) public var maxPatchGenerationsPerFrame: Int {
        get { cache.maxGenerationsPerFrame }
        set { cache.maxGenerationsPerFrame = newValue }
    }
    @_spi(Diagnostics) public var onFrame: ((PlanetRenderer) -> Void)?

    let device: MTLDevice
    let queue: MTLCommandQueue
    let library: MTLLibrary
    let gpu: GPUContext
    let cache: PatchCache
    let meshes: ShellMeshes
    /// On-screen pipelines; `nil` until `configure(view:)`.
    var pipelines: Pipelines?
    var offscreen: Pipelines?
    /// Pipelines for host mode (`prepareHost(format:)`).
    var hostPipelines: Pipelines?
    var post: PostProcessor?
    /// Exposure and bloom (#24). Presentation only; never stored in documents.
    public var presentation = PresentationSettings.standard
    /// The format set by `prepareHost(format:)`; nil outside host mode.
    public internal(set) var hostFormat: RenderTargetFormat?
    var platesBuffer: MTLBuffer
    var stormsBuffer: MTLBuffer
    /// Global-layer field (erosion, climate, biomes) per cube-grid cell; 32 bytes per cell.
    var fieldBuffer: MTLBuffer
    var fieldN: Int32 = 0
    /// Rivers, climate and biomes of the current planet, once computed.
    public internal(set) var globalFields: GlobalFields?
    /// Whether the global layer (rivers, climate, biomes) is computed and used.
    public var globalLayerEnabled = true { didSet { if oldValue != globalLayerEnabled { rebuildPlanet() } } }
    /// Grid resolution of the global layer (cells per cube face edge).
    public var globalFieldResolution = 192
    /// Compute the global layer before returning from a rebuild (tools, tests);
    /// the app computes it in the background instead. Set it at creation with
    /// `init(device:spec:globalFieldResolution:globalLayerSynchronous:)` so the
    /// first build does not block either.
    public var globalLayerSynchronous = true
    /// True while a background global-layer simulation is running for the current spec.
    public internal(set) var isGlobalLayerPending = false
    /// Called on the main actor when a background global layer has been applied.
    public var onGlobalLayerReady: ((PlanetRenderer) -> Void)?
    var globalGeneration = 0
    var waterLevel: Float = 0
    var lastFrameTime = CACurrentMediaTime()
    var frameCounter = FrameRateCounter()
    var selector = QuadtreeSelector()
    let inflight = DispatchSemaphore(value: 3)
    var heightProbe: (dir: SIMD3<Double>, h: Float)?

    /// A planet with a global layer of `globalFieldResolution` cells per face edge, computed before returning.
    public convenience init(device: MTLDevice, spec: PlanetSpec, globalFieldResolution: Int) throws {
        try self.init(device: device, spec: spec, fieldResolution: globalFieldResolution)
    }

    /// With `globalLayerSynchronous: false` this returns at once: the planet is
    /// drawn without the global layer (rivers, climate, biomes, settlements)
    /// and refines when the background simulation finishes
    /// (`isGlobalLayerPending`, `onGlobalLayerReady`).
    public convenience init(device: MTLDevice, spec: PlanetSpec, globalFieldResolution: Int = 192,
                            globalLayerSynchronous: Bool) throws {
        try self.init(device: device, spec: spec, fieldResolution: globalFieldResolution,
                      synchronous: globalLayerSynchronous)
    }

    /// A planet with the default global layer, computed before returning.
    public convenience init(device: MTLDevice, spec: PlanetSpec) throws {
        try self.init(device: device, spec: spec, fieldResolution: 192)
    }

    init(device: MTLDevice, spec: PlanetSpec, fieldResolution: Int, synchronous: Bool = true) throws {
        self.device = device
        self.spec = spec
        globalFieldResolution = fieldResolution
        globalLayerSynchronous = synchronous
        queue = try device.makeQueue()
        library = try ShaderLibrary.make(device: device)
        gpu = GPUContext(device: device, queue: queue, library: library)
        cache = try PatchCache(device: device, library: library)
        meshes = try ShellMeshes(device: device)
        platesBuffer = try device.makeBuffer(length: FeatureBuffer.platesLength, label: "plates")
        stormsBuffer = try device.makeBuffer(length: GiantStormBuffer.capacity * GiantStormBuffer.stride, label: "giant storms")
        fieldBuffer = try device.makeBuffer(length: 64, options: .storageModeShared, label: "global field")
        super.init()
        rebuildPlanet()
    }

    public func configure(view: MTKView) throws {
        view.device = device
        view.colorPixelFormat = .bgra8Unorm_srgb
        view.depthStencilPixelFormat = .depth32Float
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        view.preferredFramesPerSecond = 120
        // The scene is drawn with 4× MSAA into PlanetKit's HDR target (#24);
        // the view only receives the full-screen tone-mapped composite.
        view.sampleCount = 1
        view.depthStencilPixelFormat = .invalid
        pipelines = try Pipelines(device: device, library: library, colorFormat: hdrSceneFormat,
                                  depthFormat: .depth32Float, sampleCount: Self.sceneSamples)
        view.delegate = self
    }

    static let sceneSamples = 4

    /// Shared HDR post-processor (bloom, tone mapping), created on first use.
    func postProcessor() throws -> PostProcessor {
        if let post { return post }
        let p = try PostProcessor(device: device)
        post = p
        return p
    }

    private func specChanged(old: PlanetSpec) {
        // The name is metadata only; renaming must not regenerate the planet.
        var a = old; a.name = spec.name
        if a != spec { rebuildPlanet() }
    }

    /// Recomputes the global layer (plates, sea level) and drops cached patches.
    func rebuildPlanet() {
        FeatureBuffer.fill(platesBuffer, spec: spec)
        fieldN = 0
        globalFields = nil
        waterLevel = computeWaterLevel()
        // On a failed allocation keep the previous storms rather than crash (#133).
        if let storms = try? GiantStormBuffer.make(device: device, spec: spec) { stormsBuffer = storms.buffer }
        globalGeneration += 1
        isGlobalLayerPending = false
        if globalLayerEnabled && (spec.fab.kind == .solid || spec.fab.kind == .micro) {
            let inputs = globalInputs(n: globalFieldResolution)
            if globalLayerSynchronous {
                uploadGlobalFields(Self.simulate(inputs))
            } else {
                // Show the planet without the global layer at once, refine when ready.
                let gen = globalGeneration
                isGlobalLayerPending = true
                Task.detached(priority: .userInitiated) {
                    let f = Self.simulate(inputs)
                    await MainActor.run { [weak self] in
                        guard let self, self.globalGeneration == gen else { return }
                        self.uploadGlobalFields(f)
                        self.heightProbe = nil
                        self.cache.invalidate()
                        self.isGlobalLayerPending = false
                        self.onGlobalLayerReady?(self)
                    }
                }
            }
        }
        heightProbe = nil
        cache.invalidate()
    }

    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    @_spi(Diagnostics) public var debugSummary: String {
        let plates = PlateBuilder.plates(for: spec)
        let cont = plates.filter { $0.centre.w > 0.5 }.count
        return "waterLevel=\(waterLevel) plates=\(plates.count) continental=\(cont) mountainScale=\(mountainScale)"
    }
}
