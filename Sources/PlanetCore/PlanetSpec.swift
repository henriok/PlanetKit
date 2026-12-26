import Foundation
import simd

/// Editable description of one planet. Everything rendered is derived from this
/// plus the seed, so the same spec always yields the same planet in every view.
public struct PlanetSpec: Codable, Sendable, Equatable {
    /// Display name.
    public var name: String
    /// FAB code; decides the body kind.
    public var fab: FABCode
    /// Seed for all procedural detail.
    public var seed: UInt64

    /// Radius, km.
    public var radiusKm: Double
    /// Fraction of the surface below sea level (0...1). Ignored for giants.
    public var waterCoverage: Float
    /// Fraction of land with vegetation (0...1).
    public var vegetation: Float
    /// Peak mountain height in km above sea level.
    public var mountainHeightKm: Float
    /// Number of tectonic plates (drives continent and mountain range count).
    public var plateCount: Int
    /// Crater density (0...1).
    public var craterDensity: Float
    /// Cloud coverage (0...1).
    public var cloudCoverage: Float
    /// Axial tilt in degrees; shapes ice caps and climate bands.
    public var axialTiltDeg: Float
    /// Polar ice extent (0...1).
    public var iceCoverage: Float
    /// Atmosphere density (0 = vacuum, 1 = Earth-like, >1 thick).
    public var atmosphereDensity: Float

    /// Bare rock colour, linear RGB.
    public var rockColor: SIMD3<Float>
    /// Vegetation colour, linear RGB.
    public var vegetationColor: SIMD3<Float>
    /// Deep ocean colour, linear RGB.
    public var oceanColor: SIMD3<Float>
    /// Atmosphere scattering tint, linear RGB.
    public var atmosphereColor: SIMD3<Float>

    /// Gas giant band palette, cool to warm.
    public var bandColorA: SIMD3<Float>
    /// Warm end of the band palette.
    public var bandColorB: SIMD3<Float>
    /// Draws rings between `ringInnerRadii` and `ringOuterRadii`.
    public var hasRings: Bool
    /// Inner ring radius in planet radii.
    public var ringInnerRadii: Float
    /// Outer ring radius in planet radii.
    public var ringOuterRadii: Float

    /// Star colour temperature in Kelvin.
    public var starTemperatureK: Float
    /// Stellar flux relative to Earth's (L / a², 1 = Earth). Scales daylight
    /// brightness and the climate's mean temperature.
    public var insolation: Float = 1
    /// Angular diameter of the star seen from the planet, degrees (Sun from Earth ≈ 0.53).
    public var starAngularDiameterDeg: Float = 0.53

    /// Civilisation: share of habitable land that is settled (0 = none, 1 = dense).
    /// Drives city count, size, roads and night lights.
    public var population: Float = 0
    /// Technology of the lights at night: 0 = fire and lamps (dim, warm),
    /// 1 = modern electric (bright, sodium/LED mix).
    public var techLevel: Float = 1

    /// Cloud albedo tint (linear RGB): white water clouds, yellow-white sulphuric
    /// acid (Venus), orange organic haze (Titan).
    public var cloudColor: SIMD3<Float> = [1, 1, 1]
    /// Diffuse haze layer (0...1) above and between the clouds; dense on Titan.
    public var haze: Float = 0
    /// Active volcanism (0...1): sulphur plains, dark calderas, plume rings and
    /// hot spots glowing at night (Io).
    public var volcanism: Float = 0
    /// Aurora strength (0...1): polar ovals on the night side.
    public var aurora: Float = 0
    // Shared-format look fields (#94). All optional: nil keeps the look the
    // generator derives, and nil fields are not written, so older files and
    // the render contract stay unchanged. Stored and round-tripped; the
    // generator draws them from #94 step 2.

