import CoreGraphics
import Foundation
import ImageIO
import Metal
import MetalKit
import PlanetCore
import UniformTypeIdentifiers
import simd

/// Schwarzschild radius in kilometres for a given mass (solar masses).
public enum BlackHolePhysics {
    /// ≈ 2GM☉/c² in km.
    public static func schwarzschildRadiusKm(massSolar: Double) -> Double { 2.95 * massSolar }
}

/// Orbit camera for the black hole view (target at the origin).
public struct BlackHoleCamera: Sendable {
    /// Distances `zoom` keeps to, in Rs (#44). Hosts that set `distanceRs`
    /// directly can clamp to it. Inside ~4.5 Rs the view is mostly shadow.
    public static let distanceRange: ClosedRange<Double> = 4.5...200

    public var yaw = 0.55
    public var pitch = 0.38
    /// Distance from the hole in multiples of `schwarzschildRadius`.
    public var distanceRs = 28.0

    public init() {}

    public var position: SIMD3<Double> {
        let d = distanceRs
        return SIMD3(cos(pitch) * cos(yaw), sin(pitch), cos(pitch) * sin(yaw)) * d
    }

    public mutating func drag(dx: Double, dy: Double) {
        yaw += dx * 0.006
        pitch = min(1.45, max(-1.45, pitch + dy * 0.006))
    }

    public mutating func zoom(_ factor: Double) {
        distanceRs = min(Self.distanceRange.upperBound, max(Self.distanceRange.lowerBound, distanceRs * factor))
    }
}

/// Ray-march cost of `BlackHoleRenderer` (#44). Most of the frame time is the
/// per-pixel geodesic integration, so it scales with pixel count × steps.
public struct BlackHoleQuality: Sendable, Equatable {
    /// Fraction of the output resolution the ray marcher runs at, 0.25…1;
    /// the result is upsampled (bilinear) before bloom and tone mapping.
    public var renderScale: Double
    /// Upper bound on integration steps per pixel, 64…400. Rays that escape
    /// early stop long before; the limit matters near the photon sphere.
    public var maxSteps: Int

    public init(renderScale: Double = 1, maxSteps: Int = 400) {
        self.renderScale = min(max(renderScale, 0.25), 1)
        self.maxSteps = min(max(maxSteps, 64), 400)
    }

    /// Full resolution, 400 steps (the default).
    public static let full = BlackHoleQuality()
    /// Three quarters resolution, 300 steps: about half the cost.
    public static let balanced = BlackHoleQuality(renderScale: 0.75, maxSteps: 300)
    /// Half resolution, 240 steps: roughly a fifth of the cost.
    public static let fast = BlackHoleQuality(renderScale: 0.5, maxSteps: 240)
}

struct BHParams {
    var invViewProj = float4x4(1)
    var camPos = SIMD3<Float>()
    var Rs: Float = 1
    var diskInnerRs: Float = 3
    var diskOuterRs: Float = 22
    var diskNormal = SIMD3<Float>(0, 1, 0)
    var showDisk: Float = 1
    var exposure: Float = 1
    var time: Float = 0
    var spin: Float = 0
    var showCompanion: Float = 0
    var companionRadiusRs: Float = 0
    var companionLuma: Float = 1
    var companionRoche: Float = 0
    var companionStream: Float = 0
    var padAlign0: Float = 0
    var padAlign1: Float = 0
    var companionPos = SIMD3<Float>()
    var padPos: Float = 0
    var companionColor = SIMD3<Float>(1, 1, 1)
    var padCol: Float = 0
    var companionToBH = SIMD3<Float>(1, 0, 0)
    var padBH: Float = 0
    /// Rotation world → background frame (columns), for `backgroundTexture`.
    var bgRotation = float3x3(1)
    var maxSteps: Int32 = 400
    /// 0 procedural star field, 1 cube map, 2 equirectangular 2D texture.
    var bgMode: Int32 = 0
    var bgIntensity: Float = 1
    var padTail: Float = 0
    var hotSpot = SIMD3<Float>(0, 0, 0)
    var hotSpotIntensity: Float = 0
    var streamCenter = SIMD3<Float>(0, 0, 0)
    var streamBound: Float = 0
    var streamCount: Int32 = 0
    var streamWidthRs: Float = 0.35
    var companionIrradiation: Float = 0
    var padS: Float = 0
}

