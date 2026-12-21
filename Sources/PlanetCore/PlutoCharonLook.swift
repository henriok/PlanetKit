import Foundation

/// Looks of Pluto and Charon (#98). Pluto is the bright, varied one; Charon is
/// darker, grey and even. Feature positions follow the New Horizons maps
/// (longitude east) and Galaxy Simulator's `sol.json`.
extension PlanetSpec {
    /// Pluto: bright nitrogen ice (Sputnik Planitia), dark red-brown tholin
    /// along the equator (Cthulhu Macula), salmon and tan elsewhere, a thin
    /// blue haze.
    mutating func applyPlutoLook() {
        rockColor = [0.78, 0.62, 0.50]
        highlandColor = [0.90, 0.86, 0.80]
        iceCoverage = 0.06
        craterDensity = 0.35
        haze = 0.15
        atmosphereColor = [0.45, 0.6, 0.95]
        features = [
            PlanetFeature(id: "sputnik-planitia", kind: .region, name: "Sputnik Planitia",
                          note: "The western lobe of the heart: a smooth basin of slowly churning nitrogen ice.",
                          shape: .init(center: [20, 177], extentDeg: 20), biome: "ice", color: [0.93, 0.92, 0.90]),
            PlanetFeature(id: "tombaugh-regio-east", kind: .region, name: "Tombaugh Regio (east)",
                          note: "The eastern lobe of the heart, bright methane frost over uplands.",
                          shape: .init(center: [5, -150], extentDeg: 16), biome: "ice", color: [0.86, 0.82, 0.76]),
            PlanetFeature(id: "cthulhu-macula", kind: .region, name: "Cthulhu Macula",
                          note: "A long dark red-brown belt along the equator, coloured by tholins.",
                          shape: .init(center: [-5, 100], extentDeg: 26), color: [0.10, 0.05, 0.03]),
            PlanetFeature(id: "cthulhu-macula-west", kind: .region, name: "Cthulhu Macula (west)",
                          shape: .init(center: [-10, 60], extentDeg: 20), color: [0.11, 0.055, 0.035]),
            PlanetFeature(id: "krun-macula", kind: .region, name: "Krun Macula",
                          shape: .init(center: [-12, 140], extentDeg: 14), color: [0.12, 0.06, 0.04]),
            PlanetFeature(id: "tenzing-montes", kind: .range, name: "Tenzing Montes",
                          note: "Water-ice mountains up to six kilometres high on the heart's south-west edge.",
                          shape: .init(path: [[-12, 175], [-8, 165], [-2, 160]]), height: 0.6, widthDeg: 3),
        ]
    }

    /// Charon: neutral grey water ice, cratered, no air, with the dark red
    /// polar cap Mordor Macula.
    mutating func applyCharonLook() {
        rockColor = [0.36, 0.35, 0.34]
        highlandColor = [0.46, 0.45, 0.44]
        iceCoverage = 0
        craterDensity = 0.7
        haze = 0
        atmosphereDensity = 0
        features = [
            PlanetFeature(id: "mordor-macula", kind: .region, name: "Mordor Macula",
                          note: "Dark red polar cap, tholins made from methane that escaped from Pluto.",
                          shape: .init(center: [90, 0], extentDeg: 24), color: [0.16, 0.08, 0.06]),
        ]
    }
}
