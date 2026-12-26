import Foundation

/// Kind of neutron star (#75), which sets the look: spin, beams and flares.
/// New cases may be added in minor releases; switch with `@unknown default`
/// or show `displayName`.
public enum NeutronStarKind: String, Codable, Sendable, CaseIterable {
    /// Rotation-powered radio pulsar (Vela, Crab): two beams sweeping.
    case pulsar
    /// Magnetar (SGR 1806−20): slow spin, huge field, glowing magnetosphere
    /// and occasional giant flares.
    case magnetar
    /// Millisecond pulsar, spun up by accretion from a companion.
    case millisecond
}

/// A neutron star or pulsar for display (#75). Serialisable, so
/// `.planetsystem` files carry it (`PlanetSystem.neutronStar`), and complete,
/// so applying one leaves nothing over from a previous system. Camera and
/// time are view state and not part of it.
public struct NeutronStarSystem: Codable, Sendable, Equatable {
    /// Pulsar, magnetar or millisecond pulsar.
    public var kind: NeutronStarKind
    /// Mass in M☉ (typically 1.2–2.1); with the radius it sets the light bending.
    public var massSolar: Double
    /// Radius in km (about 10–13).
    public var radiusKm: Double
    /// Real spin period in seconds (Vela 0.089 s, a magnetar ~7.5 s).
    public var spinPeriodSeconds: Double
    /// Angle between the magnetic and spin axes in degrees.
    public var magneticTiltDeg: Float
    /// Angle between the spin axis and the line of sight in degrees; the
    /// beams sweep over the viewer when it is close to the tilt.
    public var viewAngleDeg: Float
    /// Surface temperature in K (10⁵–10⁶ K for young stars).
    public var surfaceTemperatureK: Double
    /// Half-opening angle of each beam in degrees.
    public var beamWidthDeg: Float
    /// Optional companion star (millisecond pulsars, black widows).
    public var companion: BlackHoleCompanion?
    /// Exposure offset in EV, like `BlackHoleSystem.exposureBiasEV`.
    public var exposureBiasEV: Float

    /// A neutron star system; see the properties for units.
    public init(kind: NeutronStarKind = .pulsar, massSolar: Double = 1.4, radiusKm: Double = 12,
                spinPeriodSeconds: Double = 0.089, magneticTiltDeg: Float = 40, viewAngleDeg: Float = 60,
                surfaceTemperatureK: Double = 7e5, beamWidthDeg: Float = 12,
                companion: BlackHoleCompanion? = nil, exposureBiasEV: Float = 0) {
        self.kind = kind
        self.massSolar = min(max(massSolar, 0.5), 3)
        self.radiusKm = min(max(radiusKm, 8), 20)
        self.spinPeriodSeconds = max(spinPeriodSeconds, 0.001)
        self.magneticTiltDeg = min(max(magneticTiltDeg, 0), 90)
        self.viewAngleDeg = min(max(viewAngleDeg, 0), 180)
        self.surfaceTemperatureK = min(max(surfaceTemperatureK, 1e4), 1e7)
        self.beamWidthDeg = min(max(beamWidthDeg, 2), 45)
        self.companion = companion
        self.exposureBiasEV = exposureBiasEV
    }
}

extension NeutronStarKind {
    /// English name for labels; covers every case, so hosts need no switch.
    public var displayName: String {
        switch self {
        case .pulsar: "Pulsar"
        case .magnetar: "Magnetar"
        case .millisecond: "Millisecond pulsar"
        }
    }
}