struct BlackHolePipelines {
    let fullscreen: MTLRenderPipelineState

    init(device: MTLDevice, library: MTLLibrary, color: MTLPixelFormat, depth: MTLPixelFormat, samples: Int) throws {
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: "bhVertex")
        d.fragmentFunction = library.makeFunction(name: "bhFragment")
        d.colorAttachments[0].pixelFormat = color
        d.depthAttachmentPixelFormat = depth
        d.rasterSampleCount = samples
        fullscreen = try device.makeRenderPipelineState(descriptor: d)
    }
}

/// Ray-marched stellar-mass black hole with gravitational lensing and an optional accretion disk.
@MainActor
public final class BlackHoleRenderer: NSObject, MTKViewDelegate {
    /// Schwarzschild radius in scene units (world-space horizon size).
    public var schwarzschildRadius: Float = 1
    /// Mass in M☉; changes `schwarzschildRadius` only through `syncRadiusToMass` or `system`.
    public var massSolar: Double = 10
    public var showAccretionDisk = true
    /// Disk plane tilt (degrees); 0 = equatorial (normal +Y).
    public var diskInclinationDeg: Float = 17
    public var diskInnerRs: Float = 3
    public var diskOuterRs: Float = 22
    /// Reserved for Kerr spin; the geodesics are Schwarzschild, so it has no effect yet.
    public var spin: Float = 1
    public var camera = BlackHoleCamera()
    /// Optional companion star (lensed in the ray marcher). Independent of `showAccretionDisk`.
    public var companion: BlackHoleCompanion?
    /// Animation time of the disk turbulence (seconds).
    public var time: Float = 0
    /// Companion orbit clock in display seconds. Hosts may set it directly,
    /// for example to scrub or to restore a saved moment.
    public var orbitTime: Double = 0
    /// How fast `orbitTime` runs relative to wall time in `draw(in:)` and
    /// `advance(dt:)`: 1 is the preset's display period, 0 pauses the orbit
    /// (so a lensing alignment from `placeCompanionBehindHole` stays put)
    /// while the disk keeps turning.
    public var orbitTimeScale: Double = 1
    /// Scale used by `system` and `syncRadiusToMass()`.
    public private(set) var kmPerSceneUnit: Double = 1e6
    /// Exposure offset from the system (`BlackHoleSystem.exposureBiasEV`),
    /// added to `presentation.exposureEV` at draw time (#44).
    public var exposureBiasEV: Float = 0
    /// Ray-march cost versus quality (#44). See `BlackHoleQuality`.
    public var quality = BlackHoleQuality.full
    /// Host sky seen through the lens (#42): a cube map, or a 2D
    /// equirectangular texture (longitude across, latitude down), in linear
    /// HDR radiance. Escaped rays sample it; nil keeps the procedural star field.
    public var backgroundTexture: MTLTexture?
    /// Rotation from this renderer's world frame (y = disk-plane north before
    /// the disk tilt) into the background texture's frame, for example the
    /// host's ICRS sky. Identity by default.
    public var backgroundFrame = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
    /// Brightness multiplier for `backgroundTexture` (linear).
    public var backgroundIntensity: Float = 1
    public var presentation = PresentationSettings(exposureEV: -0.25, bloomIntensity: 0.55, bloomThreshold: 0.45)
    public internal(set) var fps: Double = 0

    /// The whole system as one value. Setting it replaces mass (and the
    /// Schwarzschild radius), disk state and geometry and the companion; camera,
    /// clocks and presentation are left alone.
    public var system: BlackHoleSystem {
        get {
            BlackHoleSystem(massSolar: massSolar, showAccretionDisk: showAccretionDisk,
                            diskInclinationDeg: diskInclinationDeg, diskInnerRs: diskInnerRs,
                            diskOuterRs: diskOuterRs, companion: companion, exposureBiasEV: exposureBiasEV)
        }
        set {
            massSolar = newValue.massSolar
            showAccretionDisk = newValue.showAccretionDisk
            diskInclinationDeg = newValue.diskInclinationDeg
            diskInnerRs = newValue.diskInnerRs
            diskOuterRs = newValue.diskOuterRs
            companion = newValue.companion
            exposureBiasEV = newValue.exposureBiasEV
            syncRadiusToMass(kmPerSceneUnit: kmPerSceneUnit)
        }
    }

