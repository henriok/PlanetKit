import CoreGraphics
import Foundation
import Metal
import MetalKit
import PlanetCore

/// What every PlanetKit renderer has in common (#131): set-up, clock,
/// quality, presentation, host mode and offscreen capture. A host can drive
/// any of the eight renderers through this protocol; renderer-specific
/// state (camera, the object being drawn) stays on the concrete type.
///
/// Time is in display seconds (`Double`) everywhere. `MTKView` mode advances
/// the clock itself in `draw(in:)`; host mode never does, so call
/// `advance(dt:)` once per frame. Captures are 8-bit sRGB `CGImage`s,
/// tone mapped with `presentation`, at exactly the requested size.
@MainActor
public protocol PlanetKitRenderer: AnyObject, MTKViewDelegate {
    /// Animation clock in display seconds.
    var time: Double { get set }
    /// Cost versus quality (#132). `.high` is the default and the reference look.
    var quality: RenderQuality { get set }
    /// Exposure and bloom. Presentation only; never stored in documents.
    var presentation: PresentationSettings { get set }
    /// Frames per second over the last 60 frames, counted where frames are
    /// made: `draw(in:)` in `MTKView` mode, `encode(into:pass:size:options:)`
    /// in host mode (#153). It is the rate of encoded frames timed by the
    /// wall clock, which matches presented frames while the GPU keeps up.
    /// It is not GPU time. After a pause of more than a second it starts
    /// again from 0.
    var fps: Double { get }

    /// Moves the renderer's clocks on by `dt` wall seconds.
    func advance(dt: Double)
    /// Sets up an `MTKView` and becomes its delegate (`MTKView` mode).
    func configure(view: MTKView) throws
    /// Builds pipelines for the host's render target (host mode).
    func prepareHost(format: RenderTargetFormat) throws
    /// Encodes one frame into the host's command buffer and pass. Does not
    /// present, commit or advance time.
    func encode(into commandBuffer: MTLCommandBuffer, pass: MTLRenderPassDescriptor, size: CGSize,
                options: HostFrameOptions) throws
    /// Renders one frame offscreen.
    func capture(width: Int, height: Int) throws -> CGImage
    /// Renders one frame offscreen and writes it as PNG.
    func capturePNG(to url: URL, width: Int, height: Int) throws
}

extension PlanetKitRenderer {
    /// Default for conformers outside PlanetKit that do not count frames.
    public var fps: Double { 0 }

    /// Host mode with `RenderTargetFormat.standard`.
    public func prepareHost() throws { try prepareHost(format: .standard) }

    /// Encodes one frame with default `HostFrameOptions`.
    public func encode(into commandBuffer: MTLCommandBuffer, pass: MTLRenderPassDescriptor, size: CGSize) throws {
        try encode(into: commandBuffer, pass: pass, size: size, options: HostFrameOptions())
    }

    /// Captures an offscreen frame and writes it as PNG to `url`.
    public func capturePNG(to url: URL, width: Int, height: Int) throws {
        try writePNG(try capture(width: width, height: height), to: url)
    }
}

extension PlanetRenderer: PlanetKitRenderer {}
extension SystemRenderer: PlanetKitRenderer {}
extension StarSurfaceRenderer: PlanetKitRenderer {}
extension BlackHoleRenderer: PlanetKitRenderer {}
extension NeutronStarRenderer: PlanetKitRenderer {}
extension CloseBinaryRenderer: PlanetKitRenderer {}
extension NebulaRenderer: PlanetKitRenderer {}
extension ProtoplanetaryDiskRenderer: PlanetKitRenderer {}
