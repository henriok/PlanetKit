import Foundation

/// A young star's protoplanetary disk (#114): a flared, dusty gas disk with
/// rings and gaps cut by forming planets, bipolar jets, and the irregular
/// accretion flicker of T Tauri stars. Carried in
/// `PlanetSystem.protoplanetaryDisk`; drawn by `ProtoplanetaryDiskRenderer`.
public struct ProtoplanetaryDisk: Codable, Sendable, Equatable {
    /// A dark gap (or bright ring edge) in the dust.
    public struct Gap: Codable, Sendable, Equatable {
        /// Gap centre, AU.
        public var radiusAU: Double
        /// Gap width, AU.
        public var widthAU: Double
        /// Dust removed in the gap, 0 … 1.
        public var depth: Double
        /// A gap at `radiusAU`, `width` AU wide.
        public init(_ radiusAU: Double, width: Double, depth: Double = 0.85) {
            self.radiusAU = max(radiusAU, 0.01)
            widthAU = max(width, 0.01)
            self.depth = min(max(depth, 0), 1)
        }
    }

    /// Display name.
    public var name: String
    /// Inner dust edge, AU.
    public var innerAU: Double
    /// Outer dust edge, AU.
    public var outerAU: Double
    /// Scale height at 100 AU over radius (H/R, ~0.05–0.15).
    public var aspectRatio: Double
    /// Flaring index: H ∝ R^(1 + flaring) (~0.25 for irradiated disks).
    public var flaring: Double
    /// Gaps carved by unseen planets.
    public var gaps: [Gap]
    /// Disk inclination to the line of sight in degrees (0 = face-on).
    public var inclinationDeg: Double
    /// Rotation of the projected major axis on the sky, degrees.
    public var positionAngleDeg: Double
    /// Dust colour (scattered light), linear RGB.
    public var dustColor: SIMD3<Double>
    /// Bipolar jets along the rotation axis.
    public var jets: Bool
    /// Accretion flicker strength 0 … 1 (T Tauri variability).
    public var flicker: Double
    /// Seed for the dust clumping.
    public var seed: UInt64

    /// A disk; see the properties for units.
    public init(name: String = "Disk", innerAU: Double = 0.1, outerAU: Double = 100, aspectRatio: Double = 0.1,
                flaring: Double = 0.25, gaps: [Gap] = [], inclinationDeg: Double = 45, positionAngleDeg: Double = 0,
                dustColor: SIMD3<Double> = SIMD3(1, 0.72, 0.48), jets: Bool = true, flicker: Double = 0.4,
                seed: UInt64 = 1) {
        self.name = name
        self.innerAU = max(innerAU, 0.01)
        self.outerAU = max(outerAU, self.innerAU * 2)
        self.aspectRatio = min(max(aspectRatio, 0.01), 0.4)
        self.flaring = min(max(flaring, 0), 0.6)
        self.gaps = gaps
        self.inclinationDeg = min(max(inclinationDeg, 0), 90)
        self.positionAngleDeg = positionAngleDeg
        self.dustColor = dustColor
        self.jets = jets
        self.flicker = min(max(flicker, 0), 1)
        self.seed = seed
    }

    /// Scale height H(R) in AU.
    public func scaleHeight(au r: Double) -> Double {
        aspectRatio * 100 * pow(max(r, 1e-3) / 100, 1 + flaring)
    }

    /// Relative dust surface density at `au` (Σ ∝ R⁻¹, tapered at the edges,
    /// times the gaps). 0 outside the disk.
    public func surfaceDensity(au r: Double) -> Double {
        guard r >= innerAU, r <= outerAU * 1.3 else { return 0 }
        var s = pow(innerAU / r, 1) * min(1, (r - innerAU) / max(innerAU, 1e-3) + 0.2)
        if r > outerAU { s *= exp(-pow((r - outerAU) / (0.1 * outerAU), 2)) }
        for g in gaps {
            let x = (r - g.radiusAU) / (g.widthAU / 2)
            s *= 1 - g.depth * exp(-x * x * 2)
        }
        return s
    }

    /// Accretion flicker brightness factor at display `seconds` (≥ 0.6):
    /// several incommensurate ripples, irregular like T Tauri light curves.
    public func flickerFactor(seconds t: Double) -> Double {
        guard flicker > 0 else { return 1 }
        let h = Double(seed % 97)
        let v = 0.5 * sin(t * 0.83 + h) + 0.3 * sin(t * 2.17 + 2 * h) + 0.2 * sin(t * 5.3 + 3 * h)
        return 1 + 0.4 * flicker * v
    }

