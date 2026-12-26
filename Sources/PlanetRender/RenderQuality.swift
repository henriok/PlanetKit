import CoreGraphics
import Foundation

/// One quality setting shared by every PlanetKit renderer (#132, #90).
///
/// Each renderer maps the level onto its own costs: ray-march resolution
/// and step count for the volumetric renderers, geometry density and far
/// shading for planets. `.high` is the default and the look the golden
/// images are taken at.
public enum RenderQuality: String, Sendable, CaseIterable, Comparable {
    /// Cheapest: laptops on battery, many views at once, thumbnails in motion.
    case battery
    /// Interactive views where frame rate matters more than fine detail.
    case balanced
    /// The default; full resolution, the reference look.
    case high
    /// More than the default where a renderer can use it (stills, exports).
    case ultra

    public static func < (a: RenderQuality, b: RenderQuality) -> Bool {
        allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)!
    }

    /// Fraction of the output resolution ray marchers run at.
    var renderScale: Double { pick(0.5, 0.75, 1, 1) }

    /// Ray-march target size for an output of `size`; the composite
    /// upsamples it bilinearly before bloom and tone mapping.
    func sceneSize(for size: CGSize) -> CGSize {
        let s = renderScale
        guard s < 0.999 else { return size }
        return CGSize(width: max((size.width * s).rounded(), 1), height: max((size.height * s).rounded(), 1))
    }

    /// One value per level, in ladder order (per-renderer tables).
    func pick<T>(_ battery: T, _ balanced: T, _ high: T, _ ultra: T) -> T {
        switch self {
        case .battery: battery
        case .balanced: balanced
        case .high: high
        case .ultra: ultra
        }
    }
}
