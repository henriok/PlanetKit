import Metal
import MetalKit

/// Render and compute pipeline states.
struct Pipelines {
    let surface: MTLRenderPipelineState
    /// The surface without street-level detail (#100), for patches seen from afar.
    let surfaceFar: MTLRenderPipelineState
    /// `surfaceFar` without per-pixel roads and city lights (`SurfaceDetail.low`).
    let surfaceLow: MTLRenderPipelineState
    let cloud: MTLRenderPipelineState
    let atmosphere: MTLRenderPipelineState
    let ring: MTLRenderPipelineState
    let stars: MTLRenderPipelineState
    let sun: MTLRenderPipelineState
    let guides: MTLRenderPipelineState
    /// Surface view (#4): full-screen sky from inside the atmosphere.
    let sky: MTLRenderPipelineState
    let depthWrite: MTLDepthStencilState
    let depthRead: MTLDepthStencilState
    let noDepth: MTLDepthStencilState
    let sampleHeights: MTLComputePipelineState

    @MainActor
    init(device: MTLDevice, library: MTLLibrary, view: MTKView) throws {
        try self.init(device: device, library: library, colorFormat: view.colorPixelFormat, depthFormat: view.depthStencilPixelFormat, sampleCount: view.sampleCount)
    }

    init(device: MTLDevice, library: MTLLibrary, colorFormat: MTLPixelFormat, depthFormat: MTLPixelFormat, sampleCount: Int) throws {
        func make(_ v: String, _ f: String, blend: Blend, constants: MTLFunctionConstantValues? = nil) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: v)
            d.fragmentFunction = try constants.map { try library.makeFunction(name: f, constantValues: $0) }
                ?? library.makeFunction(name: f)
            d.colorAttachments[0].pixelFormat = colorFormat
            d.depthAttachmentPixelFormat = depthFormat
            d.rasterSampleCount = sampleCount
            let c = d.colorAttachments[0]!
            switch blend {
            case .opaque: break
            case .premultiplied:
                c.isBlendingEnabled = true
                c.sourceRGBBlendFactor = .one
                c.destinationRGBBlendFactor = .oneMinusSourceAlpha
                c.sourceAlphaBlendFactor = .one
                c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            case .additive:
                c.isBlendingEnabled = true
                c.sourceRGBBlendFactor = .one
                c.destinationRGBBlendFactor = .one
                c.sourceAlphaBlendFactor = .zero
                c.destinationAlphaBlendFactor = .one
            }
            return try device.makeRenderPipelineState(descriptor: d)
        }
        // The surface is specialised (#100): street detail on near, off far away.
        func streetDetail(_ on: Bool, low: Bool = false) -> MTLFunctionConstantValues {
            let c = MTLFunctionConstantValues()
            var v = on, l = low
            c.setConstantValue(&v, type: .bool, index: 0)
            c.setConstantValue(&l, type: .bool, index: 1)
            return c
        }
        surface = try make("surfaceVertex", "surfaceFragment", blend: .opaque, constants: streetDetail(true))
        surfaceFar = try make("surfaceVertex", "surfaceFragment", blend: .opaque, constants: streetDetail(false))
        surfaceLow = try make("surfaceVertex", "surfaceFragment", blend: .opaque, constants: streetDetail(false, low: true))
        cloud = try make("cloudPatchVertex", "shellFragment", blend: .premultiplied)
        atmosphere = try make("atmoVertex", "atmoFragment", blend: .additive)
        ring = try make("ringVertex", "ringFragment", blend: .premultiplied)
        stars = try make("starVertex", "starFragment", blend: .additive)
        sun = try make("sunVertex", "sunFragment", blend: .additive)
        guides = try make("guideVertex", "shellFragment", blend: .premultiplied)
        sky = try make("skyVertex", "skyFragment", blend: .premultiplied)

        let dw = MTLDepthStencilDescriptor()
        dw.depthCompareFunction = .greater   // reversed-Z for precision
        dw.isDepthWriteEnabled = true
        depthWrite = device.makeDepthStencilState(descriptor: dw)!
        let dr = MTLDepthStencilDescriptor()
        dr.depthCompareFunction = .greater
        dr.isDepthWriteEnabled = false
        depthRead = device.makeDepthStencilState(descriptor: dr)!
        let nd = MTLDepthStencilDescriptor()
        nd.depthCompareFunction = .always
        noDepth = device.makeDepthStencilState(descriptor: nd)!
        sampleHeights = try device.makeComputePipelineState(function: library.makeFunction(name: "sampleHeights")!)
    }

    enum Blend { case opaque, premultiplied, additive }
}

/// Reversed-Z infinite perspective projection (near maps to 1, infinity to 0).
func reversedInfinitePerspective(fovY: Float, aspect: Float, near: Float) -> simd_float4x4 {
    let y = 1 / tan(fovY * 0.5)
    let x = y / aspect
    return simd_float4x4(columns: (
        SIMD4(x, 0, 0, 0),
        SIMD4(0, y, 0, 0),
        SIMD4(0, 0, 0, -1),
        SIMD4(0, 0, near, 0)))
}

func lookAt(eye: SIMD3<Float>, target: SIMD3<Float>, up: SIMD3<Float>) -> simd_float4x4 {
    let f = simd_normalize(target - eye)
    let s = simd_normalize(simd_cross(f, up))
    let u = simd_cross(s, f)
    return simd_float4x4(columns: (
        SIMD4(s.x, u.x, -f.x, 0),
        SIMD4(s.y, u.y, -f.y, 0),
        SIMD4(s.z, u.z, -f.z, 0),
        SIMD4(-simd_dot(s, eye), -simd_dot(u, eye), simd_dot(f, eye), 1)))
}

func rotation(axis: SIMD3<Float>, angle: Float) -> simd_float4x4 {
    simd_float4x4(simd_quatf(angle: angle, axis: simd_normalize(axis)))
}