    /// Giant bands: number of belt/zone pairs across the disc.
    public var bandCount: Int?
    /// Giant bands: palette from equator to pole (linear RGB). `bandColorA/B` stay the fallback.
    public var bandColors: [SIMD3<Float>]?
    /// Giant bands: turbulence, 0…1.
    public var bandTurbulence: Float?
    /// Ring tint (linear RGB).
    public var ringColor: SIMD3<Float>?
    /// Ring opacity, 0…1.
    public var ringOpacity: Float?
    /// Gaps in the rings, each `[inner, outer]` in planet radii.
    public var ringGaps: [[Float]]?
    /// Prose about the rings, any language.
    public var ringNote: String?
    /// Terrain roughness, 0…1 (relief character, independent of `mountainHeightKm`).
    public var roughness: Float?
    /// Colour of high ground (linear RGB); `rockColor` is the low ground.
    public var highlandColor: SIMD3<Float>?
    /// Colour of shallow water (linear RGB); `oceanColor` is the deep sea.
    public var shallowOceanColor: SIMD3<Float>?
    /// Named, located features: continents, ranges, regions, storms, ice caps.
    public var features: [PlanetFeature] = []

    /// Great-storm colour on banded giants (class T); dark-spot base on ice giants (Q/R).
    public var stormColor: SIMD3<Float> = [0.62, 0.28, 0.18]
    /// Smaller oval / white-spot colour on banded giants.
    public var ovalColor: SIMD3<Float> = [0.96, 0.93, 0.88]
    /// When false, class T does not pin a Great Red Spot at −22° latitude.
    public var hasGreatStorm: Bool = true
    /// Caps procedural storm count (0…5); `nil` keeps the class default.
    public var stormCount: Int?
    /// Seed used when none is given.
    public static let defaultSeed: UInt64 = 0x5EED

