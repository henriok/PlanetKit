import Foundation
import Testing
import PlanetCore
@testable import PlanetForge

/// Surfaces, features and moons of sol.json.
extension GalaxySimulatorLegacyTests {
    @Test func surfaceAndFeatures() throws {
        let raw = try Self.raw(), s = try Self.sol()
        for p in try #require(raw["planets"] as? [[String: Any]]) {
            let b = try #require(s.bodies.first { $0.id == p["id"] as? String })
            var expected = 0
            if let sf = p["surface"] as? [String: Any] {
                #expect(b.spec.seed == (sf["seed"] as! NSNumber).uint64Value)
                #expect(Self.close(b.spec.roughness ?? .nan, sf["roughness"]))
                #expect(Self.close(b.spec.craterDensity, sf["craters"]))
                if sf["ocean_fraction"] != nil { #expect(Self.close(b.spec.waterCoverage, sf["ocean_fraction"])) }
                if let v = sf["sea_level"] as? NSNumber {
                    #expect(b.extensions["galaxySimulator.seaLevel"]?.number == v.doubleValue)
                }
                if let pal = sf["palette"] as? [String: Any] {
                    #expect(Self.rgb(b.spec.rockColor, pal["low"]))
                    #expect(Self.rgb(b.spec.highlandColor, pal["high"]))
                    if pal["ocean_deep"] != nil { #expect(Self.rgb(b.spec.oceanColor, pal["ocean_deep"])) }
                    if pal["ocean_shallow"] != nil { #expect(Self.rgb(b.spec.shallowOceanColor, pal["ocean_shallow"])) }
                }
                if let ic = sf["ice_caps"] as? [String: Any] {
                    expected += 1
                    let f = try #require(b.spec.features.first { $0.kind == .iceCap })
                    #expect(f.latitudeDeg == (ic["lat"] as? NSNumber)?.doubleValue)
                    #expect(Self.rgb(f.color, ic["color"]))
                    #expect(f.note == ic["note"] as? String)
                }
                for c in sf["continents"] as? [[String: Any]] ?? [] {
                    expected += 1
                    let f = try #require(b.spec.features.first { $0.kind == .landmass && $0.name == c["name"] as? String })
                    #expect(f.elevation == (c["elevation"] as? NSNumber)?.doubleValue)
                    #expect(f.note == c["note"] as? String)
                    #expect(f.shape.blobs == (c["blobs"] as? [[NSNumber]])?.map { $0.map(\.doubleValue) })
                }
                for r in sf["ranges"] as? [[String: Any]] ?? [] {
                    expected += 1
                    let f = try #require(b.spec.features.first { $0.kind == .range && $0.name == r["name"] as? String })
                    #expect(f.height == (r["height"] as? NSNumber)?.doubleValue)
                    #expect(f.widthDeg == (r["width_deg"] as? NSNumber)?.doubleValue)
                    #expect(f.note == r["note"] as? String)
                    #expect(f.shape.path == (r["points"] as? [[NSNumber]])?.map { $0.map(\.doubleValue) })
                }
                for r in sf["regions"] as? [[String: Any]] ?? [] {
                    expected += 1
                    let f = try #require(b.spec.features.first { $0.kind == .region && $0.name == r["name"] as? String })
                    #expect(f.biome == r["biome"] as? String)
                    #expect(f.shape.center == [(r["lat"] as! NSNumber).doubleValue, (r["lon"] as! NSNumber).doubleValue])
                    #expect(f.shape.extentDeg == (r["extent_deg"] as? NSNumber)?.doubleValue)
                    #expect(f.note == r["note"] as? String)
                }
            }
            for st in (p["bands"] as? [String: Any])?["storms"] as? [[String: Any]] ?? [] {
                expected += 1
                let f = try #require(b.spec.features.first { $0.kind == .storm && $0.name == st["name"] as? String })
                #expect(f.shape.center == [(st["lat"] as! NSNumber).doubleValue, (st["lon"] as! NSNumber).doubleValue])
                #expect(f.shape.extentDeg == (st["size_deg"] as? NSNumber)?.doubleValue)
                #expect(Self.rgb(f.color, st["color"]))
                #expect(f.note == st["note"] as? String)
            }
            #expect(b.spec.features.count == expected)
            #expect(Set(b.spec.features.map(\.id)).count == expected)
        }
    }

    @Test func moonsBecomeChildBodies() throws {
        let raw = try Self.raw(), s = try Self.sol()
        var total = 0
        for p in try #require(raw["planets"] as? [[String: Any]]) {
            let host = p["id"] as! String
            for m in p["moons"] as? [[String: Any]] ?? [] {
                total += 1
                let b = try #require(s.bodies.first { $0.parentId == host && $0.spec.name == m["name"] as? String })
                #expect(b.orbitKm == (m["distance_km"] as? NSNumber)?.doubleValue)
                #expect(b.spec.radiusKm == (m["radius_km"] as? NSNumber)?.doubleValue)
                #expect(Self.rgb(b.spec.rockColor, m["color"]))
                #expect(b.spec.seed == PlanetSeed.derive(starId: "Sol", bodyId: b.id))
            }
        }
        #expect(s.bodies.filter { $0.parentId != nil }.count == total)
        // The converted hierarchy is valid.
        try s.validateHierarchy()
    }

    @Test func rejectsOtherSchemas() {
        #expect(throws: GalaxySimulatorLegacy.MigrationError.unsupportedSchema(2)) {
            try GalaxySimulatorLegacy.system(from: Data(#"{"schema_version":2,"star":{},"planets":[]}"#.utf8))
        }
        #expect(throws: GalaxySimulatorLegacy.MigrationError.invalidFAB(body: "x", code: "ZZZ")) {
            try GalaxySimulatorLegacy.system(from: Data(#"{"schema_version":1,"star":{},"planets":[{"id":"x","fab":"ZZZ"}]}"#.utf8))
        }
    }
}
