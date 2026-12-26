import Foundation

/// On-disk star system file (`.planetsystem`): a versioned envelope around
/// `PlanetSystem`, with the same compatibility rules as `PlanetDocument`.
///
/// ```json
/// { "format": "planetgen.system", "version": 1, "system": { "name": "Sol", "starId": "Sol", "bodies": [ ... ] } }
/// ```
///
/// Bodies carry full specs, so a file opens to exactly the planets the
/// writer showed, without re-running the generator.
public struct PlanetSystemDocument: Codable, Sendable, Equatable {
    /// Value of the `format` key.
    public static let formatIdentifier = "planetgen.system"
    /// Version written by `encoded()`; frozen for 1.x (see `PLANET_FORMAT.md`).
    public static let currentVersion = 4
    /// File name extension, without the dot.
    public static let fileExtension = "planetsystem"
    /// Uniform type identifier apps declare for the extension (conforms to public.json).
    public static let typeIdentifier = "se.wannheden.planetgen.system"

    /// Always `formatIdentifier`.
    public var format: String
    /// Version the file was written as.
    public var version: Int
    /// The system.
    public var system: PlanetSystem

    /// Each file is written with the lowest version that holds it, so older
    /// readers keep opening what they can show: flat systems as version 1
    /// (byte-compatible with 0.7), moons or pairs (#26) as version 2, and
    /// systems with a black hole (#39) as version 3, and systems around a
    /// neutron star (#75) a close binary (#113) or a nebula (#73) as version 4. Older readers reject newer versions
    /// instead of silently showing the companion or pulsar as a lone star.
    public init(system: PlanetSystem) {
        format = Self.formatIdentifier
        version = system.neutronStar != nil || system.closeBinary != nil || system.nebula != nil || system.starWind != nil || system.protoplanetaryDisk != nil || !system.comets.isEmpty ? 4 : system.blackHole != nil ? 3 : (system.isHierarchical ? 2 : 1)
        self.system = system
    }

    /// Reads a `.planetsystem` file of any supported version.
    /// - Throws: `PlanetDocument.LoadError`; an invalid hierarchy is reported as `.invalid`.
    public static func decode(_ data: Data) throws -> PlanetSystemDocument {
        struct Header: Decodable { let format: String?; let version: Int? }
        let header: Header
        do { header = try JSONDecoder().decode(Header.self, from: data) }
        catch { throw PlanetDocument.LoadError.invalid("not JSON (\(error.localizedDescription))") }
        guard let f = header.format, f == formatIdentifier else {
            throw PlanetDocument.LoadError.notAPlanetFile(header.format ?? "missing")
        }
        guard let version = header.version, version >= 1 else { throw PlanetDocument.LoadError.invalid("missing version") }
        guard version <= currentVersion else { throw PlanetDocument.LoadError.unsupportedVersion(version) }
        do {
            let doc = try JSONDecoder().decode(PlanetSystemDocument.self, from: data)
            // Version 1 has no hierarchy keys, so it decodes as a flat version-2 system.
            if doc.system.isHierarchical {
                do { try doc.system.validateHierarchy() }
                catch let e as HierarchyError { throw PlanetDocument.LoadError.invalid("hierarchy: \(e.code)") }
            }
            if doc.system.blackHole != nil && version < 3 {
                throw PlanetDocument.LoadError.invalid("blackHole needs version 3")
            }
            if doc.system.neutronStar != nil && version < 4 {
                throw PlanetDocument.LoadError.invalid("neutronStar needs version 4")
            }
            if doc.system.closeBinary != nil && version < 4 {
                throw PlanetDocument.LoadError.invalid("closeBinary needs version 4")
            }
            if !doc.system.comets.isEmpty && version < 4 {
                throw PlanetDocument.LoadError.invalid("comets need version 4")
            }
            if doc.system.protoplanetaryDisk != nil && version < 4 {
                throw PlanetDocument.LoadError.invalid("protoplanetaryDisk needs version 4")
            }
            if doc.system.starWind != nil && version < 4 {
                throw PlanetDocument.LoadError.invalid("starWind needs version 4")
            }
            if doc.system.nebula != nil && version < 4 {
                throw PlanetDocument.LoadError.invalid("nebula needs version 4")
            }
            return PlanetSystemDocument(system: doc.system)
        } catch let error as DecodingError {
            throw PlanetDocument.LoadError.invalid(PlanetDocument.describe(error))
        }
    }

    /// Pretty-printed JSON with sorted keys, at the document's `version`.
    public func encoded() throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try enc.encode(self)
    }

    /// Reads a `.planetsystem` file.
    public static func read(from url: URL) throws -> PlanetSystemDocument { try decode(Data(contentsOf: url)) }

    /// Writes atomically.
    public func write(to url: URL) throws { try encoded().write(to: url, options: .atomic) }
}

public extension PlanetDocument {
    /// Uniform type identifier apps declare for `.planet` (conforms to public.json).
    static let typeIdentifier = "se.wannheden.planetgen.planet"

    /// Reads a `.planet` file.
    static func read(from url: URL) throws -> PlanetDocument { try decode(Data(contentsOf: url)) }

    /// Writes atomically.
    func write(to url: URL) throws { try encoded().write(to: url, options: .atomic) }
}
