import Foundation
import simd

/// Companion star of a black-hole binary (Gaia-style detached pair or X-ray binary).
/// Display values are in Schwarzschild radii (Rs) of the hole; physical star
/// sizes are far below a pixel at that scale.
public struct BlackHoleCompanion: Codable, Sendable, Equatable {
    /// Draws the companion; off keeps its values for later.
    public var enabled = true
    /// Companion mass (M☉).
    public var massSolar: Double
    /// Effective temperature (K), for the blackbody colour.
    public var temperatureK: Float
    /// Apparent radius in Rs (display scale).
    public var displayRadiusRs: Float
    /// Semi-major axis of the companion's orbit around the hole, in Rs (display
    /// scale). For a circular orbit this is the separation.
    public var separationRs: Float
    /// Mean anomaly at orbit time 0 (radians). For a circular orbit, the
    /// angle in the disk plane.
    public var orbitPhaseRadians: Double
    /// Orbital period in display seconds.
    public var orbitalPeriodSeconds: Double
    /// Orbital eccentricity, 0 (circle) ≤ e < 1 (#43). Gaia BH3 is 0.73.
    public var eccentricity: Double
    /// Argument of periapsis ω in the disk plane (radians), from the disk's
    /// reference axis in the direction of motion.
    public var argumentOfPeriapsisRadians: Double
    /// Donor fills its Roche lobe (teardrop toward the hole).
    public var fillsRocheLobe: Bool
    /// Gas stream from L1 toward the disk.
    public var showMassTransferStream: Bool

    /// A companion; see the properties for units and defaults.
    public init(massSolar: Double, temperatureK: Float, displayRadiusRs: Float, separationRs: Float,
                orbitPhaseRadians: Double = 0, orbitalPeriodSeconds: Double = 90,
                eccentricity: Double = 0, argumentOfPeriapsisRadians: Double = 0,
                fillsRocheLobe: Bool = false, showMassTransferStream: Bool = false, enabled: Bool = true) {
        self.massSolar = massSolar
        self.temperatureK = temperatureK
        self.displayRadiusRs = displayRadiusRs
        self.separationRs = separationRs
        self.orbitPhaseRadians = orbitPhaseRadians
        self.orbitalPeriodSeconds = orbitalPeriodSeconds
        self.eccentricity = min(max(eccentricity, 0), 0.99)
        self.argumentOfPeriapsisRadians = argumentOfPeriapsisRadians
        self.fillsRocheLobe = fillsRocheLobe
        self.showMassTransferStream = showMassTransferStream
        self.enabled = enabled
    }

    enum CodingKeys: String, CodingKey {
        case enabled, massSolar, temperatureK, displayRadiusRs, separationRs, orbitPhaseRadians
        case orbitalPeriodSeconds, eccentricity, argumentOfPeriapsisRadians, fillsRocheLobe, showMassTransferStream
    }