    /// Restores every setting to the defaults of a new renderer: the isolated
    /// system, a fresh camera, both clocks at 0, orbit time scale 1, full
    /// quality, no background texture and the default presentation. GPU
    /// resources are kept.
    public func reset() {
        system = .isolated
        camera = BlackHoleCamera()
        time = 0
        orbitTime = 0
        orbitTimeScale = 1
        spin = 1
        quality = .full
        backgroundTexture = nil
        backgroundFrame = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        backgroundIntensity = 1
        presentation = PresentationSettings(exposureEV: -0.25, bloomIntensity: 0.55, bloomThreshold: 0.45)
    }

    /// Presentation used for a frame: `presentation` plus the system's
    /// exposure bias.
    var effectivePresentation: PresentationSettings {
        var p = presentation
        p.exposureEV += exposureBiasEV
        return p
    }

    let device: MTLDevice
    let queue: MTLCommandQueue
    let library: MTLLibrary
    var pso: BlackHolePipelines?
    var offscreenPSO: BlackHolePipelines?
    var hostPSO: BlackHolePipelines?
    var post: PostProcessor?
    var hostFormat: RenderTargetFormat?
    static let sceneSamples = 4

    var lastTime = CACurrentMediaTime()
    var frameTimes: [Double] = []
    var placeholderCubeTex: MTLTexture?
    var placeholder2DTex: MTLTexture?
    /// Stream polyline of the last `frameParams` (world xyz, w = 0…1 along).
    var streamPoints: [SIMD4<Float>] = []
    /// Cached co-rotating stream path; it depends only on the masses, the
    /// separation and the disk edge, not on the orbit phase.
    var streamCache: (key: [Float], path: [SIMD2<Double>])?

    public init(device: MTLDevice) throws {
        self.device = device
        queue = device.makeCommandQueue()!
        library = try ShaderLibrary.make(device: device, folder: "BlackHoleShaders")
        super.init()
    }

    /// Sets `schwarzschildRadius` from `massSolar` and `kmPerSceneUnit`
    /// (remembered for later `system` changes).
    public func syncRadiusToMass(kmPerSceneUnit: Double = 1e6) {
        self.kmPerSceneUnit = kmPerSceneUnit
        schwarzschildRadius = Float(BlackHolePhysics.schwarzschildRadiusKm(massSolar: massSolar) / kmPerSceneUnit)
    }

    public func configure(view: MTKView) throws {
        view.device = device
        view.colorPixelFormat = .bgra8Unorm_srgb
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        view.preferredFramesPerSecond = 120
        view.sampleCount = 1
        view.depthStencilPixelFormat = .invalid
        pso = try BlackHolePipelines(device: device, library: library, color: hdrSceneFormat,
                                     depth: .depth32Float, samples: Self.sceneSamples)
        view.delegate = self
    }

    func postProcessor() throws -> PostProcessor {
        if let post { return post }
        let p = try PostProcessor(device: device)
        post = p
        return p
    }

    func diskNormal() -> SIMD3<Float> {
        let inc = diskInclinationDeg * .pi / 180
        return simd_normalize(SIMD3(0, cos(inc), sin(inc)))
    }

    func projectionAndView(size: CGSize) -> (float4x4, float4x4) {
        let aspect = Float(size.width / max(size.height, 1))
        let Rs = schwarzschildRadius
        let eye = SIMD3<Float>(camera.position) * Rs
        let proj = reversedInfinitePerspective(fovY: 50 * .pi / 180, aspect: aspect, near: 0.02 * Rs)
        let view = lookAt(eye: eye, target: SIMD3(0, 0, 0), up: SIMD3(0, 1, 0))
        return (proj, view)
    }

    /// Disk-plane basis (t, b): t is the reference axis of the companion's
    /// orbit, b points along the motion (b = n × t).
    func diskBasis() -> (n: SIMD3<Float>, t: SIMD3<Float>, b: SIMD3<Float>) {
        let n = diskNormal()
        let ref = abs(n.y) < 0.9 ? SIMD3<Float>(0, 1, 0) : SIMD3<Float>(1, 0, 0)
        let t = simd_normalize(simd_cross(ref, n))
        return (n, t, simd_cross(n, t))
    }