    enum CodingKeys: String, CodingKey {
        case name, innerAU, outerAU, aspectRatio, flaring, gaps, inclinationDeg, positionAngleDeg, dustColor, jets
        case flicker, seed
    }

    /// Missing keys take the defaults.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ProtoplanetaryDisk()
        func v<T: Decodable>(_ k: CodingKeys, _ f: T) throws -> T { try c.decodeIfPresent(T.self, forKey: k) ?? f }
        self.init(name: try v(.name, d.name), innerAU: try v(.innerAU, d.innerAU), outerAU: try v(.outerAU, d.outerAU),
                  aspectRatio: try v(.aspectRatio, d.aspectRatio), flaring: try v(.flaring, d.flaring),
                  gaps: try v(.gaps, d.gaps), inclinationDeg: try v(.inclinationDeg, d.inclinationDeg),
                  positionAngleDeg: try v(.positionAngleDeg, d.positionAngleDeg), dustColor: try v(.dustColor, d.dustColor),
                  jets: try v(.jets, d.jets), flicker: try v(.flicker, d.flicker), seed: try v(.seed, d.seed))
    }
}

public extension ProtoplanetaryDisk {
    /// HL Tauri (ALMA 2014): many rings, gaps at ~13, 32, 42, 69, 80 AU; i ≈ 47°.
    static let hlTauri = ProtoplanetaryDisk(
        name: "HL Tauri", innerAU: 1, outerAU: 110, aspectRatio: 0.08, flaring: 0.25,
        gaps: [Gap(13, width: 5), Gap(32, width: 6), Gap(42, width: 5, depth: 0.7), Gap(69, width: 6),
               Gap(80, width: 5, depth: 0.7)],
        inclinationDeg: 47, positionAngleDeg: 138, dustColor: SIMD3(1, 0.62, 0.38), jets: true, flicker: 0.5, seed: 14)
    /// TW Hydrae: the nearest, almost face-on, gaps at ~1, 22 and 37 AU.
    static let twHydrae = ProtoplanetaryDisk(
        name: "TW Hydrae", innerAU: 0.5, outerAU: 60, aspectRatio: 0.07, flaring: 0.3,
        gaps: [Gap(1.2, width: 1.2), Gap(22, width: 4), Gap(37, width: 5, depth: 0.6)],
        inclinationDeg: 7, dustColor: SIMD3(1, 0.78, 0.6), jets: false, flicker: 0.3, seed: 7)
    /// A transition disk with one wide gap cleared by a giant planet.
    static let singleGap = ProtoplanetaryDisk(
        name: "Transition disk", innerAU: 0.5, outerAU: 90, aspectRatio: 0.09, flaring: 0.25,
        gaps: [Gap(30, width: 24, depth: 0.95)], inclinationDeg: 35, dustColor: SIMD3(1, 0.7, 0.5),
        jets: true, flicker: 0.4, seed: 3)

    /// Every built-in disk.
    static let allPresets: [ProtoplanetaryDisk] = [.hlTauri, .twHydrae, .singleGap]
}

public extension PlanetSystem {
    /// A young star (T Tauri) with its disk.
    static func youngStar(_ d: ProtoplanetaryDisk, temperatureK: Float = 4000, radiusSolar: Double = 2,
                          luminositySolar: Double = 1, massSolar: Double = 0.8) -> PlanetSystem {
        var s = PlanetSystem(name: d.name, starId: d.name, starTemperatureK: temperatureK, starRadiusSolar: radiusSolar,
                             starLuminositySolar: luminositySolar, starMassSolar: massSolar, spectralClass: "K7Ve",
                             bodies: [])
        s.protoplanetaryDisk = d
        return s
    }

    /// HL Tauri with its ringed disk.
    static var hlTauri: PlanetSystem { youngStar(.hlTauri, temperatureK: 4000, radiusSolar: 7, luminositySolar: 11, massSolar: 1.7) }
    /// TW Hydrae, a nearly face-on disk.
    static var twHydrae: PlanetSystem { youngStar(.twHydrae, temperatureK: 4000, radiusSolar: 1.1, luminositySolar: 0.28, massSolar: 0.8) }
    /// A transition disk with one wide inner gap.
    static var transitionDisk: PlanetSystem { youngStar(.singleGap) }
}
