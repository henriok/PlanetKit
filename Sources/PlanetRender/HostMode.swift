import CoreGraphics
import Metal
import simd

/// Render target a host app draws into (host mode). Pipelines are built for
/// exactly this format; the pass the host passes to `encode` must match it.
///
/// Requirements: the pass's colour (and optional depth) attachments match
/// this format. PlanetKit renders its scene into its own HDR target with its
/// own reversed-Z depth (#24) and writes one full-screen composite into the
/// host's pass, blended premultiplied over what it holds. Use a float colour
/// format (e.g. `.rgba16Float`) with `HDROutput.linearHDR`.
public struct RenderTargetFormat: Hashable, Sendable {
    /// Colour format of the host's pass.
    public var color: MTLPixelFormat
    /// Depth format of the host's pass, or `.invalid` for none.
    public var depth: MTLPixelFormat
    /// MSAA sample count of the host's pass.
    public var sampleCount: Int

    /// A target description; the defaults match `standard`.
    public init(color: MTLPixelFormat = .bgra8Unorm_srgb, depth: MTLPixelFormat = .depth32Float, sampleCount: Int = 4) {
        self.color = color; self.depth = depth; self.sampleCount = sampleCount
    }

    /// sRGB colour, 32-bit depth, 4× MSAA: what `MTKView` mode uses.
    public static let standard = RenderTargetFormat()
}

/// Camera of the last encoded (or a hypothetical) frame, so a host can draw
/// its sky with the same camera and project labels or hit tests.
public struct CameraMatrices: Sendable {
    /// World to camera.
    public var view: simd_float4x4
    /// Reversed-Z infinite perspective.
    public var projection: simd_float4x4
    /// `projection * view`, world to clip space.
    public var viewProjection: simd_float4x4 { projection * view }
    /// Camera position in world units of the renderer (planet radii or system units).
    public var position: SIMD3<Double>
    /// Vertical field of view in radians.
    public var fovY: Double
    /// Whether `view` treats the camera as the origin (camera-relative rendering):
    /// world points must be offset by `-position` before `view` is applied.
    public var cameraRelative: Bool

    /// Projects a world point to view pixels (origin top left), or nil behind the camera.
    public func project(_ world: SIMD3<Double>, viewSize: CGSize) -> CGPoint? {
        let p = cameraRelative ? world - position : world
        let c = viewProjection * SIMD4<Float>(SIMD3<Float>(p), 1)
        guard c.w > 0 else { return nil }
        return CGPoint(x: (Double(c.x / c.w) * 0.5 + 0.5) * viewSize.width,
                       y: (0.5 - Double(c.y / c.w) * 0.5) * viewSize.height)
    }

    /// Camera-space ray direction through a view pixel, in world space.
    public func rayDirection(at point: CGPoint, viewSize: CGSize) -> SIMD3<Double> {
        let ndc = SIMD2<Float>(Float(point.x / viewSize.width * 2 - 1), Float(1 - point.y / viewSize.height * 2))
        let inv = viewProjection.inverse
        let far = inv * SIMD4<Float>(ndc.x, ndc.y, 0.5, 1)
        let near = inv * SIMD4<Float>(ndc.x, ndc.y, 1, 1)
        let d = SIMD3<Float>(far.x, far.y, far.z) / far.w - SIMD3<Float>(near.x, near.y, near.z) / near.w
        return simd_normalize(SIMD3<Double>(d))
    }
}

/// Things the host decides when drawing a PlanetKit frame into its own pass.
public struct HostFrameOptions: Sendable {
    /// Draw PlanetKit's own star field (off when the host draws the sky).
    public var drawStars: Bool
    /// Draw the star disc / billboard.
    public var drawSun: Bool
    /// Surface view: the sky pass dims what the host drew before `encode`
    /// (stars, Milky Way, moons) by the air's transmittance, then adds the
    /// sky light. Off: the sky is only added.
    public var skyTransmittance: Bool
    /// Host frame (e.g. ICRS) → PlanetKit's orbit/world frame, for
    /// `PlanetRenderer.skyState(hostToOrbitFrame:)`. Identity by default.
    public var hostToOrbitFrame: simd_quatd
    /// Who tone maps (#24). Default: PlanetKit (bloom + ACES once, into the
    /// host's pass). `.linearHDR`: linear radiance × exposure (+ bloom) for a
    /// float target; the host composites and tone maps exactly once.
    public var output: HDROutput

    /// Options for one host frame; the defaults suit a host that draws its own sky.
    public init(drawStars: Bool = false, drawSun: Bool = true, skyTransmittance: Bool = true,
                hostToOrbitFrame: simd_quatd = simd_quatd(ix: 0, iy: 0, iz: 0, r: 1),
                output: HDROutput = .planetKitTonemapped) {
        self.drawStars = drawStars; self.drawSun = drawSun
        self.skyTransmittance = skyTransmittance; self.hostToOrbitFrame = hostToOrbitFrame
        self.output = output
    }
}

enum HostModeError: Error {
    case notPrepared
}
