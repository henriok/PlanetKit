import Metal
import simd

/// Pipeline states for the system view.
struct SystemPipelines {
    let sphere: MTLRenderPipelineState
    let halo: MTLRenderPipelineState
    let ring: MTLRenderPipelineState
    let star: MTLRenderPipelineState
    let orbit: MTLRenderPipelineState
    let belt: MTLRenderPipelineState
    let band: MTLRenderPipelineState
    let comet: MTLRenderPipelineState
    let depthWrite: MTLDepthStencilState
    let depthRead: MTLDepthStencilState

    init(device: MTLDevice, library: MTLLibrary, color: MTLPixelFormat, depth: MTLPixelFormat, samples: Int) throws {
        func make(_ v: String, _ f: String, blend: Pipelines.Blend) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: v)
            d.fragmentFunction = library.makeFunction(name: f)
            d.colorAttachments[0].pixelFormat = color
            d.depthAttachmentPixelFormat = depth
            d.rasterSampleCount = samples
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
        sphere = try make("sysSphereVertex", "sysSphereFragment", blend: .opaque)
        halo = try make("sysSphereVertex", "sysHaloFragment", blend: .additive)
        ring = try make("sysRingVertex", "sysRingFragment", blend: .premultiplied)
        star = try make("sysStarVertex", "sysStarFragment", blend: .premultiplied)
        orbit = try make("sysOrbitVertex", "sysOrbitFragment", blend: .premultiplied)
        belt = try make("sysBeltVertex", "sysBeltFragment", blend: .additive)
        band = try make("sysBandVertex", "sysBandFragment", blend: .additive)
        comet = try make("sysCometVertex", "sysBeltFragment", blend: .additive)
        let dw = MTLDepthStencilDescriptor()
        dw.depthCompareFunction = .greater   // reversed-Z
        dw.isDepthWriteEnabled = true
        depthWrite = device.makeDepthStencilState(descriptor: dw)!
        let dr = MTLDepthStencilDescriptor()
        dr.depthCompareFunction = .greater
        dr.isDepthWriteEnabled = false
        depthRead = device.makeDepthStencilState(descriptor: dr)!
    }
}

extension SystemRenderer {
    /// UV sphere directions (unit radius), `n` rings by `2n` segments.
    static func makeSphere(device: MTLDevice, n: Int) -> (MTLBuffer, MTLBuffer, Int) {
        var v: [Float] = []
        var idx: [UInt32] = []
        let seg = n * 2
        for i in 0...n {
            let lat = Double.pi / 2 - Double(i) / Double(n) * .pi
            for j in 0...seg {
                let lon = Double(j) / Double(seg) * 2 * .pi - .pi
                v += [Float(cos(lat) * cos(lon)), Float(sin(lat)), Float(cos(lat) * sin(lon))]
            }
        }
        let row = UInt32(seg + 1)
        for i in 0..<UInt32(n) {
            for j in 0..<UInt32(seg) {
                let a = i * row + j, b = a + row
                idx += [a, b, a + 1, a + 1, b, b + 1]
            }
        }
        return (device.makeBuffer(bytes: v, length: v.count * 4)!, device.makeBuffer(bytes: idx, length: idx.count * 4)!, idx.count)
    }

    /// Ring annulus: (radial 0…1, angle) pairs.
    static func makeRing(device: MTLDevice) -> (MTLBuffer, MTLBuffer, Int) {
        let radial = 64, around = 128
        var v: [Float] = []
        var idx: [UInt32] = []
        for a in 0...around {
            for r in 0..<radial { v += [Float(r) / Float(radial - 1), Float(a) / Float(around) * 2 * .pi] }
        }
        for a in 0..<around {
            for r in 0..<(radial - 1) {
                let i = UInt32(a * radial + r), j = i + UInt32(radial)
                idx += [i, i + 1, j + 1, i, j + 1, j]
            }
        }
        return (device.makeBuffer(bytes: v, length: v.count * 4)!, device.makeBuffer(bytes: idx, length: idx.count * 4)!, idx.count)
    }
}
