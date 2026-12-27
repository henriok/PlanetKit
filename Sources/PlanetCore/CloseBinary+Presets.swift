import Foundation
import simd

public extension CloseBinary {
    /// Semi-detached: the ballistic stream from L1 to the gainer (the
    /// primary at the origin), in units of a, (x, y) in the orbit plane.
    /// Ends at the disk rim when there is a disk, otherwise at the surface.
    func streamPath(samples: Int = 24) -> [SIMD2<Double>] {
        guard kind == .semiDetached, showsStream else { return [] }
        let end = showsDisk ? diskOuterRadius : polarRadius(potential: surfacePotentials.primary, secondary: false)
        return BlackHoleCompanion.ballisticStream(massRatio: massRatio, endRadiusRatio: end, samples: samples)
    }

    /// Disk round the gainer (β Lyrae): out to 0.9 of its Roche lobe's
    /// tidal limit, never inside the star. In units of a.
    var diskOuterRadius: Double {
        let star = polarRadius(potential: surfacePotentials.primary, secondary: false)
        return max(0.9 * primaryLobeRadius * 0.9, star * 1.3)
    }

    /// Ellipsoidal amplitude (max − min of the light curve, in magnitudes).
    func amplitudeMag(samples: Int = 64) -> Double {
        let c = lightCurve(samples: samples, grid: 32)
        return -2.5 * log10(max(c.min() ?? 1, 1e-6))
    }

    // MARK: Presets

    /// W Ursae Majoris: contact pair, q = 0.48, 0.33 d, both ~6000 K, i = 86°
    /// (Rucinski 1973 class prototype; fill-out ~0.25).
    static let wUMa = CloseBinary(kind: .contact, massRatio: 0.48, contactFill: 0.25, primaryTemperatureK: 6100,
                                  secondaryTemperatureK: 5900, inclinationDeg: 86, periodDays: 0.334)
    /// Over-contact pair with extreme mass ratio (AW UMa class, q ≈ 0.08).
    static let awUMa = CloseBinary(kind: .contact, massRatio: 0.08, contactFill: 0.7, primaryTemperatureK: 7200,
                                   secondaryTemperatureK: 7000, inclinationDeg: 79, periodDays: 0.439)
    /// Algol: semi-detached, the K subgiant (q ≈ 0.22) fills its lobe and
    /// feeds a thin stream onto the B8 dwarf; 2.87 d, i = 98.6°.
    static let algolRoche = CloseBinary(kind: .semiDetached, massRatio: 0.22, primaryFill: 0.55,
                                        primaryTemperatureK: 12_500, secondaryTemperatureK: 4500, inclinationDeg: 98.6,
                                        periodDays: 2.867, displayCycleSeconds: 10, showsStream: true)
    /// β Lyrae: the stripped donor (q ≈ 0.22 here as donor/gainer, 13 M☉
    /// gainer hidden in a thick disk) feeds a disk through a stream; 12.9 d.
    static let betaLyrae = CloseBinary(kind: .semiDetached, massRatio: 0.22, primaryFill: 0.45,
                                       primaryTemperatureK: 30_000, secondaryTemperatureK: 13_300, inclinationDeg: 92,
                                       periodDays: 12.94, displayCycleSeconds: 12, showsStream: true, showsDisk: true)
    /// Spica: detached but tidally distorted B pair, 4.01 d. The fills give
    /// the real ellipsoidal swing (≈ 0.035 mag here, 0.03 observed), so the
    /// stars are only about 1.5 % longer than wide: nearly round by design.
    static let spica = CloseBinary(kind: .detached, massRatio: 0.63, primaryFill: 0.6, secondaryFill: 0.45,
                                   primaryTemperatureK: 25_300, secondaryTemperatureK: 20_900, inclinationDeg: 63,
                                   periodDays: 4.01, displayCycleSeconds: 9)
}

extension CloseBinary {
    enum CodingKeys: String, CodingKey {
        case kind, massRatio, primaryFill, secondaryFill, contactFill, primaryTemperatureK, secondaryTemperatureK
        case inclinationDeg, periodDays, displayCycleSeconds, showsStream, showsDisk
    }

    /// Missing keys take the defaults; an unknown kind reads as detached.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = CloseBinary()
        func v<T: Decodable>(_ k: CodingKeys, _ fallback: T) throws -> T { try c.decodeIfPresent(T.self, forKey: k) ?? fallback }
        self.init(kind: (try? c.decodeIfPresent(Kind.self, forKey: .kind)) ?? .detached,
                  massRatio: try v(.massRatio, d.massRatio), primaryFill: try v(.primaryFill, d.primaryFill),
                  secondaryFill: try v(.secondaryFill, d.secondaryFill), contactFill: try v(.contactFill, d.contactFill),
                  primaryTemperatureK: try v(.primaryTemperatureK, d.primaryTemperatureK),
                  secondaryTemperatureK: try v(.secondaryTemperatureK, d.secondaryTemperatureK),
                  inclinationDeg: try v(.inclinationDeg, d.inclinationDeg), periodDays: try v(.periodDays, d.periodDays),
                  displayCycleSeconds: try v(.displayCycleSeconds, d.displayCycleSeconds),
                  showsStream: try v(.showsStream, false), showsDisk: try v(.showsDisk, false))
    }
}

public extension PlanetSystem {
    /// A close binary as the centre (#113). The star fields describe the
    /// primary; `closeBinary` adds the shapes, stream and light curve.
    static func closeBinary(_ b: CloseBinary, name: String, temperatureK: Float, radiusSolar: Double,
                            luminositySolar: Double, massSolar: Double, spectralClass: String) -> PlanetSystem {
        var s = PlanetSystem(name: name, starId: name, starTemperatureK: temperatureK, starRadiusSolar: radiusSolar,
                             starLuminositySolar: luminositySolar, starMassSolar: massSolar, spectralClass: spectralClass,
                             bodies: [])
        s.closeBinary = b
        return s
    }

    /// W Ursae Majoris: an F-type contact binary.
    static var wUrsaeMajoris: PlanetSystem {
        closeBinary(.wUMa, name: "W Ursae Majoris", temperatureK: 6100, radiusSolar: 1.14, luminositySolar: 1.6,
                    massSolar: 1.19, spectralClass: "F8V")
    }
    /// β Lyrae: semi-detached, with a stream and a thick disk round the gainer.
    static var betaLyrae: PlanetSystem {
        closeBinary(.betaLyrae, name: "β Lyrae", temperatureK: 30_000, radiusSolar: 6, luminositySolar: 26_000,
                    massSolar: 13, spectralClass: "B6–8II")
    }
    /// Algol drawn as a semi-detached Roche binary.
    static var algolRoche: PlanetSystem {
        closeBinary(.algolRoche, name: "Algol (Roche)", temperatureK: 12_500, radiusSolar: 2.73, luminositySolar: 182,
                    massSolar: 3.17, spectralClass: "B8V")
    }
    /// Spica: a detached pair of hot, tidally distorted B stars.
    static var spica: PlanetSystem {
        closeBinary(.spica, name: "Spica", temperatureK: 25_300, radiusSolar: 7.5, luminositySolar: 20_500,
                    massSolar: 11.4, spectralClass: "B1III–IV")
    }
}
