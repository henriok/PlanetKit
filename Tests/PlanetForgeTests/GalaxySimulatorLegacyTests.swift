import Foundation
import Testing
import PlanetCore
@testable import PlanetForge

/// #94 step 3: Galaxy Simulator's schema_version 1 files convert to
/// `PlanetSystem` without losing a value, and the result round-trips.
@Suite struct GalaxySimulatorLegacyTests {
    static func fixture() throws -> Data {
        let url = try #require(Bundle.module.url(forResource: "galaxysimulator-sol", withExtension: "json", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    static func raw() throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: fixture()) as? [String: Any])
    }

    static func sol() throws -> PlanetSystem { try GalaxySimulatorLegacy.system(from: fixture()) }

    static func close(_ a: Double, _ b: Double) -> Bool { abs(a - b) <= 1e-6 * max(1, abs(b)) }
    static func close(_ a: Float, _ b: Any?) -> Bool { close(Double(a), (b as? NSNumber)?.doubleValue ?? .nan) }
    static func rgb(_ c: SIMD3<Float>?, _ v: Any?) -> Bool {
        guard let c, let a = v as? [NSNumber], a.count == 3 else { return false }
        return (0..<3).allSatisfy { close(Double(c[$0]), a[$0].doubleValue) }
    }
}