    /// Companion centre in scene units at the current `orbitTime` (Kepler
    /// orbit with the hole at the focus), or nil without a visible companion.
    /// With `cameraMatrices(size:)` a host can label and pick the star (#43).
    public var companionPosition: SIMD3<Double>? {
        guard let c = companion, c.enabled else { return nil }
        return SIMD3<Double>(companionWorldPosition(c))
    }

    /// Companion's apparent radius in scene units (Roche-lobe size when it
    /// fills its lobe), for picking tolerances.
    public var companionRadius: Double? {
        guard let c = companion, c.enabled else { return nil }
        return Double(companionDisplayRadiusRs(c) * schwarzschildRadius)
    }

    func companionDisplayRadiusRs(_ c: BlackHoleCompanion) -> Float {
        let rL = c.rocheLobeRadiusRs(blackHoleMassSolar: massSolar)
        return c.fillsRocheLobe ? max(c.displayRadiusRs, rL * 0.55) : c.displayRadiusRs
    }

    func companionWorldPosition(_ c: BlackHoleCompanion) -> SIMD3<Float> {
        let (_, t, b) = diskBasis()
        let xy = c.planePositionRs(orbitTime: orbitTime)
        return (t * Float(xy.x) + b * Float(xy.y)) * schwarzschildRadius
    }

    /// Mass-transfer stream in world space (#45): the co-rotating ballistic
    /// path, rotated so its x axis points from the hole to the companion's
    /// current position and +y along the orbital motion.
    func streamWorldPoints(_ c: BlackHoleCompanion, companionPos: SIMD3<Float>) -> [SIMD4<Float>] {
        guard c.showMassTransferStream else { return [] }
        let sys = system
        let key: [Float] = [Float(massSolar), Float(c.massSolar), c.separationRs, sys.effectiveDiskOuterRs]
        let path: [SIMD2<Double>]
        if let cache = streamCache, cache.key == key { path = cache.path } else {
            path = sys.streamPath()
            streamCache = (key, path)
        }
        guard path.count > 1 else { return [] }
        let (n, _, _) = diskBasis()
        let d = simd_length(companionPos)
        guard d > 0 else { return [] }
        let x = companionPos / d
        let y = simd_normalize(simd_cross(n, x))
        return path.enumerated().map { i, q in
            let w = (x * Float(q.x) + y * Float(q.y)) * d
            return SIMD4(w, Float(i) / Float(path.count - 1))
        }
    }

    func frameParams(size: CGSize) -> BHParams {
        streamPoints = []
        let (proj, view) = projectionAndView(size: size)
        let vp = proj * view
        var p = BHParams()
        p.invViewProj = vp.inverse
        p.camPos = SIMD3<Float>(camera.position) * schwarzschildRadius
        p.Rs = schwarzschildRadius
        p.diskInnerRs = diskInnerRs
        p.diskOuterRs = system.effectiveDiskOuterRs
        let diskN = diskNormal()
        p.diskNormal = diskN
        p.showDisk = showAccretionDisk ? 1 : 0
        p.exposure = 1
        p.time = time
        p.spin = spin
        p.maxSteps = Int32(quality.maxSteps)
        if let bg = backgroundTexture {
            p.bgMode = bg.textureType == .typeCube ? 1 : 2
            p.bgRotation = float3x3(backgroundFrame)
            p.bgIntensity = backgroundIntensity
        }
        if let c = companion, c.enabled {
            let pos = companionWorldPosition(c)
            p.showCompanion = 1
            p.companionRadiusRs = companionDisplayRadiusRs(c)
            p.companionPos = pos
            p.companionColor = StarColor.rgb(kelvin: c.temperatureK)
            p.companionLuma = c.temperatureK > 20_000 ? 2.8 : (c.temperatureK > 7000 ? 1.6 : 1.1)
            p.companionRoche = c.fillsRocheLobe ? 1 : 0
            p.companionStream = c.showMassTransferStream ? 1 : 0
            let toBH = simd_length(pos) > 1e-6 ? -simd_normalize(pos) : SIMD3<Float>(1, 0, 0)
            p.companionToBH = toBH
            // Disk light on the donor grows as it gets closer (#45).
            if showAccretionDisk {
                let dRs = max(simd_length(pos) / schwarzschildRadius, 1)
                p.companionIrradiation = min(1, 15 / dRs) * (c.fillsRocheLobe ? 1 : 0.4)
            }
            let stream = streamWorldPoints(c, companionPos: pos)
            if stream.count > 1 {
                p.streamCount = Int32(stream.count)
                var lo = SIMD3<Float>(repeating: .infinity), hi = -lo
                for s in stream { let v = SIMD3(s.x, s.y, s.z); lo = simd_min(lo, v); hi = simd_max(hi, v) }
                p.streamCenter = (lo + hi) / 2
                p.streamWidthRs = max(0.25, 0.012 * c.separationRs)
                p.streamBound = simd_length(hi - lo) / 2 + 4 * p.streamWidthRs * schwarzschildRadius
                if showAccretionDisk, let last = stream.last {
                    p.hotSpot = SIMD3(last.x, last.y, last.z)
                    p.hotSpotIntensity = 3.5
                }
            }
            streamPoints = stream
        }
        return p
    }

