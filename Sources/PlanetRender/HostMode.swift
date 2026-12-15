import CoreGraphics
import Metal
import simd

/// Render target a host app draws into (host mode). Pipelines are built for
/// exactly this format; the pass the host passes to `encode` must match it.
///
/// Requirements: depth is reversed-Z (clear to 0, `greater` passes). Colour is
/// linear-light blending into an sRGB or float format; PlanetKit draws
/// additively and with premultiplied alpha on top of what the pass holds.
public struct RenderTargetFormat: Hashable, Sendable {
    public var color: MTLPixelFormat
    public var depth: MTLPixelFormat
    public var sampleCount: Int

    public init(color: MTLPixelFormat = .bgra8Unorm_srgb, depth: MTLPixelFormat = .depth32Float, sampleCount: Int = 4) {
        self.color = color; self.depth = depth; self.sampleCount = sampleCount
    }

    public static let standard = RenderTargetFormat()
}

/// Camera of the last encoded (or a hypothetical) frame, so a host can draw
/// its sky with the same camera and project labels or hit tests.
public struct CameraMatrices: Sendable {
    /// World to camera.
    public var view: simd_float4x4
    /// Reversed-Z infinite perspective.
    public var projection: simd_float4x4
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

    public init(drawStars: Bool = false, drawSun: Bool = true, skyTransmittance: Bool = true,
                hostToOrbitFrame: simd_quatd = simd_quatd(ix: 0, iy: 0, iz: 0, r: 1)) {
        self.drawStars = drawStars; self.drawSun = drawSun
        self.skyTransmittance = skyTransmittance; self.hostToOrbitFrame = hostToOrbitFrame
    }
}

enum HostModeError: Error {
    case notPrepared
}
