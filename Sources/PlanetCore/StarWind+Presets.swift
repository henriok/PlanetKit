import Foundation

public extension StarWind {
    /// Betelgeuse: dusty envelope (VLT/SPHERE), lumpy limb.
    static let betelgeuse = StarWind(kind: .redSupergiant, density: 0.15, extentRadii: 4, terminalVelocityKmS: 15,
                                     dust: 0.5, seed: 58)
    /// Antares: like Betelgeuse, a little smaller envelope.
    static let antares = StarWind(kind: .redSupergiant, density: 0.12, extentRadii: 3.5, terminalVelocityKmS: 17,
                                  dust: 0.4, seed: 21)
    /// Rigel: hot B8 supergiant, fast thin wind.
    static let rigel = StarWind(kind: .blueSupergiant, density: 0.35, extentRadii: 2.5, terminalVelocityKmS: 230,
                                seed: 19)
    /// WR 124 (WN8h): core hidden in a dense 2000 km/s wind.
    static let wr124 = StarWind(kind: .wolfRayet, density: 1.6, extentRadii: 5, terminalVelocityKmS: 2000, seed: 124)
    /// WR 104: Wolf-Rayet + OB binary; colliding winds wind a dust pinwheel
    /// that turns once per 241 days (Tuthill et al. 1999).
    static let wr104 = StarWind(kind: .wolfRayet, density: 1.3, extentRadii: 14, terminalVelocityKmS: 1200, dust: 1,
                                pinwheel: true, pinwheelPeriodSeconds: 24, seed: 104)
    /// Eta Carinae: dense LBV wind, irregular outbursts.
    static let etaCarinae = StarWind(kind: .luminousBlueVariable, density: 1.1, extentRadii: 6,
                                     terminalVelocityKmS: 500, dust: 0.3, outburstRate: 1.5, seed: 1843)
}

public extension Nebula {
    /// M1-67 round WR 124: clumpy, Hα-bright ejecta shell (~6 ly).
    static let m167 = Nebula(name: "M1-67", shape: .shell, centre: .star, radiusLy: 3, thickness: 0.5, axisTiltDeg: 50,
                             hAlpha: 1.5, nitrogen: 1.2, oxygen: 0.1, turbulence: 1, expansionKmS: 46, ageYears: 20_000,
                             centreTemperatureK: 44_000, seed: 167)
    /// The Homunculus round Eta Carinae: bipolar lobes from the 1843 Great
    /// Eruption, dusty and red-brown, with a bright equatorial skirt.
    static let homunculus = Nebula(name: "Homunculus", shape: .bipolar, centre: .star, radiusLy: 0.3, thickness: 0.35,
                                   axisTiltDeg: 48, axisAngleDeg: -50, hAlpha: 1.4, nitrogen: 1.4, oxygen: 0.05,
                                   turbulence: 0.45, expansionKmS: 650, ageYears: 180, centreTemperatureK: 35_000,
                                   seed: 1843)
}

public extension PlanetSystem {
    private static func massive(_ name: String, t: Float, r: Double, l: Double, m: Double, cls: String,
                                _ w: StarWind, nebula: Nebula? = nil) -> PlanetSystem {
        var s = PlanetSystem(name: name, starId: name, starTemperatureK: t, starRadiusSolar: r,
                             starLuminositySolar: l, starMassSolar: m, spectralClass: cls, bodies: [])
        s.starWind = w
        s.nebula = nebula
        return s
    }

    /// Betelgeuse with its dust envelope and semi-regular pulsation.
    static var betelgeuseSupergiant: PlanetSystem {
        var s = betelgeuse
        s.starWind = .betelgeuse
        return s
    }
    /// Antares (M1.5Iab), ~680 R☉.
    static var antares: PlanetSystem { massive("Antares", t: 3660, r: 680, l: 75_900, m: 13, cls: "M1.5Iab", .antares) }
    /// Rigel (B8Ia), ~79 R☉.
    static var rigel: PlanetSystem { massive("Rigel", t: 12_100, r: 79, l: 120_000, m: 21, cls: "B8Ia", .rigel) }
    /// WR 124 (WN8h) inside the M1-67 shell.
    static var wr124: PlanetSystem {
        massive("WR 124", t: 44_000, r: 17, l: 1_000_000, m: 33, cls: "WN8h", .wr124, nebula: .m167)
    }
    /// WR 104 (WC9d + OB) and its dust pinwheel.
    static var wr104: PlanetSystem { massive("WR 104", t: 45_000, r: 4, l: 50_000, m: 10, cls: "WC9d", .wr104) }
    /// Eta Carinae (LBV) inside the Homunculus.
    static var etaCarinae: PlanetSystem {
        massive("Eta Carinae", t: 35_000, r: 240, l: 4_600_000, m: 100, cls: "LBV", .etaCarinae, nebula: .homunculus)
    }

    /// Every built-in massive star.
    static var massiveStarPresets: [PlanetSystem] { [betelgeuseSupergiant, antares, rigel, wr124, wr104, etaCarinae] }
}
