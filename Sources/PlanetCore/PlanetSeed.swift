import Foundation

/// Canonical seeds shared by PlanetKit, PlanetGen and Galaxy Simulator.
///
/// The same star id and body id give the same seed on every machine, launch
/// and Swift version, so every host renders the same continents. Sol's
/// planets follow the same rule with star id `"Sol"` (`PlanetSystem.solStarId`).
public enum PlanetSeed {
    /// Current derivation recipe. A new recipe gets a new version; old
    /// versions stay available so saved systems keep their look.
    public static let currentVersion: UInt64 = 1

    /// Seed for a body in a catalogued system.
    ///
    /// Version 1 is FNV-1a 64 of `"<starId>/<bodyId>"`, the hash Galaxy
    /// Simulator already uses for survey files and curated exoplanets.
    public static func derive(starId: String, bodyId: String, version: UInt64 = currentVersion) -> UInt64 {
        precondition(version == 1, "Unknown PlanetSeed version \(version)")
        return fnv1a("\(starId)/\(bodyId)")
    }

    /// Seed for a star's generated system (`PlanetForge`):
    /// FNV-1a 64 of `"<starId>#v<version>"`.
    public static func system(starId: String, version: UInt64) -> UInt64 {
        fnv1a("\(starId)#v\(version)")
    }

    /// FNV-1a 64-bit hash of the UTF-8 bytes.
    public static func fnv1a(_ text: String) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
        return hash
    }
}
