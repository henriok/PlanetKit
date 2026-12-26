import Foundation
import PlanetCore

/// One-shot migration of Galaxy Simulator's retired system files
/// (`data/systems/*.json`, schema_version 1) to `PlanetSystem` (#94), so
/// Galaxy Simulator can convert its files once and PlanetGen can open old ones.
///
/// Every value is kept, typed: facts on the body (`rotationHours`,
/// `northPole`, `description`, `massKg`), look in the spec (colours, bands,
/// rings, roughness) and the authored surface as `PlanetSpec.features`.
/// Values that are derived (`period_days`, `type`, `eq_temp_k`) are dropped,
/// as are `render_index` and `sea_level`, which go to `extensions`.
///
/// Seeds: a stored `surface.seed` is used as is; otherwise the body's seed is
/// derived from the star id and body id (`PlanetSeed`), as the render
/// contract does. Moons get a FAB code from `PlanetForge.classify` with a
/// seed derived from the moon's id.
///
/// Longitude: Galaxy Simulator's longitudes are positive east with 0 on its
/// own prime meridian; they are copied unchanged into the PlanetKit planet
/// frame (`GeoCoordinate`).
public enum GalaxySimulatorLegacy {
    /// Why a legacy Galaxy Simulator file could not be migrated.
    public enum MigrationError: Error, Equatable {
        /// The file's schema version is not one this migration knows.
        case unsupportedSchema(Int)
        /// A body's FAB code does not parse.
        case invalidFAB(body: String, code: String)
        /// The data is not JSON in the legacy layout; the message says where it failed.
        case notJSON(String)
    }

    /// Converts a legacy Galaxy Simulator system file into a `PlanetSystem`.
    /// - Throws: `MigrationError` when the file cannot be read or holds an invalid body.
    public static func system(from data: Data) throws -> PlanetSystem {
        let file: GSLegacyFile
        do { file = try JSONDecoder().decode(GSLegacyFile.self, from: data) }
        catch { throw MigrationError.notJSON(String(describing: error)) }
        if let v = file.schema_version, v != 1 { throw MigrationError.unsupportedSchema(v) }
        let st = file.star
        // Galaxy Simulator's Sun is catalogue "sun"; PlanetKit's Sol is "Sol" (#23).
        let starId = st.catalog_id == "sun" ? PlanetSystem.solStarId : st.catalog_id
        var sys = PlanetSystem(name: file.name ?? st.name ?? "System", starId: starId,
                               starTemperatureK: Float(st.teff_k ?? 5772), starRadiusSolar: st.radius_solar ?? 1,
                               starLuminositySolar: st.luminosity_solar ?? 1, starMassSolar: st.mass_solar ?? 1,
                               spectralClass: st.spectral_class, bodies: [])
        sys.id = file.id
        sys.starName = st.name
        sys.starNorthPole = st.north_pole.map { CelestialPole(raDeg: $0.ra_deg, decDeg: $0.dec_deg) }
        if let ri = st.render_index { sys.extensions["galaxySimulator.renderIndex"] = .int(Int64(ri)) }
        if let c = st.color { sys.extensions["galaxySimulator.starColor"] = .array(c.map { .double($0) }) }
        if let cid = st.catalog_id, cid != starId { sys.extensions["galaxySimulator.catalogId"] = .string(cid) }

        let star = StarInput(id: starId ?? sys.name, teffK: Double(sys.starTemperatureK),
                             luminositySolar: sys.starLuminositySolar, massSolar: sys.starMassSolar,
                             spectralClass: st.spectral_class)
        for p in file.planets ?? [] {
            let body = try planet(p, starId: starId)
            sys.bodies.append(body)
            for m in p.moons ?? [] { sys.bodies.append(moon(m, host: body, starId: starId, star: star)) }
        }
        return sys
    }

    static func planet(_ p: GSPlanet, starId: String?) throws -> SystemBody {
        guard let fab = FABCode(p.fab) else { throw MigrationError.invalidFAB(body: p.id, code: p.fab) }
        let seed = p.surface?.seed ?? PlanetSeed.derive(starId: starId ?? "", bodyId: p.id)
        let facts = BodyFacts(id: p.id, name: p.name ?? p.id, fab: fab, orbitAU: p.semi_major_axis_au ?? 1,
                              radiusKm: p.radius_earth.map { $0 * earthRadiusKm },
                              axialTiltDeg: p.axial_tilt_deg,
                              rings: p.rings.map { r in .radii(inner: r.inner_radius ?? 1.3, outer: r.outer_radius ?? 2.3) },
                              seed: seed,
                              phase: (p.mean_anomaly_deg ?? 0) * .pi / 180, inclinationDeg: p.inclination_deg ?? 0,
                              eccentricity: p.eccentricity ?? 0)
        var b = RenderContract.body(facts, starId: starId)
        b.massKg = p.mass_earth.map { $0 * Units.earthMassKg }
        b.rotationHours = p.rotation_hours
        b.northPole = p.north_pole.map { CelestialPole(raDeg: $0.ra_deg, decDeg: $0.dec_deg) }
        b.description = p.description
        apply(p, to: &b.spec, extensions: &b.extensions)
        return b
    }

