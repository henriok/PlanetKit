import Foundation

/// Companion star of a black-hole binary (Gaia-style detached pair or X-ray binary).
/// Display values are in Schwarzschild radii (Rs) of the hole; physical star
/// sizes are far below a pixel at that scale.
public struct BlackHoleCompanion: Codable, Sendable, Equatable {
    public var enabled = true
    /// Companion mass (M☉).
    public var massSolar: Double
    /// Effective temperature (K), for the blackbody colour.
    public var temperatureK: Float
    /// Apparent radius in Rs (display scale).
    public var displayRadiusRs: Float
    /// Centre-to-centre separation from the hole, in Rs.
    public var separationRs: Float
    /// Circular-orbit phase at orbit time 0 (radians), in the disk plane.
    public var orbitPhaseRadians: Double
    /// Orbital period in display seconds.
    public var orbitalPeriodSeconds: Double
    /// Donor fills its Roche lobe (teardrop toward the hole).
    public var fillsRocheLobe: Bool
    /// Gas stream from L1 toward the disk.
    public var showMassTransferStream: Bool

    public init(massSolar: Double, temperatureK: Float, displayRadiusRs: Float, separationRs: Float,
                orbitPhaseRadians: Double = 0, orbitalPeriodSeconds: Double = 90,
                fillsRocheLobe: Bool = false, showMassTransferStream: Bool = false, enabled: Bool = true) {
        self.massSolar = massSolar
        self.temperatureK = temperatureK
        self.displayRadiusRs = displayRadiusRs
        self.separationRs = separationRs
        self.orbitPhaseRadians = orbitPhaseRadians
        self.orbitalPeriodSeconds = orbitalPeriodSeconds
        self.fillsRocheLobe = fillsRocheLobe
        self.showMassTransferStream = showMassTransferStream
        self.enabled = enabled
    }

    /// Eggleton (1983) Roche-lobe radius of the companion in units of the
    /// separation a. `massRatio` is M_companion / M_blackHole.
    public static func rocheLobeRadiusRatio(massRatio q: Double) -> Double {
        guard q > 0, q.isFinite else { return 0 }
        let q23 = pow(q, 2.0 / 3.0)
        let q13 = pow(q, 1.0 / 3.0)
        return 0.49 * q23 / (0.6 * q23 + log(1 + q13))
    }

    /// Roche-lobe radius in Rs for a hole of `blackHoleMassSolar`.
    public func rocheLobeRadiusRs(blackHoleMassSolar: Double) -> Float {
        separationRs * Float(Self.rocheLobeRadiusRatio(massRatio: massSolar / blackHoleMassSolar))
    }
}

/// Everything that describes a black-hole system for display: the hole, its
/// accretion disk and an optional companion. Serialisable, so `.planetsystem`
/// files can carry it (`PlanetSystem.blackHole`), and complete, so applying one
/// leaves nothing over from a previous system. Camera and orbit time are view
/// state and not part of it.
public struct BlackHoleSystem: Codable, Sendable, Equatable {
    /// Black hole mass (M☉); sets the Schwarzschild radius.
    public var massSolar: Double
    public var showAccretionDisk: Bool
    /// Disk plane tilt (degrees); 0 = equatorial.
    public var diskInclinationDeg: Float
    /// Disk inner edge in Rs (ISCO is 3 Rs for a non-rotating hole).
    public var diskInnerRs: Float
    public var diskOuterRs: Float
    public var companion: BlackHoleCompanion?

    public init(massSolar: Double = 10, showAccretionDisk: Bool = true, diskInclinationDeg: Float = 17,
                diskInnerRs: Float = 3, diskOuterRs: Float = 22, companion: BlackHoleCompanion? = nil) {
        self.massSolar = massSolar
        self.showAccretionDisk = showAccretionDisk
        self.diskInclinationDeg = diskInclinationDeg
        self.diskInnerRs = diskInnerRs
        self.diskOuterRs = diskOuterRs
        self.companion = companion
    }

    /// Missing keys take the defaults above, so files stay readable when
    /// fields are added later.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = BlackHoleSystem()
        massSolar = try c.decodeIfPresent(Double.self, forKey: .massSolar) ?? d.massSolar
        showAccretionDisk = try c.decodeIfPresent(Bool.self, forKey: .showAccretionDisk) ?? d.showAccretionDisk
        diskInclinationDeg = try c.decodeIfPresent(Float.self, forKey: .diskInclinationDeg) ?? d.diskInclinationDeg
        diskInnerRs = try c.decodeIfPresent(Float.self, forKey: .diskInnerRs) ?? d.diskInnerRs
        diskOuterRs = try c.decodeIfPresent(Float.self, forKey: .diskOuterRs) ?? d.diskOuterRs
        companion = try c.decodeIfPresent(BlackHoleCompanion.self, forKey: .companion)
    }

    /// A lone ~10 M☉ hole with a disk (the renderer's defaults).
    public static let isolated = BlackHoleSystem()

    /// Gaia BH1: ~9.62 M☉ hole, ~0.93 M☉ G dwarf, 186 d orbit; quiescent, so no disk.
    public static let gaiaBH1Like = BlackHoleSystem(
        massSolar: 9.6, showAccretionDisk: false, diskInclinationDeg: 8, diskInnerRs: 3, diskOuterRs: 22,
        companion: BlackHoleCompanion(massSolar: 0.93, temperatureK: 5780, displayRadiusRs: 2.2, separationRs: 120,
                                      orbitPhaseRadians: 1.1, orbitalPeriodSeconds: 186 * 86400 / 50_000))

    /// Cygnus X-1 (Miller-Jones et al. 2021): ~21 M☉ hole, ~41 M☉ O9.7Iab
    /// supergiant, 5.6 d orbit; wind-fed disk.
    public static let cygnusX1Like = BlackHoleSystem(
        massSolar: 21, showAccretionDisk: true, diskInclinationDeg: 22, diskInnerRs: 3, diskOuterRs: 18,
        companion: BlackHoleCompanion(massSolar: 41, temperatureK: 31_000, displayRadiusRs: 4.5, separationRs: 42,
                                      orbitPhaseRadians: 0.4, orbitalPeriodSeconds: 5.6 * 86400 / 80_000))

    /// Roche-lobe overflow low-mass X-ray binary (V404 Cyg class): ~6 M☉ hole,
    /// K/M donor filling its Roche lobe, mass-transfer stream into the disk.
    public static let rocheOverflowLike = BlackHoleSystem(
        massSolar: 6, showAccretionDisk: true, diskInclinationDeg: 17, diskInnerRs: 3, diskOuterRs: 14,
        companion: BlackHoleCompanion(massSolar: 0.5, temperatureK: 4500, displayRadiusRs: 1.8, separationRs: 22,
                                      orbitPhaseRadians: 2.0, orbitalPeriodSeconds: 6.5 * 86400 / 60_000,
                                      fillsRocheLobe: true, showMassTransferStream: true))
}