    /// Companion's orbit angle at the current `orbitTime` (radians).
    func orbitPhase(of c: BlackHoleCompanion) -> Double {
        c.orbitPhaseRadians + orbitTime / max(c.orbitalPeriodSeconds, 1e-6) * 2 * .pi
    }

    /// Puts the companion straight behind the hole as seen from the camera
    /// (plus `offsetRadians` along the orbit), so it is lensed into arcs or an
    /// Einstein ring. Works on eccentric orbits too (it solves for the mean
    /// anomaly at that direction). Does nothing without a companion. The orbit
    /// keeps running from there; set `orbitTimeScale = 0` to hold the alignment.
    public func placeCompanionBehindHole(offsetRadians: Double = 0) {
        guard var c = companion else { return }
        let (nf, tf, bf) = diskBasis()
        let n = SIMD3<Double>(nf), t = SIMD3<Double>(tf), b = SIMD3<Double>(bf)
        let away = -camera.position
        let inPlane = away - n * simd_dot(away, n)
        guard simd_length(inPlane) > 1e-9 else { return }
        let target = atan2(simd_dot(inPlane, b), simd_dot(inPlane, t)) + offsetRadians
        c.orbitPhaseRadians = c.meanAnomaly(atPlaneAngle: target)
            - orbitTime / max(c.orbitalPeriodSeconds, 1e-6) * 2 * .pi
        companion = c
    }

    func encode(cmd: MTLCommandBuffer, pass: MTLRenderPassDescriptor, size: CGSize, pipes: BlackHolePipelines) {
        var params = frameParams(size: size)
        guard let enc = cmd.makeRenderCommandEncoder(descriptor: pass) else { return }
        enc.setRenderPipelineState(pipes.fullscreen)
        enc.setFragmentBytes(&params, length: MemoryLayout<BHParams>.stride, index: 0)
        var pts = streamPoints.isEmpty ? [SIMD4<Float>(0, 0, 0, 0)] : streamPoints
        enc.setFragmentBytes(&pts, length: MemoryLayout<SIMD4<Float>>.stride * pts.count, index: 1)
        // Both slots must be bound; the unused one gets a 1×1 placeholder.
        let bg = backgroundTexture
        enc.setFragmentTexture(bg?.textureType == .typeCube ? bg : placeholderCube(), index: 0)
        enc.setFragmentTexture(bg != nil && bg?.textureType != .typeCube ? bg : placeholder2D(), index: 1)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
    }

    func placeholderCube() -> MTLTexture? {
        if let placeholderCubeTex { return placeholderCubeTex }
        let d = MTLTextureDescriptor.textureCubeDescriptor(pixelFormat: .rgba16Float, size: 1, mipmapped: false)
        d.usage = [.shaderRead]
        placeholderCubeTex = device.makeTexture(descriptor: d)
        return placeholderCubeTex
    }

