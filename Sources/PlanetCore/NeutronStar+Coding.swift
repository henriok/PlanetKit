import Foundation

extension NeutronStarSystem {
    enum CodingKeys: String, CodingKey {
        case kind, massSolar, radiusKm, spinPeriodSeconds, magneticTiltDeg, viewAngleDeg, surfaceTemperatureK,
             beamWidthDeg, companion, exposureBiasEV
    }

    /// Missing keys take the defaults, and a kind from a newer PlanetKit reads
    /// as a plain pulsar, so files stay readable when fields are added later.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = NeutronStarSystem()
        self.init(kind: (try? c.decodeIfPresent(NeutronStarKind.self, forKey: .kind)) ?? d.kind,
                  massSolar: try c.decodeIfPresent(Double.self, forKey: .massSolar) ?? d.massSolar,
                  radiusKm: try c.decodeIfPresent(Double.self, forKey: .radiusKm) ?? d.radiusKm,
                  spinPeriodSeconds: try c.decodeIfPresent(Double.self, forKey: .spinPeriodSeconds) ?? d.spinPeriodSeconds,
                  magneticTiltDeg: try c.decodeIfPresent(Float.self, forKey: .magneticTiltDeg) ?? d.magneticTiltDeg,
                  viewAngleDeg: try c.decodeIfPresent(Float.self, forKey: .viewAngleDeg) ?? d.viewAngleDeg,
                  surfaceTemperatureK: try c.decodeIfPresent(Double.self, forKey: .surfaceTemperatureK) ?? d.surfaceTemperatureK,
                  beamWidthDeg: try c.decodeIfPresent(Float.self, forKey: .beamWidthDeg) ?? d.beamWidthDeg,
                  companion: try c.decodeIfPresent(BlackHoleCompanion.self, forKey: .companion),
                  exposureBiasEV: try c.decodeIfPresent(Float.self, forKey: .exposureBiasEV) ?? 0)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(kind, forKey: .kind)
        try c.encode(massSolar, forKey: .massSolar)
        try c.encode(radiusKm, forKey: .radiusKm)
        try c.encode(spinPeriodSeconds, forKey: .spinPeriodSeconds)
        try c.encode(magneticTiltDeg, forKey: .magneticTiltDeg)
        try c.encode(viewAngleDeg, forKey: .viewAngleDeg)
        try c.encode(surfaceTemperatureK, forKey: .surfaceTemperatureK)
        try c.encode(beamWidthDeg, forKey: .beamWidthDeg)
        try c.encodeIfPresent(companion, forKey: .companion)
        if exposureBiasEV != 0 { try c.encode(exposureBiasEV, forKey: .exposureBiasEV) }
    }
}

public extension NeutronStarSystem {
    /// Vela pulsar (PSR B0833−45): 89 ms, ~11 kyr old, hot young surface.
    static let vela = NeutronStarSystem(kind: .pulsar, massSolar: 1.4, radiusKm: 12, spinPeriodSeconds: 0.0893,
                                        magneticTiltDeg: 43, viewAngleDeg: 64, surfaceTemperatureK: 7e5,
                                        beamWidthDeg: 14)

    /// Crab pulsar (PSR B0531+21): 33.7 ms, at the centre of the Crab Nebula (#111).
    static let crab = NeutronStarSystem(kind: .pulsar, massSolar: 1.4, radiusKm: 12, spinPeriodSeconds: 0.0337,
                                        magneticTiltDeg: 45, viewAngleDeg: 60, surfaceTemperatureK: 1.5e6,
                                        beamWidthDeg: 16)

    /// Magnetar SGR 1806−20: 7.5 s spin, 10¹¹ T field, giant flares.
    static let magnetar = NeutronStarSystem(kind: .magnetar, massSolar: 1.4, radiusKm: 12, spinPeriodSeconds: 7.5,
                                            magneticTiltDeg: 30, viewAngleDeg: 50, surfaceTemperatureK: 4e6,
                                            beamWidthDeg: 20, exposureBiasEV: -0.5)

    /// Millisecond pulsar with a white-dwarf companion (PSR J0437−4715 class):
    /// 5.76 ms, spun up by accretion; 5.7 d orbit.
    static let millisecondBinary = NeutronStarSystem(
        kind: .millisecond, massSolar: 1.44, radiusKm: 11.4, spinPeriodSeconds: 0.00576,
        magneticTiltDeg: 35, viewAngleDeg: 42, surfaceTemperatureK: 1.5e5, beamWidthDeg: 18,
        companion: BlackHoleCompanion(massSolar: 0.22, temperatureK: 4000, displayRadiusRs: 2, separationRs: 60,
                                      orbitPhaseRadians: 0.8, orbitalPeriodSeconds: 5.7 * 86400 / 40_000))

    /// PSR B1257+12: 6.2 ms pulsar with the first confirmed exoplanets.
    static let b1257 = NeutronStarSystem(kind: .millisecond, massSolar: 1.4, radiusKm: 12, spinPeriodSeconds: 0.00622,
                                         magneticTiltDeg: 40, viewAngleDeg: 55, surfaceTemperatureK: 1e5,
                                         beamWidthDeg: 15)
}
