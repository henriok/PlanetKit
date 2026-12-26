import CoreGraphics
import Foundation
import Metal
import PlanetCore
@_spi(Diagnostics) @testable import PlanetRender
import Testing
import simd

/// Host mode (#1): the host clears its own background, PlanetKit draws on top
/// with `loadAction = .load`, and everything goes in one command buffer.
@MainActor struct HostModeTests {
    struct Target {
        let pass: MTLRenderPassDescriptor
        let resolve: MTLTexture
    }

    /// 4× MSAA target whose colour is first cleared to `background` by a host pass.
    func hostFrame(device: MTLDevice, cmd: MTLCommandBuffer, w: Int, h: Int,
                   background: MTLClearColor) throws -> Target {
        func tex(_ f: MTLPixelFormat, ms: Bool, shared: Bool) -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: w, height: h, mipmapped: false)
            d.usage = [.renderTarget]
            d.storageMode = shared ? .shared : .private
            if ms { d.textureType = .type2DMultisample; d.sampleCount = 4 }
            return device.makeTexture(descriptor: d)!
        }
        let ct = tex(.bgra8Unorm_srgb, ms: true, shared: false)
        let rt = tex(.bgra8Unorm_srgb, ms: false, shared: true)
        let dt = tex(.depth32Float, ms: true, shared: false)
        // Host pass: its own "sky" (here a flat colour).
        let bg = MTLRenderPassDescriptor()
        bg.colorAttachments[0].texture = ct
        bg.colorAttachments[0].loadAction = .clear
        bg.colorAttachments[0].clearColor = background
        bg.colorAttachments[0].storeAction = .store
        cmd.makeRenderCommandEncoder(descriptor: bg)!.endEncoding()
        // PlanetKit pass: keeps the background, resolves at the end.
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = ct
        pass.colorAttachments[0].resolveTexture = rt
        pass.colorAttachments[0].loadAction = .load
        pass.colorAttachments[0].storeAction = .multisampleResolve
        pass.depthAttachment.texture = dt
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare
        return Target(pass: pass, resolve: rt)
    }

    /// BGRA pixel at (x, y).
    func pixel(_ t: MTLTexture, _ x: Int, _ y: Int) -> SIMD4<UInt8> {
        var px = [UInt8](repeating: 0, count: 4)
        t.getBytes(&px, bytesPerRow: 4, from: MTLRegionMake2D(x, y, 1, 1), mipmapLevel: 0)
        return SIMD4(px[0], px[1], px[2], px[3])
    }

    @Test func planetDrawsOverHostBackground() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let r = try PlanetRenderer(device: device, spec: Catalogue.entry(named: "Moon")!.spec(), globalFieldResolution: 64)
        #expect(throws: (any Error).self) {
            try r.encode(into: device.makeCommandQueue()!.makeCommandBuffer()!, pass: MTLRenderPassDescriptor(),
                         size: CGSize(width: 8, height: 8))
        }
        try r.prepareHost()
        let w = 320, h = 200
        let queue = device.makeCommandQueue()!
        var target: Target!
        // A few frames so the patch cache fills.
        for _ in 0..<12 {
            let cmd = queue.makeCommandBuffer()!
            target = try hostFrame(device: device, cmd: cmd, w: w, h: h, background: .init(red: 1, green: 0, blue: 0, alpha: 1))
            try r.encode(into: cmd, pass: target.pass, size: CGSize(width: w, height: h))
            cmd.commit(); cmd.waitUntilCompleted()
            #expect(cmd.status == .completed)
        }
        // Corner: host background survives (PlanetKit's stars are off by default).
        let corner = pixel(target.resolve, 2, 2)
        #expect(corner.z > 240 && corner.x < 10 && corner.y < 10, "corner \(corner)")
        // Centre: the planet covers it, so it is not the pure host red.
        let centre = pixel(target.resolve, w / 2, h / 2)
        #expect(!(centre.z > 240 && centre.x < 10 && centre.y < 10), "centre \(centre)")
    }

    @Test func planetCameraProjectsTheCentre() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let r = try PlanetRenderer(device: device, spec: Catalogue.entry(named: "Moon")!.spec(), globalFieldResolution: 64)
        let size = CGSize(width: 1000, height: 600)
        let m = r.cameraMatrices(size: size)
        #expect(m.cameraRelative)
        #expect(abs(simd_length(m.position) - simd_length(r.camera.position)) < 1e-9)
        // Default orbit view looks at the planet centre.
        let pt = try #require(m.project(.zero, viewSize: size))
        #expect(abs(pt.x - 500) < 1 && abs(pt.y - 300) < 1)
        let ray = m.rayDirection(at: CGPoint(x: 500, y: 300), viewSize: size)
        #expect(simd_dot(ray, simd_normalize(-m.position)) > 0.999)
    }

    @Test func otherFormatsBuild() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let f = RenderTargetFormat(color: .rgba16Float, depth: .depth32Float, sampleCount: 1)
        let r = try PlanetRenderer(device: device, spec: Catalogue.entry(named: "Moon")!.spec(), globalFieldResolution: 64)
        try r.prepareHost(format: f)
        #expect(r.hostFormat == f)
        let s = try SystemRenderer(device: device, system: .sol, mapWidth: 64)
        try s.prepareHost(format: f)
        #expect(s.hostFormat == f)
    }

    @Test func advanceIsHostDriven() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let r = try PlanetRenderer(device: device, spec: Catalogue.entry(named: "Moon")!.spec(), globalFieldResolution: 64)
        let t0 = r.time
        r.advance(dt: 0)
        #expect(r.time == t0)
        r.advance(dt: 2.5)
        #expect(abs(r.time - t0 - 2.5) < 1e-12)

        let s = try SystemRenderer(device: device, system: .sol, mapWidth: 64)
        s.yearsPerSecond = 1
        let y0 = s.years
        s.advance(dt: 0.5)
        #expect(abs(s.years - y0 - 0.5) < 1e-12)
    }

    @Test func systemDrawsOverHostBackgroundAndMatchesHitTest() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let s = try SystemRenderer(device: device, system: .sol, mapWidth: 64)
        try s.prepareHost()
        let w = 320, h = 200
        let cmd = device.makeCommandQueue()!.makeCommandBuffer()!
        let target = try hostFrame(device: device, cmd: cmd, w: w, h: h, background: .init(red: 0, green: 0, blue: 1, alpha: 1))
        try s.encode(into: cmd, pass: target.pass, size: CGSize(width: w, height: h))
        cmd.commit(); cmd.waitUntilCompleted()
        #expect(cmd.status == .completed)
        let corner = pixel(target.resolve, 2, 2)
        #expect(corner.x > 240 && corner.z < 10, "corner \(corner)")
        // The star sits at the origin: projected there and bright on screen.
        let size = CGSize(width: w, height: h)
        let m = s.cameraMatrices(size: size)
        #expect(!m.cameraRelative)
        let star = try #require(m.project(.zero, viewSize: size))
        let px = pixel(target.resolve, Int(star.x), Int(star.y))
        #expect(px.z > 200 && px.y > 150, "star \(px)")
        // Hit test and public camera agree on Earth.
        let earth = s.system.bodies.firstIndex { $0.spec.name == "Earth" }!
        let big = CGSize(width: 1280, height: 800)
        let earthPos = try #require(s.position(ofBody: earth))
        let pt = try #require(s.cameraMatrices(size: big).project(earthPos, viewSize: big))
        #expect(s.body(at: pt, viewSize: big) == earth)
        // Sun direction for the planet view points from Earth to the star.
        let d = s.sunDirection(forBody: earth)
        #expect(simd_dot(d, simd_normalize(-s.position(ofBody: earth)!)) > 0.9999)
    }
}
