import Foundation

// Galaxy Simulator's retired system files (`data/systems/*.json`,
// schema_version 1), as read by `GalaxySimulatorLegacy`. Field names follow
// that schema (snake_case); every field is optional so partial files load.

struct GSLegacyFile: Decodable {
    var schema_version: Int?
    var id: String?
    var name: String?
    var star: GSStar
    var planets: [GSPlanet]?
}

struct GSPole: Decodable { var ra_deg: Double; var dec_deg: Double }

struct GSStar: Decodable {
    var name: String?
    var render_index: Int?
    var catalog_id: String?
    var spectral_class: String?
    var teff_k: Double?
    var radius_solar: Double?
    var luminosity_solar: Double?
    var mass_solar: Double?
    var color: [Double]?
    var north_pole: GSPole?
}

struct GSPlanet: Decodable {
    var id: String
    var fab: String
    var name: String?
    var type: String?
    var semi_major_axis_au: Double?
    var eccentricity: Double?
    var inclination_deg: Double?
    var period_days: Double?
    var mean_anomaly_deg: Double?
    var radius_earth: Double?
    var mass_earth: Double?
    var axial_tilt_deg: Double?
    var rotation_hours: Double?
    var north_pole: GSPole?
    var description: String?
    var atmosphere: GSAtmosphere?
    var surface: GSSurface?
    var bands: GSBands?
    var rings: GSRings?
    var moons: [GSMoon]?
}

struct GSAtmosphere: Decodable {
    var color: [Float]?
    var thickness: Float?
    var cloud_cover: Float?
    var cloud_color: [Float]?
}

struct GSSurface: Decodable {
    struct Palette: Decodable { var low: [Float]?; var high: [Float]?; var ocean_deep: [Float]?; var ocean_shallow: [Float]? }
    struct IceCaps: Decodable { var lat: Double?; var color: [Float]?; var note: String? }
    struct Continent: Decodable { var name: String; var elevation: Double?; var note: String?; var blobs: [[Double]]? }
    struct Range: Decodable { var name: String; var height: Double?; var width_deg: Double?; var note: String?; var points: [[Double]]? }
    struct Region: Decodable { var name: String; var biome: String?; var lat: Double; var lon: Double; var extent_deg: Double?; var note: String? }
    var seed: UInt64?
    var sea_level: Float?
    var ocean_fraction: Float?
    var roughness: Float?
    var craters: Float?
    var palette: Palette?
    var ice_caps: IceCaps?
    var continents: [Continent]?
    var ranges: [Range]?
    var regions: [Region]?
}

struct GSBands: Decodable {
    struct Storm: Decodable { var name: String; var lat: Double; var lon: Double; var size_deg: Double?; var color: [Float]?; var note: String? }
    var count: Int?
    var colors: [[Float]]?
    var turbulence: Float?
    var storms: [Storm]?
}

struct GSRings: Decodable {
    var inner_radius: Float?
    var outer_radius: Float?
    var color: [Float]?
    var opacity: Float?
    var gaps: [[Float]]?
    var note: String?
}

struct GSMoon: Decodable {
    var name: String
    var radius_km: Double?
    var distance_km: Double?
    var color: [Float]?
}

extension Array where Element == Float {
    var rgb: SIMD3<Float>? { count >= 3 ? SIMD3(self[0], self[1], self[2]) : nil }
}
