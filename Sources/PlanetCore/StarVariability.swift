import Foundation
import simd

/// Intrinsic or eclipsing variability of the system's star (#51). The model
/// gives the star's state at a phase of its cycle; renderers map wall-clock
/// time to phase (one cycle in `displayCycleSeconds`), since real periods
/// span hours to years and would strobe or freeze at the system clock.
public struct StarVariability: Codable, Sendable, Equatable {
    /// New cases may be added in minor releases; switch with `@unknown default`
    /// or show `displayName`.
    public enum Kind: String, Codable, Sendable, CaseIterable {
        /// Classical Cepheid: sawtooth (fast rise, slow decline), radius and T_eff pulsate.
        case cepheid
        /// RR Lyrae: sharper sawtooth, short period, ~1 mag.
        case rrLyrae
        /// Mira: smooth, very large visual amplitude, cool giant.
        case mira
        /// Semi-regular giant (Betelgeuse): main period, slower secondary, irregular.
        case semiRegular
        /// Eclipsing binary (Algol): a companion passes in front once per orbit.
        case eclipsing
    }

    /// Cepheid, RR Lyrae, Mira, semi-regular or eclipsing.
    public var kind: Kind
    /// Period in days (real value; shown in labels and light curves).
    public var periodDays: Double
    /// Peak-to-peak bolometric amplitude in magnitudes (luminosity ratio 10^(0.4·A)).
    public var amplitudeMag: Double
    /// Peak-to-peak temperature swing in kelvin (0 for eclipsing).
    public var temperatureSwingK: Double
    /// Peak-to-peak radius change as a fraction of the mean radius.
    public var radiusSwing: Double
    /// Eclipsing: depth of the primary (deep) and secondary eclipse as flux
    /// fractions, and eclipse duration as a fraction of the period.
    public var primaryDepth: Double
    /// Depth of the secondary eclipse, flux fraction.
    public var secondaryDepth: Double
    /// Eclipse duration, fraction of the period.
    public var eclipseWidth: Double
    /// Seconds of wall clock per cycle in the views (presentation only).
    public var displayCycleSeconds: Double
    /// Eclipsing companion, drawn in both views (0 radius = not drawn):
    /// radius and orbital separation in primary radii, temperature, and
    /// orbital inclination (90° = edge-on to the default view along +z).
    public var companionRadiusRatio: Double = 0
    /// Companion temperature, K.
    public var companionTemperatureK: Double = 0
    /// Orbital separation, primary radii.
    public var separationRadii: Double = 0
    /// Orbital inclination, degrees (90 = edge-on).
    public var inclinationDeg: Double = 90

    /// A variability; see the properties for units.
    public init(kind: Kind, periodDays: Double, amplitudeMag: Double, temperatureSwingK: Double = 0,
                radiusSwing: Double = 0, primaryDepth: Double = 0, secondaryDepth: Double = 0,
                eclipseWidth: Double = 0.06, displayCycleSeconds: Double = 6) {
        self.kind = kind
        self.periodDays = max(periodDays, 1e-3)
        self.amplitudeMag = max(amplitudeMag, 0)
        self.temperatureSwingK = max(temperatureSwingK, 0)
        self.radiusSwing = min(max(radiusSwing, 0), 1)
        self.primaryDepth = min(max(primaryDepth, 0), 0.99)
        self.secondaryDepth = min(max(secondaryDepth, 0), 0.99)
        self.eclipseWidth = min(max(eclipseWidth, 0.005), 0.4)
        self.displayCycleSeconds = max(displayCycleSeconds, 0.5)
    }

    enum CodingKeys: String, CodingKey {
        case kind, periodDays, amplitudeMag, temperatureSwingK, radiusSwing, primaryDepth, secondaryDepth
        case eclipseWidth, displayCycleSeconds
        case companionRadiusRatio, companionTemperatureK, separationRadii, inclinationDeg
    }

