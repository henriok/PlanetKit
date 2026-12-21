import Foundation
import Testing
import PlanetCore
@testable import PlanetForge

/// Every value in Galaxy Simulator's sol.json is found in the converted system.
extension GalaxySimulatorLegacyTests {
    @Test func starAndSystemValues() throws {
        let raw = try Self.raw(), s = try Self.sol()
        let star = try #require(raw["star"] as? [String: Any])
        #expect(s.id == raw["id"] as? String)
        #expect(s.name == raw["name"] as? String)
        #expect(s.starName == star["name"] as? String)
        #expect(s.starId == PlanetSystem.solStarId)
        #expect(s.extensions["galaxySimulator.catalogId"] == .string("sun"))
        #expect(s.extensions["galaxySimulator.renderIndex"] == .int(0))
        #expect(s.spectralClass == star["spectral_class"] as? String)
        #expect(Self.close(s.starTemperatureK, star["teff_k"]))
        #expect(Self.close(s.starRadiusSolar, (star["radius_solar"] as! NSNumber).doubleValue))
        #expect(Self.close(s.starLuminositySolar, (star["luminosity_solar"] as! NSNumber).doubleValue))
        let pole = try #require(star["north_pole"] as? [String: NSNumber])
        #expect(s.starNorthPole == CelestialPole(raDeg: pole["ra_deg"]!.doubleValue, decDeg: pole["dec_deg"]!.doubleValue))
        guard case let .array(col)? = s.extensions["galaxySimulator.starColor"] else { Issue.record("star colour"); return }
        #expect(col.compactMap(\.number) == (star["color"] as! [NSNumber]).map(\.doubleValue))
    }

    @Test func planetFactsAndLook() throws {
        let raw = try Self.raw(), s = try Self.sol()
        let planets = try #require(raw["planets"] as? [[String: Any]])
        #expect(s.bodies.filter { $0.parentId == nil }.map(\.id) == planets.map { $0["id"] as! String })
        for p in planets {
            let id = p["id"] as! String
            let b = try #require(s.bodies.first { $0.id == id })
            func num(_ k: String) -> Double? { (p[k] as? NSNumber)?.doubleValue }
            #expect(b.spec.name == p["name"] as? String)
            #expect(b.spec.fab.description == p["fab"] as? String)
            #expect(Self.close(b.orbitAU, num("semi_major_axis_au")!))
            #expect(Self.close(b.eccentricity, num("eccentricity")!))
            #expect(Self.close(b.inclinationDeg, num("inclination_deg")!))
            #expect(Self.close(b.phase * 180 / .pi, num("mean_anomaly_deg")!))
            #expect(Self.close(b.spec.radiusKm, num("radius_earth")! * 6371))
            #expect(Self.close(b.massKg! / Units.earthMassKg, num("mass_earth")!))
            #expect(Self.close(Double(b.spec.axialTiltDeg), min(num("axial_tilt_deg")!, 180)))
            #expect(b.rotationHours == num("rotation_hours"))
            #expect(b.description == p["description"] as? String)
            if let pole = p["north_pole"] as? [String: NSNumber] {
                #expect(b.northPole == CelestialPole(raDeg: pole["ra_deg"]!.doubleValue, decDeg: pole["dec_deg"]!.doubleValue))
            } else { #expect(b.northPole == nil) }
            if let a = p["atmosphere"] as? [String: Any] {
                #expect(Self.rgb(b.spec.atmosphereColor, a["color"]))
                #expect(Self.close(b.spec.atmosphereDensity,
                                   (a["thickness"] as? NSNumber).map { NSNumber(value: GalaxySimulatorLegacy.atmosphereDensity(thickness: $0.floatValue)) }))
                if let t = a["thickness"] as? NSNumber, case .double(let v)? = b.extensions["galaxySimulator.atmosphereThickness"] {
                    #expect(abs(v - t.doubleValue) < 1e-6)
                } else if a["thickness"] != nil { Issue.record("thickness not kept in extensions") }
                if a["cloud_cover"] != nil { #expect(Self.close(b.spec.cloudCoverage, a["cloud_cover"])) }
                if a["cloud_color"] != nil { #expect(Self.rgb(b.spec.cloudColor, a["cloud_color"])) }
            }
            if let r = p["rings"] as? [String: Any] {
                #expect(b.spec.hasRings)
                #expect(Self.close(b.spec.ringInnerRadii, r["inner_radius"]))
                #expect(Self.close(b.spec.ringOuterRadii, r["outer_radius"]))
                #expect(Self.rgb(b.spec.ringColor, r["color"]))
                #expect(Self.close(b.spec.ringOpacity ?? .nan, r["opacity"]))
                #expect(b.spec.ringGaps == (r["gaps"] as! [[NSNumber]]).map { $0.map(\.floatValue) })
                #expect(b.spec.ringNote == r["note"] as? String)
            }
            if let bd = p["bands"] as? [String: Any] {
                #expect(b.spec.bandCount == bd["count"] as? Int)
                #expect(Self.close(b.spec.bandTurbulence ?? .nan, bd["turbulence"]))
                let cols = bd["colors"] as! [Any]
                #expect(b.spec.bandColors?.count == cols.count)
                for (c, v) in zip(b.spec.bandColors ?? [], cols) { #expect(Self.rgb(c, v)) }
            }
        }
    }
}
