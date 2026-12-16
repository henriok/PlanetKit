import CoreGraphics
import Metal

/// Shared HDR post-processing (#24) for both renderers.
///
/// Flow per frame: the scene is rendered (MSAA) into a linear `rgba16Float`
/// target and resolved; bloom is built from that resolved, already-occluded
/// image (so a planet covering the star also covers its bloom); then one
/// composite pass applies exposure, adds bloom and tone maps (or writes
/// linear HDR for a host) into the destination pass. Nothing commits or presents.
final class PostProcessor {
    let device: MTLDevice
    private let prefilter, down, up: MTLRenderPipelineState
    private var composite: [String: MTLRenderPipelineState] = [:]
    private let library: MTLLibrary

    private(set) var size = CGSize.zero
    private var sampleCount = 0
    private var depthFormat: MTLPixelFormat = .invalid
    private var msaa: MTLTexture?
    private(set) var resolved: MTLTexture?
    private var depth: MTLTexture?
    private var mips: [MTLTexture] = []
    private var black: MTLTexture?

    init(device: MTLDevice) throws {
        self.device = device
        let library = try ShaderLibrary.make(device: device, folder: "PostShaders")
        self.library = library
        func make(_ f: String, additive: Bool) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: "postVertex")
            d.fragmentFunction = library.makeFunction(name: f)
            d.colorAttachments[0].pixelFormat = hdrSceneFormat
            if additive {
                let c = d.colorAttachments[0]!
                c.isBlendingEnabled = true
                c.sourceRGBBlendFactor = .one; c.destinationRGBBlendFactor = .one
                c.sourceAlphaBlendFactor = .zero; c.destinationAlphaBlendFactor = .one
            }
            return try device.makeRenderPipelineState(descriptor: d)
        }
        prefilter = try make("bloomPrefilter", additive: false)
        down = try make("bloomDown", additive: false)
        up = try make("bloomUp", additive: true)
    }

    private func compositePSO(_ format: MTLPixelFormat, depth: MTLPixelFormat, samples: Int) throws -> MTLRenderPipelineState {
        let key = "\(format.rawValue)/\(depth.rawValue)/\(samples)"
        if let p = composite[key] { return p }
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: "postVertex")
        d.fragmentFunction = library.makeFunction(name: "postComposite")
        d.colorAttachments[0].pixelFormat = format
        d.depthAttachmentPixelFormat = depth
        d.rasterSampleCount = samples
        // Premultiplied over what the destination holds: scene alpha is the
        // coverage of opaque/translucent geometry; glows (alpha 0) add on top.
        let c = d.colorAttachments[0]!
        c.isBlendingEnabled = true
        c.sourceRGBBlendFactor = .one; c.destinationRGBBlendFactor = .oneMinusSourceAlpha
        c.sourceAlphaBlendFactor = .one; c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        let p = try device.makeRenderPipelineState(descriptor: d)
        composite[key] = p
        return p
    }

    /// Scene pass into PlanetKit's HDR target (clears colour and reversed-Z depth).
    func scenePass(size: CGSize, sampleCount: Int, depthFormat: MTLPixelFormat) throws -> MTLRenderPassDescriptor {
        try ensureTargets(size: size, sampleCount: sampleCount, depthFormat: depthFormat)
        let pass = MTLRenderPassDescriptor()
        let c = pass.colorAttachments[0]!
        if sampleCount > 1 {
            c.texture = msaa; c.resolveTexture = resolved; c.storeAction = .multisampleResolve
        } else {
            c.texture = resolved; c.storeAction = .store
        }
        c.loadAction = .clear
        // Alpha 0: nothing drawn yet; opaque geometry writes 1 (coverage for the composite).
        c.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare
        pass.depthAttachment.clearDepth = 0
        return pass
    }

    /// Bloom chain plus the final composite into `destination` (the host's
    /// or the view's pass), blended premultiplied over what it holds, so a
    /// host background drawn earlier (with `loadAction = .load`) shows
    /// through where PlanetKit drew nothing opaque.
    func finish(cmd: MTLCommandBuffer, destination: MTLRenderPassDescriptor, destinationFormat: MTLPixelFormat,
                destinationDepth: MTLPixelFormat = .invalid,
                destinationSamples: Int, settings: PresentationSettings, tonemap: Bool) throws {
        guard let resolved else { return }
        let levels = settings.bloomActive ? min(settings.levels(for: size), mips.count) : 0
        var params = GPUPostParams(exposure: settings.exposureScale, threshold: settings.bloomThreshold,
                                   knee: settings.bloomKnee, intensity: levels > 0 ? settings.bloomIntensity : 0,
                                   texel: .zero, tonemap: tonemap ? 1 : 0)
        if levels > 0 {
            func run(_ pso: MTLRenderPipelineState, from src: MTLTexture, to dst: MTLTexture, load: MTLLoadAction) {
                let p = MTLRenderPassDescriptor()
                p.colorAttachments[0].texture = dst
                p.colorAttachments[0].loadAction = load
                p.colorAttachments[0].storeAction = .store
                guard let enc = cmd.makeRenderCommandEncoder(descriptor: p) else { return }
                params.texel = SIMD2(1 / Float(src.width), 1 / Float(src.height))
                enc.setRenderPipelineState(pso)
                enc.setFragmentTexture(src, index: 0)
                enc.setFragmentBytes(&params, length: MemoryLayout<GPUPostParams>.stride, index: 0)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                enc.endEncoding()
            }
            run(prefilter, from: resolved, to: mips[0], load: .dontCare)
            for i in 1..<levels { run(down, from: mips[i - 1], to: mips[i], load: .dontCare) }
            for i in stride(from: levels - 1, to: 0, by: -1) { run(up, from: mips[i], to: mips[i - 1], load: .load) }
        }
        let pso = try compositePSO(destinationFormat, depth: destinationDepth, samples: destinationSamples)
        guard let enc = cmd.makeRenderCommandEncoder(descriptor: destination) else { return }
        params.texel = SIMD2(1 / Float(resolved.width), 1 / Float(resolved.height))
        enc.setRenderPipelineState(pso)
        enc.setFragmentTexture(resolved, index: 0)
        enc.setFragmentTexture(levels > 0 ? mips[0] : blackTexture(), index: 1)
        enc.setFragmentBytes(&params, length: MemoryLayout<GPUPostParams>.stride, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
    }

    private func blackTexture() -> MTLTexture? {
        if let black { return black }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: hdrSceneFormat, width: 1, height: 1, mipmapped: false)
        d.usage = [.shaderRead]
        black = device.makeTexture(descriptor: d)
        var z = [UInt16](repeating: 0, count: 4)
        black?.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &z, bytesPerRow: 8)
        return black
    }

    private func ensureTargets(size: CGSize, sampleCount: Int, depthFormat: MTLPixelFormat) throws {
        guard size != self.size || sampleCount != self.sampleCount || depthFormat != self.depthFormat || resolved == nil else { return }
        let w = max(Int(size.width), 1), h = max(Int(size.height), 1)
        func tex(_ f: MTLPixelFormat, _ w: Int, _ h: Int, ms: Bool, read: Bool) throws -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: w, height: h, mipmapped: false)
            d.usage = read ? [.renderTarget, .shaderRead] : [.renderTarget]
            d.storageMode = .private
            if ms { d.textureType = .type2DMultisample; d.sampleCount = sampleCount }
            guard let t = device.makeTexture(descriptor: d) else { throw RenderError.noDevice }
            return t
        }
        resolved = try tex(hdrSceneFormat, w, h, ms: false, read: true)
        msaa = sampleCount > 1 ? try tex(hdrSceneFormat, w, h, ms: true, read: false) : nil
        depth = try tex(depthFormat, w, h, ms: sampleCount > 1, read: false)
        mips = []
        var mw = w / 2, mh = h / 2
        while mips.count < 8, mw >= 4, mh >= 4 {
            mips.append(try tex(hdrSceneFormat, mw, mh, ms: false, read: true))
            mw /= 2; mh /= 2
        }
        self.size = size; self.sampleCount = sampleCount; self.depthFormat = depthFormat
    }
}