    /// Only kind, period and amplitude are required.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func opt(_ k: CodingKeys, _ d: Double) throws -> Double { try c.decodeIfPresent(Double.self, forKey: k) ?? d }
        self.init(kind: try c.decode(Kind.self, forKey: .kind), periodDays: try c.decode(Double.self, forKey: .periodDays),
                  amplitudeMag: try c.decode(Double.self, forKey: .amplitudeMag),
                  temperatureSwingK: try opt(.temperatureSwingK, 0), radiusSwing: try opt(.radiusSwing, 0),
                  primaryDepth: try opt(.primaryDepth, 0), secondaryDepth: try opt(.secondaryDepth, 0),
                  eclipseWidth: try opt(.eclipseWidth, 0.06), displayCycleSeconds: try opt(.displayCycleSeconds, 6))
        companionRadiusRatio = max(try opt(.companionRadiusRatio, 0), 0)
        companionTemperatureK = max(try opt(.companionTemperatureK, 0), 0)
        separationRadii = max(try opt(.separationRadii, 0), 0)
        inclinationDeg = try opt(.inclinationDeg, 90)
    }

    /// State relative to the mean star: luminosity and radius factors and a
    /// temperature offset. `luminosity` is the observed flux factor (eclipses dim it).
    public struct State: Sendable, Equatable {
        /// Observed flux factor, mean = 1.
        public var luminosity: Double
        /// Temperature offset from the mean, K.
        public var temperatureOffsetK: Double
        /// Radius factor, mean = 1.
        public var radius: Double
        /// Eclipsing only: where the companion sits, 0…1 along its orbit (0 = mid primary eclipse).
        public var companionPhase: Double
    }
}

public extension StarVariability {
    /// Pulsation shape 0…1 (1 = maximum light) at `phase` 0…1.
    /// Cepheid / RR Lyrae: rise over the first 25 % / 15 %, then decline.
    func shape(phase x: Double) -> Double {
        let p = x - floor(x)
        switch kind {
        case .cepheid, .rrLyrae:
            let rise = kind == .cepheid ? 0.25 : 0.15
            if p < rise { return 0.5 - 0.5 * cos(.pi * p / rise) }
            let d = (p - rise) / (1 - rise)
            return pow(1 - d, 1.6)
        case .mira:
            return 0.5 + 0.5 * cos(2 * .pi * p)
        case .semiRegular:
            // Main mode plus a slower, smaller secondary and a third ripple.
            let v = 0.6 * cos(2 * .pi * p) + 0.25 * cos(2 * .pi * p * 0.37 + 1.3) + 0.15 * cos(2 * .pi * p * 2.7 + 0.4)
            return 0.5 + 0.5 * v
        case .eclipsing:
            return 1
        }
    }

    /// Eclipse dimming factor (1 = no eclipse) at `phase`.
    func eclipseFactor(phase x: Double) -> Double {
        let p = x - floor(x)
        func dip(_ c: Double, _ depth: Double) -> Double {
            var d = abs(p - c); d = min(d, 1 - d)
            let h = eclipseWidth / 2
            guard d < h else { return 0 }
            // Limb-darkened-ish U shape: flat bottom, curved ingress/egress.
            let u = d / h
            return depth * (1 - pow(u, 4))
        }
        return 1 - dip(0, primaryDepth) - dip(0.5, secondaryDepth)
    }

    /// Brightness, temperature and radius at `phase` (0 to 1) of the cycle.
    func state(phase: Double) -> State {
        let p = phase - floor(phase)
        if kind == .eclipsing {
            return State(luminosity: eclipseFactor(phase: p), temperatureOffsetK: 0, radius: 1, companionPhase: p)
        }
        let s = shape(phase: p)
        // Magnitudes are logarithmic: mean light sits at half the amplitude.
        let lum = pow(10, 0.4 * amplitudeMag * (s - 0.5))
        // Radius lags light by ~a quarter cycle in Cepheids (max radius near
        // mean light on the decline); a cosine lag keeps it simple.
        let rPhase = shape(phase: p - 0.25)
        return State(luminosity: lum, temperatureOffsetK: temperatureSwingK * (s - 0.5),
                     radius: 1 + radiusSwing * (rPhase - 0.5), companionPhase: 0)
    }

    /// Whether a companion is drawn (eclipsing kind with radius and separation set).
    var hasCompanion: Bool {
        kind == .eclipsing && companionRadiusRatio > 0 && separationRadii > companionRadiusRatio + 1
    }

