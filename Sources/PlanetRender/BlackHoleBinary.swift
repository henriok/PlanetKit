import Foundation
import simd

/// Optional companion in a black-hole binary (X-ray binary or Gaia-style detached pair).
public struct BlackHoleCompanionConfig: Sendable, Equatable {
    public var enabled = true
    /// Companion mass (M☉).
    public var massSolar: Double
    /// Effective temperature for blackbody colour (`StarColor`).
    public var temperatureK: Float
    /// Apparent radius in BH Schwarzschild radii (display scale; physical R★/Rs is tiny).
    public var displayRadiusRs: Float
    /// Centre-to-centre separation from the black hole, in Rs.
    public var separationRs: Float
    /// Circular-orbit phase at time 0 (radians) in the disk plane.
    public var orbitPhaseRadians: Double
    /// Sidereal orbital period for `advance(dt:)` (seconds, display time).
    public var orbitalPeriodSeconds: Double
    /// Eggleton Roche lobe filled (teardrop toward the hole).
    public var fillsRocheLobe: Bool
    /// Stream from L1 toward the disk (RLOF systems).
    public var showMassTransferStream: Bool

    public init(massSolar: Double, temperatureK: Float, displayRadiusRs: Float, separationRs: Float,
                orbitPhaseRadians: Double = 0, orbitalPeriodSeconds: Double = 90,
                fillsRocheLobe: Bool = false, showMassTransferStream: Bool = false) {
        self.massSolar = massSolar
        self.temperatureK = temperatureK
        self.displayRadiusRs = displayRadiusRs
        self.separationRs = separationRs
        self.orbitPhaseRadians = orbitPhaseRadians
        self.orbitalPeriodSeconds = orbitalPeriodSeconds
        self.fillsRocheLobe = fillsRocheLobe
        self.showMassTransferStream = showMassTransferStream
    }

    /// Eggleton (1983) Roche-lobe radius of the **companion** in units of separation *a*.
    /// `massRatio` is M_companion / M_blackHole.
    public static func rocheLobeRadiusRatio(massRatio q: Double) -> Double {
        guard q > 0, q.isFinite else { return 0 }
        let q23 = pow(q, 2.0 / 3.0)
        let q13 = pow(q, 1.0 / 3.0)
        return 0.49 * q23 / (0.6 * q23 + log(1 + q13))
    }

    /// Roche-lobe radius for this config (scene units, same scale as `separationRs * Rs`).
    public func rocheLobeRadiusRs(blackHoleMassSolar: Double) -> Float {
        let q = massSolar / blackHoleMassSolar
        return separationRs * Float(Self.rocheLobeRadiusRatio(massRatio: q))
    }
}

/// Curated binaries: approximate published parameters (display separation is scaled for framing).
public enum BlackHoleSystemPreset: Sendable {
    /// No companion; disk optional.
    case isolated
    /// Gaia BH1–like: ~9.6 M☉ + Sun-like star, wide detached, no disk.
    case gaiaBH1Like
    /// Cygnus X-1–like: wind-fed HMXB, bright O star, modest disk.
    case cygnusX1Like
    /// Roche-lobe overflow LMXB: teardrop companion and mass-transfer stream.
    case rocheOverflowLike

    /// Applies masses, disk and companion fields on `renderer` (`showAccretionDisk` unchanged if caller set it).
    @MainActor
    public func apply(to renderer: BlackHoleRenderer) {
        switch self {
        case .isolated:
            renderer.companion = nil
        case .gaiaBH1Like:
            // Gaia BH1: ~9.62 M☉ BH, ~0.93 M☉ G dwarf, ~186 d — no accretion disk in quiescence.
            renderer.massSolar = 9.6
            renderer.showAccretionDisk = false
            renderer.diskInclinationDeg = 8
            renderer.companion = BlackHoleCompanionConfig(
                massSolar: 0.93, temperatureK: 5780, displayRadiusRs: 2.2, separationRs: 120,
                orbitPhaseRadians: 1.1, orbitalPeriodSeconds: 186 * 86400 / 50_000,
                fillsRocheLobe: false, showMassTransferStream: false)
        case .cygnusX1Like:
            // Cyg X-1: ~21 M☉, O9.7Ia ~21 M☉, ~5.6 d; wind-fed disk.
            renderer.massSolar = 21
            renderer.showAccretionDisk = true
            renderer.diskInnerRs = 3
            renderer.diskOuterRs = 18
            renderer.diskInclinationDeg = 22
            renderer.companion = BlackHoleCompanionConfig(
                massSolar: 40, temperatureK: 31_000, displayRadiusRs: 4.5, separationRs: 42,
                orbitPhaseRadians: 0.4, orbitalPeriodSeconds: 5.6 * 86400 / 80_000,
                fillsRocheLobe: false, showMassTransferStream: false)
        case .rocheOverflowLike:
            // Generic LMXB RLOF (V404 Cyg–class): ~6 M☉ BH, K/M donor fills Roche lobe.
            renderer.massSolar = 6
            renderer.showAccretionDisk = true
            renderer.diskOuterRs = 14
            renderer.companion = BlackHoleCompanionConfig(
                massSolar: 0.5, temperatureK: 4500, displayRadiusRs: 1.8, separationRs: 22,
                orbitPhaseRadians: 2.0, orbitalPeriodSeconds: 6.5 * 86400 / 60_000,
                fillsRocheLobe: true, showMassTransferStream: true)
        }
    }
}