    func placeholder2D() -> MTLTexture? {
        if let placeholder2DTex { return placeholder2DTex }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: 1, height: 1, mipmapped: false)
        d.usage = [.shaderRead]
        placeholder2DTex = device.makeTexture(descriptor: d)
        return placeholder2DTex
    }

    /// Ray-march target size for an output of `size`: scaled by
    /// `quality.renderScale` (#44). The composite upsamples it bilinearly.
    func sceneSize(for size: CGSize) -> CGSize {
        let s = quality.renderScale
        guard s < 0.999 else { return size }
        return CGSize(width: max((size.width * s).rounded(), 1), height: max((size.height * s).rounded(), 1))
    }

    func encodeHDR(cmd: MTLCommandBuffer, destination: MTLRenderPassDescriptor, format: MTLPixelFormat,
                   depth: MTLPixelFormat = .invalid, samples: Int, size: CGSize, pipes: BlackHolePipelines, tonemap: Bool) throws {
        let post = try postProcessor()
        let inner = sceneSize(for: size)
        let scene = try post.scenePass(size: inner, sampleCount: Self.sceneSamples, depthFormat: .depth32Float)
        // Same aspect at any scale, so the projection is that of the output.
        encode(cmd: cmd, pass: scene, size: inner, pipes: pipes)
        try post.finish(cmd: cmd, destination: destination, destinationFormat: format, destinationDepth: depth,
                        destinationSamples: samples, settings: effectivePresentation, tonemap: tonemap)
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
                       size: view.drawableSize, pipes: pso, tonemap: true)
        cmd.present(drawable)
        cmd.commit()
    }

    /// Moves the clocks on by `dt` wall seconds: disk animation always, the
    /// companion orbit scaled by `orbitTimeScale`.
    public func advance(dt: Double) {
        time += Float(dt)
        orbitTime += dt * orbitTimeScale
    }

    /// The camera `encode` uses (star at the origin).
    public func cameraMatrices(size: CGSize) -> CameraMatrices {
        let (proj, view) = projectionAndView(size: size)
        return CameraMatrices(view: view, projection: proj, position: camera.position * Double(schwarzschildRadius),
                              fovY: 50 * .pi / 180, cameraRelative: false)
    }
}

extension BlackHoleRenderer {
    /// Host mode: pipelines for the app's render target.
    public func prepareHost(format: RenderTargetFormat = .standard) throws {
        hostPSO = try BlackHolePipelines(device: device, library: library, color: hdrSceneFormat,
                                         depth: .depth32Float, samples: Self.sceneSamples)
        hostFormat = format
    }

    public func encode(into commandBuffer: MTLCommandBuffer, pass: MTLRenderPassDescriptor, size: CGSize,
                       options: HostFrameOptions = HostFrameOptions()) throws {
        guard let pipes = hostPSO, let format = hostFormat else { throw HostModeError.notPrepared }
        try encodeHDR(cmd: commandBuffer, destination: pass, format: format.color,
                      depth: pass.depthAttachment.texture == nil ? .invalid : format.depth,
                      samples: format.sampleCount, size: size, pipes: pipes,
                      tonemap: options.output == .planetKitTonemapped)
    }

    /// Offscreen PNG capture (tests, `planet-shots`).
    public func capture(width: Int, height: Int, frames: Int = 1) throws -> (image: CGImage, gpuMs: Double) {
        if offscreenPSO == nil {
            offscreenPSO = try BlackHolePipelines(device: device, library: library, color: hdrSceneFormat,
                                                depth: .depth32Float, samples: Self.sceneSamples)
        }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: width, height: height, mipmapped: false)
        d.usage = [.renderTarget]
        d.storageMode = .shared
        guard let rt = device.makeTexture(descriptor: d) else { throw RenderError.noDevice }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = rt
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        var total = 0.0
        for _ in 0..<max(frames, 1) {
            guard let cmd = queue.makeCommandBuffer() else { break }
            try encodeHDR(cmd: cmd, destination: pass, format: .bgra8Unorm_srgb, samples: 1,
                          size: CGSize(width: width, height: height), pipes: offscreenPSO!, tonemap: true)
            cmd.commit()
            cmd.waitUntilCompleted()
            total += (cmd.gpuEndTime - cmd.gpuStartTime) * 1000
        }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        rt.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        guard let ctx = CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info.rawValue),
              let image = ctx.makeImage() else { throw RenderError.noDevice }
        return (image, total / Double(max(frames, 1)))
    }

    public func capturePNG(to url: URL, width: Int, height: Int) throws {
        let image = try capture(width: width, height: height).image
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw RenderError.noDevice
        }
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
    }
}