    /// Companion centre relative to the primary, in primary radii, at `phase`.
    /// Circular orbit; at phase 0 (primary eclipse) it sits between the
    /// primary and a viewer on +z, offset in y by a·cos i. Edge-on orbits lie
    /// in the x–z plane, so the system view's ecliptic matches.
    func companionOffset(phase: Double) -> SIMD3<Double>? {
        guard hasCompanion else { return nil }
        let th = 2 * Double.pi * phase, a = separationRadii, i = inclinationDeg * .pi / 180
        return SIMD3(a * sin(th), -a * cos(th) * cos(i), a * cos(th) * sin(i))
    }

    /// Phase at `seconds` of wall clock (one cycle per `displayCycleSeconds`).
    func displayPhase(seconds: Double) -> Double {
        let x = seconds / displayCycleSeconds
        return x - floor(x)
    }

    /// Light curve for host UIs: `samples` relative fluxes over one cycle.
    func lightCurve(samples: Int = 128) -> [Double] {
        (0..<max(samples, 2)).map { state(phase: Double($0) / Double(max(samples, 2))).luminosity }
    }

    /// Direction from the system to the observer the built-in light curve is
    /// defined for (Earth's line of sight, +z in the star's frame).
    static let observerDirection = SIMD3<Double>(0, 0, 1)

    /// Flux (1 = out of eclipse) seen from `viewDirection` (system towards
    /// the viewer, any length) at `phase` (#54). An eclipsing pair with a
    /// companion is computed from the overlap of the two discs (uniform
    /// discs, surface brightness ∝ T⁴, `primaryTemperatureK` for the
    /// primary), so a camera off the orbital plane sees no eclipse. Other
    /// kinds return the light curve. `PlanetSystem.observedStarFlux` fills
    /// in the temperature.
    func observedFlux(phase: Double, viewDirection: SIMD3<Double>, primaryTemperatureK: Double) -> Double {
        let p = phase - floor(phase)
        guard kind == .eclipsing else { return state(phase: p).luminosity }
        guard hasCompanion, let off = companionOffset(phase: p), simd_length(viewDirection) > 0 else {
            return eclipseFactor(phase: p)
        }
        let v = simd_normalize(viewDirection)
        let rc = companionRadiusRatio
        let d = simd_length(off - v * simd_dot(off, v))
        let overlap = Self.discOverlap(1, rc, d)
        // Surface brightness: primary 1, companion (Tc/Tp)⁴.
        let sb = primaryTemperatureK > 0 ? pow(companionTemperatureK / primaryTemperatureK, 4) : 0
        let lp = Double.pi, lc = Double.pi * rc * rc * sb
        // Companion in front hides primary area; behind, it is hidden itself.
        let hidden = simd_dot(off, v) > 0 ? overlap : overlap * sb
        return (lp + lc - hidden) / (lp + lc)
    }

    /// `observedFlux` over one cycle, for a light curve that matches the view.
    func lightCurve(samples: Int = 128, viewDirection: SIMD3<Double>, primaryTemperatureK: Double) -> [Double] {
        let n = max(samples, 2)
        return (0..<n).map { observedFlux(phase: Double($0) / Double(n), viewDirection: viewDirection,
                                          primaryTemperatureK: primaryTemperatureK) }
    }

    /// Area where two discs (radii r1, r2, centres d apart) overlap.
    static func discOverlap(_ r1: Double, _ r2: Double, _ d: Double) -> Double {
        if d >= r1 + r2 { return 0 }
        if d <= abs(r1 - r2) { return Double.pi * pow(min(r1, r2), 2) }
        let a = r1 * r1 * acos(min(max((d * d + r1 * r1 - r2 * r2) / (2 * d * r1), -1), 1))
        let b = r2 * r2 * acos(min(max((d * d + r2 * r2 - r1 * r1) / (2 * d * r2), -1), 1))
        let c = 0.5 * ((-d + r1 + r2) * (d + r1 - r2) * (d - r1 + r2) * (d + r1 + r2)).squareRoot()
        return a + b - c
    }

    // MARK: Presets