    /// Only mass, temperature, size and distance are required; the rest
    /// default (circular orbit, 90 s period, detached, visible).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(massSolar: try c.decode(Double.self, forKey: .massSolar),
                  temperatureK: try c.decode(Float.self, forKey: .temperatureK),
                  displayRadiusRs: try c.decode(Float.self, forKey: .displayRadiusRs),
                  separationRs: try c.decode(Float.self, forKey: .separationRs),
                  orbitPhaseRadians: try c.decodeIfPresent(Double.self, forKey: .orbitPhaseRadians) ?? 0,
                  orbitalPeriodSeconds: try c.decodeIfPresent(Double.self, forKey: .orbitalPeriodSeconds) ?? 90,
                  eccentricity: try c.decodeIfPresent(Double.self, forKey: .eccentricity) ?? 0,
                  argumentOfPeriapsisRadians: try c.decodeIfPresent(Double.self, forKey: .argumentOfPeriapsisRadians) ?? 0,
                  fillsRocheLobe: try c.decodeIfPresent(Bool.self, forKey: .fillsRocheLobe) ?? false,
                  showMassTransferStream: try c.decodeIfPresent(Bool.self, forKey: .showMassTransferStream) ?? false,
                  enabled: try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true)
    }

    /// Circular orbits write no eccentricity keys, so their JSON is unchanged.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(massSolar, forKey: .massSolar)
        try c.encode(temperatureK, forKey: .temperatureK)
        try c.encode(displayRadiusRs, forKey: .displayRadiusRs)
        try c.encode(separationRs, forKey: .separationRs)
        try c.encode(orbitPhaseRadians, forKey: .orbitPhaseRadians)
        try c.encode(orbitalPeriodSeconds, forKey: .orbitalPeriodSeconds)
        if eccentricity != 0 {
            try c.encode(eccentricity, forKey: .eccentricity)
            try c.encode(argumentOfPeriapsisRadians, forKey: .argumentOfPeriapsisRadians)
        }
        try c.encode(fillsRocheLobe, forKey: .fillsRocheLobe)
        try c.encode(showMassTransferStream, forKey: .showMassTransferStream)
    }

    /// Position in the orbit plane at `orbitTime` display seconds: (x, y) in
    /// Rs, with the hole at the focus, x along the plane's reference axis and
    /// y in the direction of motion. Solves Kepler's equation.
    public func planePositionRs(orbitTime: Double) -> SIMD2<Double> {
        let m = orbitPhaseRadians + orbitTime / max(orbitalPeriodSeconds, 1e-6) * 2 * .pi
        let e = eccentricity, a = Double(separationRs)
        let E = Orbit.eccentricAnomaly(meanAnomaly: m, eccentricity: e)
        let p = a * (cos(E) - e), q = a * (1 - e * e).squareRoot() * sin(E)
        let w = argumentOfPeriapsisRadians
        return SIMD2(p * cos(w) - q * sin(w), p * sin(w) + q * cos(w))
    }

    /// Mean anomaly that puts the companion at true anomaly direction
    /// `angle` (radians in the orbit plane, from the reference axis), so
    /// a host can place it along a line of sight on an eccentric orbit.
    public func meanAnomaly(atPlaneAngle angle: Double) -> Double {
        let e = eccentricity
        let nu = angle - argumentOfPeriapsisRadians
        let E = 2 * atan2((1 - e).squareRoot() * sin(nu / 2), (1 + e).squareRoot() * cos(nu / 2))
        return E - e * sin(E)
    }

    /// Eggleton (1983) Roche-lobe radius of the companion in units of the
    /// separation a. `massRatio` is M_companion / M_blackHole.
    public static func rocheLobeRadiusRatio(massRatio q: Double) -> Double {
        guard q > 0, q.isFinite else { return 0 }
        let q23 = pow(q, 2.0 / 3.0)
        let q13 = pow(q, 1.0 / 3.0)
        return 0.49 * q23 / (0.6 * q23 + log(1 + q13))
    }

    /// Distance from the accretor to the inner Lagrange point L1 in units of
    /// the separation (Plavec & Kratochvil 1964 fit): 0.5 − 0.227 log₁₀ q,
    /// q = M_donor / M_accretor. Clamped to 0.1…0.9.
    public static func l1DistanceRatio(massRatio q: Double) -> Double {
        guard q > 0, q.isFinite else { return 0.5 }
        return min(max(0.5 - 0.227 * log10(q), 0.1), 0.9)
    }

    /// Circularisation radius of gas from L1 around the accretor, in units of
    /// the separation (Frank, King & Raine): (1 + q)(b₁/a)⁴.
    public static func circularisationRadiusRatio(massRatio q: Double) -> Double {
        (1 + max(q, 0)) * pow(l1DistanceRatio(massRatio: q), 4)
    }

    /// Roche-lobe radius in Rs for a hole of `blackHoleMassSolar`.
    public func rocheLobeRadiusRs(blackHoleMassSolar: Double) -> Float {
        separationRs * Float(Self.rocheLobeRadiusRatio(massRatio: massSolar / blackHoleMassSolar))
    }

    /// Ballistic path of gas leaving L1 (#45), in the co-rotating frame and in
    /// units of the separation: the hole at (0, 0), the donor at (1, 0), +y
    /// along the orbital motion. Integrates the restricted three-body problem
    /// (gravity of both bodies, centrifugal and Coriolis forces; Lubow & Shu
    /// 1975) until the gas reaches `endRadiusRatio` from the hole, so the
    /// stream curves ahead of the hole the way it does in real binaries.
    /// Returns `samples` points from L1 to the impact point.
    public static func ballisticStream(massRatio q: Double, endRadiusRatio: Double,
                                       samples: Int = 24) -> [SIMD2<Double>] {
        let mu = q / (1 + q)                    // donor's share of the mass
        let xcm = mu                            // barycentre on the x axis
        let b1 = l1DistanceRatio(massRatio: q)
        func accel(_ p: SIMD2<Double>, _ v: SIMD2<Double>) -> SIMD2<Double> {
            let r1 = max(simd_length(p), 1e-4)
            let d2 = p - SIMD2(1, 0)
            let r2 = max(simd_length(d2), 1e-4)
            let grav = -(1 - mu) * p / (r1 * r1 * r1) - mu * d2 / (r2 * r2 * r2)
            let centrifugal = SIMD2(p.x - xcm, p.y)
            let coriolis = SIMD2(2 * v.y, -2 * v.x)
            return grav + centrifugal + coriolis
        }
        // Start just inside L1, with the small thermal push toward the hole.
        var p = SIMD2(b1 - 0.01, 0.0), v = SIMD2(-0.05, 0.0)
        var path = [p]
        let dt = 2e-4
        for _ in 0..<200_000 {
            // RK4 on (p, v).
            let k1v = accel(p, v), k1p = v
            let k2v = accel(p + k1p * dt / 2, v + k1v * dt / 2), k2p = v + k1v * dt / 2
            let k3v = accel(p + k2p * dt / 2, v + k2v * dt / 2), k3p = v + k2v * dt / 2
            let k4v = accel(p + k3p * dt, v + k3v * dt), k4p = v + k3v * dt
            p += (k1p + 2 * k2p + 2 * k3p + k4p) * dt / 6
            v += (k1v + 2 * k2v + 2 * k3v + k4v) * dt / 6
            path.append(p)
            if simd_length(p) <= endRadiusRatio { break }
        }
        // Resample evenly along the arc length.
        var cum = [0.0]
        for i in 1..<path.count { cum.append(cum[i - 1] + simd_distance(path[i], path[i - 1])) }
        let total = cum.last ?? 0
        guard total > 0, samples > 1 else { return [path.first ?? .zero] }
        var out: [SIMD2<Double>] = []
        var j = 0
        for k in 0..<samples {
            let s = total * Double(k) / Double(samples - 1)
            while j < cum.count - 2 && cum[j + 1] < s { j += 1 }
            let f = (s - cum[j]) / max(cum[j + 1] - cum[j], 1e-12)
            out.append(path[j] + (path[j + 1] - path[j]) * f)
        }
        return out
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
    /// Draws the accretion disk.
    public var showAccretionDisk: Bool
    /// Disk plane tilt (degrees); 0 = equatorial.
    public var diskInclinationDeg: Float
    /// Disk inner edge in Rs (ISCO is 3 Rs for a non-rotating hole).
    public var diskInnerRs: Float
    /// Outer disk edge, Rs.
    public var diskOuterRs: Float
    /// Visible companion star; nil for an isolated hole.
    public var companion: BlackHoleCompanion?
    /// Exposure offset in EV added to the renderer's presentation exposure
    /// (#44). Bright accreting systems use a negative value so the disk keeps
    /// its colour gradient near ISCO instead of clipping to white.
    public var exposureBiasEV: Float

    /// A black hole system; the defaults are an isolated 10 M☉ hole with a disk.
    public init(massSolar: Double = 10, showAccretionDisk: Bool = true, diskInclinationDeg: Float = 17,
                diskInnerRs: Float = 3, diskOuterRs: Float = 22, companion: BlackHoleCompanion? = nil,
                exposureBiasEV: Float = 0) {
        self.massSolar = massSolar
        self.showAccretionDisk = showAccretionDisk
        self.diskInclinationDeg = diskInclinationDeg
        self.diskInnerRs = diskInnerRs
        self.diskOuterRs = diskOuterRs
        self.companion = companion
        self.exposureBiasEV = exposureBiasEV
    }

    enum CodingKeys: String, CodingKey {
        case massSolar, showAccretionDisk, diskInclinationDeg, diskInnerRs, diskOuterRs, companion, exposureBiasEV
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
        exposureBiasEV = try c.decodeIfPresent(Float.self, forKey: .exposureBiasEV) ?? 0
    }

    /// No exposure key when it is 0, so files without a bias stay unchanged.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(massSolar, forKey: .massSolar)
        try c.encode(showAccretionDisk, forKey: .showAccretionDisk)
        try c.encode(diskInclinationDeg, forKey: .diskInclinationDeg)
        try c.encode(diskInnerRs, forKey: .diskInnerRs)
        try c.encode(diskOuterRs, forKey: .diskOuterRs)
        try c.encodeIfPresent(companion, forKey: .companion)
        if exposureBiasEV != 0 { try c.encode(exposureBiasEV, forKey: .exposureBiasEV) }
    }

    /// A lone ~10 M☉ hole with a disk (the renderer's defaults).
    public static let isolated = BlackHoleSystem()

    /// Tidal truncation radius of the disk in Rs (#45): about 0.9 of the
    /// hole's Roche lobe (Paczyński 1977), or nil without a visible companion.
    public var tidalDiskRadiusRs: Float? {
        guard let c = companion, c.enabled, c.massSolar > 0 else { return nil }
        let ratio = BlackHoleCompanion.rocheLobeRadiusRatio(massRatio: massSolar / c.massSolar)
        return Float(0.9 * ratio) * c.separationRs
    }

    /// Disk outer edge as drawn: `diskOuterRs`, but no larger than the tidal
    /// radius when the companion fills its Roche lobe and feeds the disk, so
    /// the disk never reaches past the hole's lobe (#45).
    public var effectiveDiskOuterRs: Float {
        guard let c = companion, c.enabled, c.fillsRocheLobe, let tidal = tidalDiskRadiusRs else { return diskOuterRs }
        return max(min(diskOuterRs, tidal), diskInnerRs + 1)
    }

    /// Ballistic mass-transfer stream from L1 to the disk edge (#45), in the
    /// co-rotating frame in units of the current separation (see
    /// `BlackHoleCompanion.ballisticStream`). Empty when there is no stream.
    public func streamPath(samples: Int = 24) -> [SIMD2<Double>] {
        guard let c = companion, c.enabled, c.showMassTransferStream, c.separationRs > 0 else { return [] }
        let end = Double(effectiveDiskOuterRs / c.separationRs)
        return BlackHoleCompanion.ballisticStream(massRatio: c.massSolar / massSolar, endRadiusRatio: end, samples: samples)
    }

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
                                      orbitPhaseRadians: 0.4, orbitalPeriodSeconds: 5.6 * 86400 / 80_000),
        exposureBiasEV: -1)

    /// Gaia BH3 (Gaia Collaboration, Panuzzo et al. 2024): ~33 M☉ dormant hole,
    /// ~0.76 M☉ metal-poor giant, 11.6 yr orbit with e = 0.73 (#43).
    public static let gaiaBH3Like = BlackHoleSystem(
        massSolar: 33, showAccretionDisk: false, diskInclinationDeg: 8, diskInnerRs: 3, diskOuterRs: 22,
        companion: BlackHoleCompanion(massSolar: 0.76, temperatureK: 5200, displayRadiusRs: 3, separationRs: 80,
                                      orbitPhaseRadians: 0, orbitalPeriodSeconds: 120,
                                      eccentricity: 0.73, argumentOfPeriapsisRadians: 1.4))

    /// Roche-lobe overflow low-mass X-ray binary (V404 Cyg class): ~6 M☉ hole,
    /// K/M donor filling its Roche lobe, mass-transfer stream into the disk.
    public static let rocheOverflowLike = BlackHoleSystem(
        massSolar: 6, showAccretionDisk: true, diskInclinationDeg: 17, diskInnerRs: 3, diskOuterRs: 14,
        companion: BlackHoleCompanion(massSolar: 0.5, temperatureK: 4500, displayRadiusRs: 1.8, separationRs: 22,
                                      orbitPhaseRadians: 2.0, orbitalPeriodSeconds: 6.5 * 86400 / 60_000,
                                      fillsRocheLobe: true, showMassTransferStream: true))
}
