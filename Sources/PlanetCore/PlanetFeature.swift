import Foundation

/// A named, located feature of a planet: a continent, a mountain range or
/// trench, a biome region, a storm on a giant or an ice cap. Every feature
/// has a location and a note, so hosts can list and visit them (PlanetGen
/// points of interest, expedition notes).
///
/// Coordinates follow `GeoCoordinate`: latitude north, longitude **east**,
/// degrees, in the PlanetKit planet frame.
///
/// Stored in `PlanetSpec.features`. The generator draws them (render
/// contract version 2):
/// - `landmass` raises land from `shape.blobs`. On an ocean world, authored
///   land replaces the procedural continents; negative `elevation` is a basin.
/// - `range` raises a ridge (or cuts a trench) along `shape.path`.
/// - `region` paints its `color`, or the colour of a known `biome`, on land.
/// - `storm` places a storm on a giant (`GiantStorms`).
/// - `iceCap` sets the polar caps' edge to `latitudeDeg`.
public struct PlanetFeature: Sendable, Equatable, Codable {
    /// New cases may be added in minor releases; switch with `@unknown default`
    /// or show `displayName`.
    public enum Kind: String, Sendable, Codable, CaseIterable {
        /// Raised land (`elevation`), drawn from `shape.blobs`.
        case landmass
        /// Mountain range along `shape.path`; negative `height` is a trench or canyon.
        case range
        /// Area with a forced `biome` around `shape.center`.
        case region
        /// Storm on a giant's bands, with `color`.
        case storm
        /// Polar ice cap down to `latitudeDeg`, with `color`.
        case iceCap
    }

    /// Where the feature lies. Which parts are used depends on the kind.
    public struct Shape: Sendable, Equatable, Codable {
        /// Overlapping discs, each `[latDeg, lonDeg, radiusDeg]` (landmass).
        public var blobs: [[Double]]?
        /// Polyline of `[latDeg, lonDeg]` points (range).
        public var path: [[Double]]?
        /// Centre `[latDeg, lonDeg]` (region, storm).
        public var center: [Double]?
        /// Angular extent in degrees around `center` (region, storm).
        public var extentDeg: Double?

        /// A shape; set the fields the feature's kind uses.
        public init(blobs: [[Double]]? = nil, path: [[Double]]? = nil, center: [Double]? = nil, extentDeg: Double? = nil) {
            self.blobs = blobs; self.path = path; self.center = center; self.extentDeg = extentDeg
        }
    }

    /// Stable, language-neutral slug within the body ("tharsis").
    public var id: String
    /// What the feature is; decides which fields apply.
    public var kind: Kind
    /// Display name, free text in any language.
    public var name: String
    /// Prose about the feature, any language.
    public var note: String?
    /// Where it is on the planet.
    public var shape: Shape
    /// Landmass: relative elevation, 0…1 above sea level.
    public var elevation: Double?
    /// Range: relative height, −1…1 (negative = trench or canyon).
    public var height: Double?
    /// Range: width in degrees.
    public var widthDeg: Double?
    /// Region: biome name, for example "desert", "forest", "tundra".
    public var biome: String?
    /// Storm or ice cap: linear RGB colour.
    public var color: SIMD3<Float>?
    /// Ice cap: latitude (degrees, absolute) the caps reach down to.
    public var latitudeDeg: Double?

    /// A feature; set the fields its kind uses.
    public init(id: String, kind: Kind, name: String, note: String? = nil, shape: Shape = Shape(),
                elevation: Double? = nil, height: Double? = nil, widthDeg: Double? = nil, biome: String? = nil,
                color: SIMD3<Float>? = nil, latitudeDeg: Double? = nil) {
        self.id = id; self.kind = kind; self.name = name; self.note = note; self.shape = shape
        self.elevation = elevation; self.height = height; self.widthDeg = widthDeg; self.biome = biome
        self.color = color; self.latitudeDeg = latitudeDeg
    }

    /// Location for listing and visiting: the centre, the first blob or the
    /// path's midpoint; ice caps sit at the north pole.
    public var location: GeoCoordinate? {
        func geo(_ p: [Double]?) -> GeoCoordinate? {
            guard let p, p.count >= 2 else { return nil }
            return GeoCoordinate(latitudeDeg: p[0], longitudeDeg: p[1])
        }
        if kind == .iceCap { return GeoCoordinate(latitudeDeg: 90, longitudeDeg: 0) }
        if let c = geo(shape.center) { return c }
        if let b = geo(shape.blobs?.first) { return b }
        if let path = shape.path, !path.isEmpty { return geo(path[path.count / 2]) }
        return nil
    }
}

/// A body's spin pole on the sky (J2000 equatorial), as catalogues give it.
/// `axialTiltDeg` stays the renderer's input; the pole adds the azimuth of
/// the spin axis.
public struct CelestialPole: Sendable, Equatable, Codable {
    /// Right ascension of the north pole, degrees.
    public var raDeg: Double
    /// Declination of the north pole, degrees.
    public var decDeg: Double
    /// A pole direction.
    public init(raDeg: Double, decDeg: Double) { self.raDeg = raDeg; self.decDeg = decDeg }
}

extension PlanetFeature.Kind {
    /// English name for labels; covers every case, so hosts need no switch.
    public var displayName: String {
        switch self {
        case .landmass: "Landmass"
        case .range: "Mountain range"
        case .region: "Region"
        case .storm: "Storm"
        case .iceCap: "Ice cap"
        }
    }
}