    /// Default parameters for a FAB code.
    /// - Parameters:
    ///   - fab: The planet class; every other parameter follows from it.
    ///   - seed: Picks one world of that class; the same seed gives the same world.
    ///   - civilisation: When `true` (default), `population` and
    ///     `techLevel` follow the B code, as in the editor. When `false`, the
    ///     planet has no settlements, roads or night lights (`population = 0`);
    ///     biology (vegetation, biomes) is unchanged.
    public static func preset(_ fab: FABCode, seed: UInt64 = defaultSeed, civilisation: Bool = true) -> PlanetSpec {
        var s = PlanetSpec(
            name: fab.description, fab: fab, seed: seed,
            radiusKm: 6371, waterCoverage: 0.68, vegetation: 0.6,
            mountainHeightKm: 7, plateCount: 12, craterDensity: 0.02,
            cloudCoverage: 0.55, axialTiltDeg: 23.4, iceCoverage: 0.12,
            atmosphereDensity: 1,
            rockColor: [0.30, 0.26, 0.21], vegetationColor: [0.06, 0.10, 0.035],
            oceanColor: [0.01, 0.05, 0.13], atmosphereColor: [0.30, 0.55, 1.0],
            bandColorA: [0.85, 0.78, 0.65], bandColorB: [0.62, 0.40, 0.25],
            hasRings: false, ringInnerRadii: 1.3, ringOuterRadii: 2.3,
            starTemperatureK: 5778)
        switch fab.kind {
        case .gasGiant, .brownDwarf:
            s.radiusKm = 69_911; s.waterCoverage = 0; s.vegetation = 0
            s.craterDensity = 0; s.cloudCoverage = 0; s.iceCoverage = 0
            s.atmosphereColor = [0.55, 0.6, 0.8]; s.axialTiltDeg = 3
            s.hasRings = fab.physical == "S"
        case .iceGiant:
            s.radiusKm = 24_622; s.waterCoverage = 0; s.vegetation = 0
            s.craterDensity = 0; s.cloudCoverage = 0
            s.bandColorA = [0.55, 0.75, 0.85]; s.bandColorB = [0.30, 0.50, 0.75]
            s.atmosphereColor = [0.4, 0.7, 1.0]
        case .micro, .solid:
            break
        }
        // Giant classes: colours and size per physical letter.
        switch fab.physical {
        case "Q": // cold ice giant: hazy, faint bands (Uranus/Neptune)
            s.bandColorA = [0.55, 0.78, 0.86]; s.bandColorB = [0.38, 0.60, 0.80]
            s.stormColor = [0.12, 0.22, 0.42]; s.ovalColor = [0.95, 0.97, 1.0]
        case "R": // warm ice giant: deeper blue, more visible storms
            s.bandColorA = [0.30, 0.48, 0.80]; s.bandColorB = [0.18, 0.30, 0.65]
            s.atmosphereColor = [0.35, 0.55, 1.0]
            s.stormColor = [0.08, 0.14, 0.38]; s.ovalColor = [0.92, 0.95, 1.0]
        case "S": // cold gas giant: pale butterscotch, soft bands, rings (Saturn)
            s.radiusKm = 58_232
            s.bandColorA = [0.88, 0.80, 0.62]; s.bandColorB = [0.74, 0.62, 0.42]
            s.stormColor = [0.92, 0.88, 0.82]; s.ovalColor = [0.98, 0.96, 0.92]
            s.hasGreatStorm = true
        case "T": // Jupiter: high-contrast belts and zones, red spot
            s.stormColor = [0.62, 0.28, 0.18]; s.ovalColor = [0.96, 0.93, 0.88]
            break
        case "U": // super-Jupiter: more bands, darker belts
            s.radiusKm = 75_000
            s.bandColorA = [0.80, 0.72, 0.62]; s.bandColorB = [0.45, 0.32, 0.25]
            s.stormColor = [0.55, 0.32, 0.22]; s.ovalColor = [0.94, 0.90, 0.86]
            s.hasGreatStorm = false
        case "V": // hot Jupiter: dark, glowing night side, thermal colours
            s.radiusKm = 95_000
            s.bandColorA = [0.32, 0.22, 0.20]; s.bandColorB = [0.16, 0.10, 0.10]
            s.atmosphereColor = [0.6, 0.4, 0.5]
            s.stormColor = [0.28, 0.14, 0.12]; s.ovalColor = [0.72, 0.48, 0.40]
            s.hasGreatStorm = false
        case "W": // brown dwarf: self-luminous magenta-red
            s.radiusKm = 70_000
            s.bandColorA = [0.45, 0.16, 0.18]; s.bandColorB = [0.22, 0.06, 0.10]
            s.atmosphereColor = [0.6, 0.25, 0.35]
            s.stormColor = [0.38, 0.12, 0.14]; s.ovalColor = [0.82, 0.42, 0.48]
            s.hasGreatStorm = false
        case "O": // gas protoplanet: swollen (~2 RJ), hot from its own formation heat
            s.radiusKm = 140_000; s.axialTiltDeg = 8
            s.bandColorA = [0.62, 0.34, 0.18]; s.bandColorB = [0.30, 0.13, 0.08]
            s.atmosphereColor = [0.9, 0.5, 0.3]
        default: break
        }
        // Atmosphere axis
        switch fab.atmosphere {
        case "C": s.atmosphereDensity = 0; s.cloudCoverage = 0
        case "B": s.atmosphereDensity = 0.15; s.cloudCoverage = 0.05; s.atmosphereColor = [0.8, 0.55, 0.4]
        case "D": s.atmosphereDensity = 1.8; s.cloudCoverage = 0.65
        case "E": s.atmosphereDensity = 4; s.cloudCoverage = 1; s.atmosphereColor = [0.9, 0.75, 0.45]
            s.cloudColor = [1.0, 0.93, 0.74]; s.haze = 0.35
        case "G": s.atmosphereDensity = 1.5; s.cloudCoverage = 0.4; s.atmosphereColor = [0.85, 0.6, 0.3]
            s.cloudColor = [0.95, 0.62, 0.30]; s.haze = 0.85
        default: break
        }
        // Physical axis for solid bodies
        switch fab.physical {
        case "A", "B", "C", "D":
            s.radiusKm = 1737; s.plateCount = 0; s.mountainHeightKm = 4
        case "I", "J", "K", "L":
            s.radiusKm = 10_500
        default: break
        }
        switch fab.physical {
        case "M":
            // Micro body (asteroid / comet / small moon): far too small to hold
            // seas, clouds or plates. Only an icy frost where there is no air.
            // Relief is set per body, since it must scale with the radius (#37).
            s.waterCoverage = 0; s.vegetation = 0; s.plateCount = 0
            s.iceCoverage = 0; s.cloudCoverage = 0
            s.mountainHeightKm = 1; s.craterDensity = 0.9
            s.rockColor = [0.30, 0.29, 0.28]
        case "A", "E", "I":
            s.waterCoverage = 0; s.vegetation = 0; s.iceCoverage = fab.atmosphere == "C" ? 0 : 0.03
            s.rockColor = fab.physical == "A" ? [0.17, 0.165, 0.155] : [0.55, 0.30, 0.17]
            s.craterDensity = fab.atmosphere == "C" ? 0.9 : 0.3
        case "C", "D", "H", "L":
            s.waterCoverage = 0; s.iceCoverage = 1; s.rockColor = [0.75, 0.73, 0.70]
            s.craterDensity = 0.4
        case "G", "K":
            s.waterCoverage = 0.95
        case "N":
            // Solid protoplanet: magma ocean under a thin, broken crust. No
            // water, ice or plates yet; low relief (the crust founders), fresh
            // impact scars, a hot steam / rock-vapour envelope that still lets
            // the glow through.
            s.radiusKm = 6000; s.waterCoverage = 0; s.vegetation = 0; s.iceCoverage = 0
            s.plateCount = 0; s.mountainHeightKm = 1.5; s.craterDensity = 0.35
            s.rockColor = [0.09, 0.075, 0.07]
            s.cloudCoverage = min(s.cloudCoverage, 0.3)
            s.atmosphereDensity = min(s.atmosphereDensity, 1.5)
            s.atmosphereColor = [1.0, 0.55, 0.32]
            // Optional debris ring from the giant impact (the material that
            // forms a moon), off by default: radii inside ~3 planet radii,
            // around the Roche zone where the Moon accreted from Theia debris.
            s.hasRings = false; s.ringInnerRadii = 1.3; s.ringOuterRadii = 3.0
            s.cloudColor = [1.0, 0.95, 0.9]; s.haze = 0.2
        default: break
        }
        // Biology axis
        switch fab.biology {
        case "A": s.vegetation = 0
        case "B": s.vegetation *= 0.3
        case "D": s.vegetation = min(1, s.vegetation * 1.5); s.vegetationColor = [0.035, 0.08, 0.02]
        case "E": s.vegetationColor = [0.35, 0.12, 0.30]
        case "G": s.vegetation *= 0.2; s.vegetationColor = [0.30, 0.28, 0.18]
        default: break
        }
        if civilisation { s.applyCivilisationDefaults() }
        // Aurora: needs a magnetic field (proxy: active interior, i.e. plates,
        // or a giant's metallic core) and some air to glow in.
        if s.fab.isGiant && !fab.isProtoplanet { s.aurora = 0.5 }
        else if s.plateCount > 0 && s.atmosphereDensity > 0.3 { s.aurora = 0.35 }
        return s
    }

    /// Sets `population` and `techLevel` from the B code: settled where complex
    /// life thrives, densest on managed (terraformed) worlds, sparse and dim on
    /// collapsed ones. Giants and protoplanets get no civilisation.
    public mutating func applyCivilisationDefaults() {
        population = 0
        guard !fab.isGiant && !fab.isProtoplanet else { return }
        switch fab.biology {
        case "C": population = 0.45; techLevel = 1
        case "D": population = 0.2; techLevel = 0.8
        case "E": population = 0.15; techLevel = 0.9
        case "F": population = 0.7; techLevel = 1
        case "G": population = 0.12; techLevel = 0.15
        default: break
        }
    }
}
