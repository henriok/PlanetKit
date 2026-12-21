import Foundation
import Testing
import PlanetCore
@testable import PlanetForge

/// The converted system survives `.planetsystem` encode/decode unchanged, and
/// an edit to one body changes only that body.
extension GalaxySimulatorLegacyTests {
    static func roundTrip(_ s: PlanetSystem) throws -> PlanetSystem {
        try PlanetSystemDocument.decode(PlanetSystemDocument(system: s).encoded()).system
    }

    @Test func convertedSolRoundTripsLosslessly() throws {
        let s = try Self.sol()
        let back = try Self.roundTrip(s)
        #expect(back == s)
        // Byte-stable: writing the read-back system gives the same file.
        #expect(try PlanetSystemDocument(system: back).encoded() == PlanetSystemDocument(system: s).encoded())
        #expect(PlanetSystemDocument(system: s).version == 2)   // moons make it hierarchical
    }

    @Test func seedsAreBitExact() throws {
        var s = try Self.sol()
        let extremes: [UInt64] = [0, 1, UInt64(Int64.max), UInt64(Int64.max) + 1, 0x9E37_79B9_7F4A_7C15,
                                  UInt64.max - 1, UInt64.max]
        for (i, seed) in extremes.enumerated() { s.bodies[i].spec.seed = seed }
        let back = try Self.roundTrip(s)
        for (i, seed) in extremes.enumerated() { #expect(back.bodies[i].spec.seed == seed) }
        // Every other body's seed, derived or stored, is unchanged too.
        #expect(back.bodies.map(\.spec.seed) == s.bodies.map(\.spec.seed))
        // The JSON holds the exact decimal, not a rounded double.
        let json = String(decoding: try PlanetSystemDocument(system: s).encoded(), as: UTF8.self)
        #expect(json.contains("18446744073709551615"))
        #expect(json.contains("9223372036854775808"))
    }

    @Test func editOneBodyChangesOnlyThatBody() throws {
        let s = try Self.sol()
        var edited = try Self.roundTrip(s)
        let i = try #require(edited.bodies.firstIndex { $0.id == "mars" })
        edited.bodies[i].description = "Röd öken."
        edited.bodies[i].spec.features.removeAll { $0.kind == .iceCap }
        let back = try Self.roundTrip(edited)
        for (a, b) in zip(back.bodies, s.bodies) {
            if a.id == "mars" { #expect(a != b); #expect(a.description == "Röd öken.") } else { #expect(a == b) }
        }
        #expect(back.id == s.id && back.starName == s.starName && back.extensions == s.extensions)
    }

    @Test func extensionsKeepAnyJSON() throws {
        var s = PlanetSystem(name: "X", bodies: [])
        let value: JSONValue = .object(["n": .null, "b": .bool(true), "i": .int(-7), "u": .uint(.max),
                                        "d": .double(0.25), "s": .string("å"), "a": .array([.int(1), .string("x")])])
        s.extensions["app.state"] = value
        let back = try Self.roundTrip(s)
        #expect(back.extensions["app.state"] == value)
    }

    @Test func oldFilesStayByteIdentical() throws {
        // Systems without the new fields write exactly the keys they did before.
        let doc = PlanetSystemDocument(system: .sol)
        let json = String(decoding: try doc.encoded(), as: UTF8.self)
        for key in ["\"features\"", "\"extensions\"", "\"starName\"", "\"rotationHours\"", "\"northPole\"",
                    "\"bandColors\"", "\"ringGaps\"", "\"description\""] {
            #expect(!json.contains(key), "\(key) written for a plain system")
        }
        #expect(doc.version == 1)
    }
}
