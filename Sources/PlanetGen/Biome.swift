/// Whittaker-style biome per cell from annual temperature and precipitation.
/// New cases may be added in minor releases (`magma` and `lavaCrust` came in
/// 0.x); switch with `@unknown default` or show `name`.
public enum Biome: UInt8, CaseIterable, Sendable {
    case ocean, seaIce, iceSheet, tundra, borealForest, temperateForest, temperateRainforest,
         grassland, shrubland, desert, savanna, tropicalForest, tropicalRainforest, alpine, barren,
         /// Open molten rock of a magma ocean (F:N protoplanets, #105).
         magma,
         /// Thin, still-hot crust floating on a magma ocean (F:N protoplanets).
         lavaCrust

    public var name: String {
        switch self {
        case .ocean: "Hav"
        case .seaIce: "Havsis"
        case .iceSheet: "Inlandsis"
        case .tundra: "Tundra"
        case .borealForest: "Barrskog (taiga)"
        case .temperateForest: "Lövskog"
        case .temperateRainforest: "Tempererad regnskog"
        case .grassland: "Gräsmark"
        case .shrubland: "Buskmark"
        case .desert: "Öken"
        case .savanna: "Savann"
        case .tropicalForest: "Tropisk torrskog"
        case .tropicalRainforest: "Tropisk regnskog"
        case .alpine: "Alpin"
        case .barren: "Kal mark"
        case .magma: "Magmahav"
        case .lavaCrust: "Lavaskorpa"
        }
    }

    /// Representative albedo (linear RGB).
    public var color: SIMD3<Float> {
        switch self {
        case .ocean: [0.02, 0.06, 0.14]
        case .seaIce: [0.80, 0.85, 0.90]
        case .iceSheet: [0.90, 0.92, 0.95]
        case .tundra: [0.22, 0.22, 0.17]
        case .borealForest: [0.09, 0.17, 0.10]
        case .temperateForest: [0.12, 0.25, 0.09]
        case .temperateRainforest: [0.06, 0.20, 0.08]
        case .grassland: [0.17, 0.22, 0.08]
        case .shrubland: [0.26, 0.25, 0.13]
        case .desert: [0.42, 0.33, 0.21]
        case .savanna: [0.28, 0.26, 0.11]
        case .tropicalForest: [0.18, 0.28, 0.08]
        case .tropicalRainforest: [0.05, 0.18, 0.05]
        case .alpine: [0.30, 0.28, 0.26]
        case .barren: [0.28, 0.25, 0.22]
        case .magma: [0.14, 0.08, 0.06]
        case .lavaCrust: [0.09, 0.075, 0.07]
        }
    }

    /// How much of the colour is vegetation (0...1); the renderer tints that part
    /// with the planet's vegetation colour.
    public var vegetationFraction: Float {
        switch self {
        case .ocean, .seaIce, .iceSheet, .desert, .alpine, .barren, .magma, .lavaCrust: 0
        case .tundra: 0.35
        case .shrubland: 0.5
        case .grassland, .savanna: 0.7
        default: 1
        }
    }

    /// - Parameters: temperature °C, rain 0...1, km above sea level, vegetation 0...1 (FAB biology).
    public static func classify(ocean: Bool, temperature t: Float, rain r: Float, km: Float, vegetation: Float,
                                hasWater: Bool = true) -> Biome {
        if ocean { return t < -2 ? .seaIce : .ocean }
        // Ice needs water: dry worlds stay bare however cold they are.
        if !hasWater { return r < 0.15 ? .desert : .barren }
        if t < -10 { return .iceSheet }
        if vegetation < 0.05 { return t < 0 ? .iceSheet : (r < 0.15 ? .desert : .barren) }
        if km > 3.5 && t < 2 { return .alpine }
        if t < -2 { return .tundra }
        if t < 5 { return r < 0.15 ? .tundra : .borealForest }
        if t < 20 {
            if r < 0.12 { return .desert }
            if r < 0.28 { return .grassland }
            if r < 0.38 { return .shrubland }
            return r > 0.7 ? .temperateRainforest : .temperateForest
        }
        if r < 0.15 { return .desert }
        if r < 0.4 { return .savanna }
        return r > 0.65 ? .tropicalRainforest : .tropicalForest
    }

    /// Melt share at or above which a magma-ocean cell counts as open melt.
    public static let magmaThreshold: Float = 0.5

    /// Biome of a magma-ocean world (F:N) from the cell's melt share 0…1:
    /// open melt or hot crust, never desert or ice.
    public static func classifyMolten(melt: Float) -> Biome {
        melt >= magmaThreshold ? .magma : .lavaCrust
    }

    /// Surface temperature (°C) of a magma-ocean cell: cooled crust a few
    /// hundred degrees, glowing cracks hotter, open basaltic melt ~1 250 °C.
    /// Formation heat dominates; starlight is negligible next to it.
    public static func moltenTemperature(melt: Float) -> Float {
        let m = max(0, min(1, melt))
        return 300 + 950 * m * m * (3 - 2 * m)
    }
}
