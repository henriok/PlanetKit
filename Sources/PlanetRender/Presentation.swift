import CoreGraphics
import Metal

/// Presentation controls for the HDR pipeline (#24). These are display
/// choices, not physical star parameters, and are never stored in documents.
public struct PresentationSettings: Sendable, Equatable {
    /// Bloom cost; `RenderQuality` picks it, so hosts rarely set it.
    public enum Quality: String, Sendable, CaseIterable {
        /// No bloom; the scene is still rendered linear HDR and tone mapped once.
        case off
        /// Fewer bloom levels (cheap; distant systems, tests).
        case low
        /// All bloom levels (reference look).
        case high
    }

    /// Exposure in EV stops (0 = PlanetKit's reference exposure).
    public var exposureEV: Float
    /// Adds bloom around bright light.
    public var bloomEnabled: Bool
    /// Bloom added before tone mapping (0...1 typical).
    public var bloomIntensity: Float
    /// Exposed linear brightness where bloom starts.
    public var bloomThreshold: Float
    /// Soft knee around the threshold, as a fraction of it (0...1).
    public var bloomKnee: Float
    /// Spread: fraction of the frame's shorter side the widest level covers (0...1).
    public var bloomRadius: Float
    /// Bloom cost.
    public var quality: Quality

    /// Settings with PlanetKit's reference look as defaults.
    public init(exposureEV: Float = 0, bloomEnabled: Bool = true, bloomIntensity: Float = 0.35,
                bloomThreshold: Float = 1.0, bloomKnee: Float = 0.5, bloomRadius: Float = 0.85, quality: Quality = .high) {
        self.exposureEV = exposureEV; self.bloomEnabled = bloomEnabled; self.bloomIntensity = bloomIntensity
        self.bloomThreshold = bloomThreshold; self.bloomKnee = bloomKnee; self.bloomRadius = bloomRadius
        self.quality = quality
    }

    /// The reference look: 0 EV, bloom on.
    public static let standard = PresentationSettings()
    /// Deterministic, cheap: fixed exposure, no bloom (tests, thumbnails).
    public static let off = PresentationSettings(bloomEnabled: false, quality: .off)

    /// The settings as drawn at a render quality (#132): battery and
    /// balanced build fewer bloom levels.
    func at(_ q: RenderQuality) -> PresentationSettings {
        var p = self
        if q <= .balanced, p.quality == .high { p.quality = .low }
        return p
    }

    var exposureScale: Float { exp2(exposureEV) }
    var bloomActive: Bool { bloomEnabled && quality != .off && bloomIntensity > 0 }
    /// Number of downsample levels for a frame size.
    func levels(for size: CGSize) -> Int {
        let short = Double(min(size.width, size.height))
        guard short >= 16 else { return 0 }
        let max = Int(log2(short / 8))
        let wanted = Int((Double(bloomRadius).clamped(0.05, 1) * Double(max)).rounded(.up))
        return Swift.min(quality == .low ? 4 : 8, Swift.max(1, wanted))
    }
}

/// Who applies tone mapping and bloom in host mode.
public enum HDROutput: Sendable, Equatable {
    /// PlanetKit renders into its own HDR target, adds bloom and tone maps
    /// once into the host's pass (default).
    case planetKitTonemapped
    /// PlanetKit writes linear HDR (scene × exposure, plus bloom if enabled)
    /// into the host's float pass; the host composites and tone maps.
    case linearHDR
}

extension Double {
    func clamped(_ a: Double, _ b: Double) -> Double { Swift.min(b, Swift.max(a, self)) }
}

/// Format the scene is rendered into before post-processing.
let hdrSceneFormat: MTLPixelFormat = .rgba16Float

struct GPUPostParams {
    var exposure: Float
    var threshold: Float
    var knee: Float
    var intensity: Float
    var texel: SIMD2<Float>
    var tonemap: Int32
    var pad: Float = 0
}