    static func apply(_ p: GSPlanet, to s: inout PlanetSpec, extensions ext: inout [String: JSONValue]) {
        if let a = p.atmosphere {
            if let c = a.color?.rgb { s.atmosphereColor = c }
            if let t = a.thickness {
                // Galaxy Simulator's thickness is a visual scale (Venus 1, Earth 0.6,
                // Mars 0.2); PlanetKit's density is Earth = 1. Squared, it matches the
                // catalogue (Mars 0.11, Venus 2.8). The original stays in extensions.
                s.atmosphereDensity = atmosphereDensity(thickness: t)
                ext["galaxySimulator.atmosphereThickness"] = .double(Double(t))
            }
            if let c = a.cloud_cover { s.cloudCoverage = c }
            if let c = a.cloud_color?.rgb { s.cloudColor = c }
        } else if s.fab.atmosphere == "C" {
            s.atmosphereDensity = 0
        }
        if let sf = p.surface {
            if let o = sf.ocean_fraction { s.waterCoverage = o }
            if let r = sf.roughness { s.roughness = r }
            if let c = sf.craters { s.craterDensity = c }
            if let v = sf.sea_level { ext["galaxySimulator.seaLevel"] = .double(Double(v)) }
            if let pal = sf.palette {
                if let c = pal.low?.rgb { s.rockColor = c }
                if let c = pal.high?.rgb { s.highlandColor = c }
                if let c = pal.ocean_deep?.rgb { s.oceanColor = c }
                if let c = pal.ocean_shallow?.rgb { s.shallowOceanColor = c }
            }
            if let ic = sf.ice_caps {
                s.features.append(PlanetFeature(id: "ice-caps", kind: .iceCap, name: "Ice caps", note: ic.note,
                                                color: ic.color?.rgb, latitudeDeg: ic.lat))
                // Area above the cap latitude, so hosts reading only iceCoverage agree.
                if let lat = ic.lat { s.iceCoverage = Float(1 - sin(min(abs(lat), 90) * .pi / 180)) }
            } else {
                // Galaxy Simulator draws no caps without `ice_caps`; the preset's
                // ice (an all-ice DCA, for example) would hide the authored surface.
                s.iceCoverage = 0
            }
            for c in sf.continents ?? [] {
                s.features.append(PlanetFeature(id: uniqueId(c.name, in: s.features), kind: .landmass, name: c.name, note: c.note,
                                                shape: .init(blobs: c.blobs), elevation: c.elevation))
            }
            for r in sf.ranges ?? [] {
                s.features.append(PlanetFeature(id: uniqueId(r.name, in: s.features), kind: .range, name: r.name, note: r.note,
                                                shape: .init(path: r.points), height: r.height, widthDeg: r.width_deg))
            }
            for r in sf.regions ?? [] {
                s.features.append(PlanetFeature(id: uniqueId(r.name, in: s.features), kind: .region, name: r.name, note: r.note,
                                                shape: .init(center: [r.lat, r.lon], extentDeg: r.extent_deg), biome: r.biome))
            }
        }
        if let bd = p.bands {
            s.bandCount = bd.count
            let cols = (bd.colors ?? []).compactMap(\.rgb)
            if !cols.isEmpty { s.bandColors = cols }
            s.bandTurbulence = bd.turbulence
            for st in bd.storms ?? [] {
                s.features.append(PlanetFeature(id: uniqueId(st.name, in: s.features), kind: .storm, name: st.name, note: st.note,
                                                shape: .init(center: [st.lat, st.lon], extentDeg: st.size_deg),
                                                color: st.color?.rgb))
            }
        }
        if let r = p.rings {
            s.ringColor = r.color?.rgb
            s.ringOpacity = r.opacity
            s.ringGaps = r.gaps
            s.ringNote = r.note
        }
    }

    static func moon(_ m: GSMoon, host: SystemBody, starId: String?, star: StarInput) -> SystemBody {
        let id = SystemBody.slug(m.name)
        let seed = PlanetSeed.derive(starId: starId ?? "", bodyId: id)
        let rEarth = (m.radius_km ?? 1000) / earthRadiusKm
        let au = host.orbitAU
        // Equilibrium temperature at the host's distance (zero albedo): 278.6 K · L^¼ / √a.
        let teq = 278.6 * pow(star.luminositySolar, 0.25) / max(au, 1e-3).squareRoot()
        // A catalogue moon (Sol's Moon, Io, Titan ...) keeps its catalogue code.
        let fab = (starId == PlanetSystem.solStarId ? Catalogue.entry(named: m.name)?.code : nil)
            ?? PlanetForge.classify(radiusEarth: rEarth, massEarth: nil, equilibriumK: teq, orbitAU: au, star: star, seed: seed)
        let facts = BodyFacts(id: id, name: m.name, fab: fab, orbitAU: 0, radiusKm: m.radius_km, seed: seed)
        var b = RenderContract.body(facts, starId: starId)
        b.parentId = host.id
        b.orbitKm = m.distance_km
        b.orbitAU = 0
        if let c = m.color?.rgb { b.spec.rockColor = c }
        return b
    }

    static let earthRadiusKm = 6371.0

    /// PlanetKit atmosphere density (Earth = 1) for a Galaxy Simulator
    /// `atmosphere.thickness` (Earth = 0.6).
    public static func atmosphereDensity(thickness t: Float) -> Float {
        let r = max(t, 0) / 0.6
        return min(r * r, 10)
    }

    static func uniqueId(_ name: String, in features: [PlanetFeature]) -> String {
        let base = SystemBody.slug(name)
        var id = base, n = 2
        while features.contains(where: { $0.id == id }) { id = "\(base)-\(n)"; n += 1 }
        return id
    }
}
