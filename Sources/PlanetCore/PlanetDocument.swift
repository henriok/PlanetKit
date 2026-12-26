import Foundation

/// On-disk planet file: a versioned envelope around `PlanetSpec`.
///
/// ```json
/// { "format": "planetgen.planet", "version": 1, "spec": { "fab": "FAC", "seed": 24301, ... } }
/// ```
///
/// Compatibility rules:
/// - Readers accept every version up to `currentVersion` and migrate older ones.
/// - Newer versions are rejected, since fields may have changed meaning.
/// - Missing spec fields take the FAB preset's value, so adding a field does
///   not require a version bump. Bump the version only when a field changes
///   meaning, unit or is removed, and add a migration step.
/// - Unknown fields are ignored.
public struct PlanetDocument: Codable, Sendable, Equatable {
    /// Value of the `format` key.
    public static let formatIdentifier = "planetgen.planet"
    /// Identifiers written by earlier releases (PlanGen3), still read.
    public static let legacyFormatIdentifiers: Set<String> = ["plangen3.planet"]
    /// Version written by `encoded()`.
    public static let currentVersion = 1
    /// File name extension, without the dot.
    public static let fileExtension = "planet"

    /// Always `formatIdentifier`.
    public var format: String
    /// Version the file was written as.
    public var version: Int
    /// The planet.
    public var spec: PlanetSpec

    /// A current-version document for `spec`.
    public init(spec: PlanetSpec) {
        format = Self.formatIdentifier
        version = Self.currentVersion
        self.spec = spec
    }

    /// Why a `.planet` file could not be opened.
    public enum LoadError: Error, Equatable, CustomStringConvertible {
        /// The data is not a planet file; the message says why.
        case notAPlanetFile(String)
        /// Written by a newer PlanetKit.
        case unsupportedVersion(Int)
        /// A required value is missing or wrong; the message names it.
        case invalid(String)

        public var description: String {
            switch self {
            case .notAPlanetFile(let f): "Not a planet file (format \"\(f)\")."
            case .unsupportedVersion(let v): "Planet file version \(v) is newer than this app supports (\(PlanetDocument.currentVersion))."
            case .invalid(let reason): "Invalid planet file: \(reason)"
            }
        }
    }

    /// Reads a `.planet` file.
    /// - Throws: `LoadError`.
    public static func decode(_ data: Data) throws -> PlanetDocument {
        struct Header: Decodable { let format: String?; let version: Int? }
        let header: Header
        do { header = try JSONDecoder().decode(Header.self, from: data) }
        catch { throw LoadError.invalid("not JSON (\(error.localizedDescription))") }
        guard let f = header.format, f == formatIdentifier || legacyFormatIdentifiers.contains(f) else { throw LoadError.notAPlanetFile(header.format ?? "missing") }
        guard let version = header.version, version >= 1 else { throw LoadError.invalid("missing version") }
        guard version <= currentVersion else { throw LoadError.unsupportedVersion(version) }
        do {
            var doc = try JSONDecoder().decode(PlanetDocument.self, from: data)
            doc.version = currentVersion // migrations from older versions go here
            return doc
        } catch let error as DecodingError {
            throw LoadError.invalid(describe(error))
        }
    }

    /// Pretty-printed JSON with sorted keys, as the current version.
    public func encoded() throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try enc.encode(self)
    }

    static func describe(_ error: DecodingError) -> String {
        func path(_ c: DecodingError.Context) -> String { c.codingPath.map(\.stringValue).joined(separator: ".") }
        switch error {
        case .dataCorrupted(let c): return "\(path(c)): \(c.debugDescription)"
        case .keyNotFound(let k, let c): return "\(path(c)).\(k.stringValue) is missing"
        case .typeMismatch(_, let c), .valueNotFound(_, let c): return "\(path(c)): \(c.debugDescription)"
        @unknown default: return "\(error)"
        }
    }
}