    /// δ Cephei: P = 5.366 d, ~0.8 mag V (≈0.5 bolometric), 5500–6800 K, ±~7 % radius.
    static let deltaCephei = StarVariability(kind: .cepheid, periodDays: 5.366, amplitudeMag: 0.5,
                                             temperatureSwingK: 1100, radiusSwing: 0.15)
    /// RR Lyrae: P = 0.567 d, ~1 mag, ~6100–7400 K.
    static let rrLyrae = StarVariability(kind: .rrLyrae, periodDays: 0.567, amplitudeMag: 0.8,
                                         temperatureSwingK: 1200, radiusSwing: 0.1, displayCycleSeconds: 4)
    /// Mira (ο Ceti): P = 332 d, visual swing ~6 mag but ~1 mag bolometric
    /// (most of the visual change is TiO absorption and the cooling shift).
    static let mira = StarVariability(kind: .mira, periodDays: 332, amplitudeMag: 1.0,
                                      temperatureSwingK: 700, radiusSwing: 0.2, displayCycleSeconds: 10)
    /// Betelgeuse: semi-regular, main period ~400 d, ~0.5–1 mag.
    static let betelgeuse = StarVariability(kind: .semiRegular, periodDays: 420, amplitudeMag: 0.6,
                                            temperatureSwingK: 150, radiusSwing: 0.1, displayCycleSeconds: 12)
    /// Algol: P = 2.867 d, primary eclipse to ~32 % light (≈1.3 mag), shallow secondary.
    /// The companion is Algol B (K0IV, 3.48 R☉, ~4500 K) at a = 14 R☉, i = 98.6°
    /// (Baron et al. 2012): larger but much cooler, so the eclipse is partial.
    static let algol: StarVariability = {
        var v = StarVariability(kind: .eclipsing, periodDays: 2.867, amplitudeMag: 1.3,
                                primaryDepth: 0.68, secondaryDepth: 0.05, eclipseWidth: 0.08)
        v.companionRadiusRatio = 3.48 / 2.73
        v.companionTemperatureK = 4500
        v.separationRadii = 14.0 / 2.73
        v.inclinationDeg = 98.6
        return v
    }()
}

public extension PlanetSystem {
    private static func variable(_ name: String, t: Float, r: Double, l: Double, m: Double, cls: String,
                                 _ v: StarVariability) -> PlanetSystem {
        var s = PlanetSystem(name: name, starId: name, starTemperatureK: t, starRadiusSolar: r,
                             starLuminositySolar: l, starMassSolar: m, spectralClass: cls, bodies: [])
        s.variability = v
        return s
    }
    /// δ Cephei (F5Ib–G1Ib), the prototype Cepheid.
    static var deltaCephei: PlanetSystem { variable("δ Cephei", t: 6000, r: 44.5, l: 2000, m: 4.5, cls: "F5Ib", .deltaCephei) }
    /// RR Lyrae (A8–F7), the prototype of its class.
    static var rrLyrae: PlanetSystem { variable("RR Lyrae", t: 6800, r: 5.1, l: 49, m: 0.65, cls: "A8V", .rrLyrae) }
    /// Mira (M7IIIe), the prototype long-period variable.
    static var mira: PlanetSystem { variable("Mira", t: 2900, r: 330, l: 8400, m: 1.2, cls: "M7IIIe", .mira) }
    /// Betelgeuse (M1–2Ia), a semi-regular red supergiant.
    static var betelgeuse: PlanetSystem { variable("Betelgeuse", t: 3600, r: 764, l: 126_000, m: 18, cls: "M1Ia", .betelgeuse) }
    /// Algol A (B8V), eclipsed by its K subgiant companion every 2.87 days.
    static var algol: PlanetSystem { variable("Algol", t: 12_500, r: 2.73, l: 182, m: 3.17, cls: "B8V", .algol) }

    /// Star state now, if variable (`seconds` of wall clock, see `displayPhase`).
    func variableState(seconds: Double) -> StarVariability.State? {
        variability.map { $0.state(phase: $0.displayPhase(seconds: seconds)) }
    }

    /// Star flux seen from `viewDirection` at `seconds` (#54), nil when
    /// steady. Matches what a camera looking along −viewDirection sees.
    func observedStarFlux(seconds: Double, viewDirection: SIMD3<Double>) -> Double? {
        variability.map { $0.observedFlux(phase: $0.displayPhase(seconds: seconds), viewDirection: viewDirection,
                                          primaryTemperatureK: Double(starTemperatureK)) }
    }
}

extension StarVariability.Kind {
    /// English name for labels; covers every case, so hosts need no switch.
    public var displayName: String {
        switch self {
        case .cepheid: "Cepheid"
        case .rrLyrae: "RR Lyrae"
        case .mira: "Mira"
        case .semiRegular: "Semi-regular"
        case .eclipsing: "Eclipsing binary"
        }
    }
}
