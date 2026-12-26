import Foundation
import PlanetCore

/// The companion configuration now lives in `PlanetCore` (#39) so systems can
/// be saved; this name keeps 0.9.0 code compiling.
public typealias BlackHoleCompanionConfig = BlackHoleCompanion

/// Curated binaries with approximate published parameters (display separation
/// is scaled for framing). Each case maps to a complete `BlackHoleSystem`.
public enum BlackHoleSystemPreset: String, CaseIterable, Sendable {
    /// No companion; ~10 M☉ hole with a disk.
    case isolated
    /// Gaia BH1–like: ~9.6 M☉ hole and a Sun-like star, wide detached, no disk.
    case gaiaBH1Like
    /// Cygnus X-1–like: wind-fed high-mass X-ray binary, bright O star, disk.
    case cygnusX1Like
    /// Roche-lobe overflow low-mass X-ray binary: teardrop donor and gas stream.
    case rocheOverflowLike
    /// Gaia BH3–like: massive dormant hole, very eccentric orbit (e = 0.73).
    case gaiaBH3Like

    /// The complete system this preset stands for; apply it with `BlackHoleRenderer.system`.
    public var system: BlackHoleSystem {
        switch self {
        case .isolated: .isolated
        case .gaiaBH1Like: .gaiaBH1Like
        case .cygnusX1Like: .cygnusX1Like
        case .rocheOverflowLike: .rocheOverflowLike
        case .gaiaBH3Like: .gaiaBH3Like
        }
    }

    /// Sets the whole system on `renderer` (mass and Schwarzschild radius,
    /// disk on/off and geometry, companion), so nothing is left over from the
    /// previous preset. Camera and orbit time are not touched; call
    /// `renderer.reset()` first for a fresh view.
    @MainActor
    public func apply(to renderer: BlackHoleRenderer) {
        renderer.system = system
    }
}
