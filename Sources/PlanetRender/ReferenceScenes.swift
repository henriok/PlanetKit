import CoreGraphics
import Foundation
import Metal
import PlanetCore

/// A fixed matrix of reference views (#91): one per preset family, with a
/// frozen clock and camera, so the same build always draws the same image.
/// Golden-image tests compare against these; `planet-shots GALLERY=1`
/// writes them as a browsable gallery.
@MainActor
@_spi(Diagnostics) public struct ReferenceScene: Sendable, Identifiable {
    public enum Group: String, Sendable, CaseIterable {
        case planets, stars, exotic, systems
    }

    public let id: String
    public let title: String
    public let group: Group
    let render: @MainActor @Sendable (MTLDevice, Int, Int) throws -> CGImage

    public func image(device: MTLDevice, width: Int, height: Int) throws -> CGImage {
        try render(device, width, height)
    }

    /// Every reference view, in gallery order.
    public static var all: [ReferenceScene] { planets + stars + exotic + systems }

    // MARK: Planets

    static var planets: [ReferenceScene] {
        func planet(_ id: String, _ title: String, fab: String, body: String? = nil, altitude: Double = 1.3,
                    yaw: Double = 0.9, pitch: Double = 0.2, rings: Bool = false, weatherDays: Double? = nil,
                    detail: SurfaceDetail = .full) -> ReferenceScene {
            ReferenceScene(id: id, title: title, group: .planets) { device, w, h in
                var spec = body.flatMap { Catalogue.entry(named: $0)?.spec() } ?? PlanetSpec.preset(FABCode(fab)!, seed: 0x5EED)
                if rings { spec.hasRings = true; spec.axialTiltDeg = 18 }
                let r = try PlanetRenderer(device: device, spec: spec, globalFieldResolution: 128, globalLayerSynchronous: true)
                r.presentation = .off
                r.spinSpeed = 0
                r.adaptiveDetail = false
                r.weatherDays = weatherDays
                r.surfaceDetail = detail
                try r.prepareOffscreen()
                r.camera.altitude = altitude; r.camera.yaw = yaw; r.camera.pitch = pitch
                return try r.captureImage(width: w, height: h, maxFrames: 120)
            }
        }
        return [
            planet("planet-earthlike", "Earth-like (FAC)", fab: "FAC"),
            planet("planet-earthlike-night", "Earth-like at night (FAC)", fab: "FAC", yaw: 3.6, pitch: 0.25),
            planet("planet-earthlike-weather", "Earth-like, weather after 5 days (FAC)", fab: "FAC", weatherDays: 5),
            planet("planet-earthlike-night-low", "Earth-like at night, low detail (FAC)", fab: "FAC", yaw: 3.6,
                   pitch: 0.25, detail: .low),
            planet("planet-airless", "Airless rock (ACA)", fab: "ACA", yaw: 1.2),
            planet("planet-jupiter", "Jupiter-like (TFA)", fab: "TFA", altitude: 1.4, pitch: 0.1),
            planet("planet-saturn", "Ringed giant (SFA)", fab: "SFA", altitude: 3.5, pitch: 0.35, rings: true),
            planet("planet-ice-giant", "Ice giant (VFA)", fab: "VFA", altitude: 1.4, yaw: 2.2, pitch: 0.1),
            planet("planet-magma", "Magma ocean (NEA)", fab: "NEA", yaw: 2.2),
            planet("planet-mars", "Mars", fab: "EBA", body: "Mars"),
            planet("planet-io", "Io", fab: "ACA", body: "Io"),
            planet("planet-moon", "Moon", fab: "ACA", body: "Moon", yaw: 1.2)
        ]
    }

    // MARK: Stars

    static var stars: [ReferenceScene] {
        func star(_ id: String, _ title: String, system: PlanetSystem? = nil, kelvin: Float = 5772,
                  radiusSolar: Double = 1, style: StarRenderStyle = .cinematic, rotation: Double = 0,
                  pitch: Double? = nil, time: Double = 12) -> ReferenceScene {
            ReferenceScene(id: id, title: title, group: .stars) { device, w, h in
                let s = try StarSurfaceRenderer(device: device)
                s.style = style
                if let system {
                    s.apply(system)
                } else {
                    s.temperatureK = kelvin
                    s.surface = .typical(temperatureK: kelvin, radiusSolar: radiusSolar, seed: 7)
                }
                s.surface.rotationFraction = rotation
                if let pitch { s.camera.pitch = pitch }
                s.time = time
                return try s.capture(width: w, height: h)
            }
        }
        return [
            star("star-sun", "Sun (cinematic)"),
            star("star-sun-realistic", "Sun (realistic)", style: .realistic),
            star("star-m-dwarf", "M dwarf", kelvin: 3200),
            star("star-altair", "Altair, fast rotator", kelvin: 7700, radiusSolar: 1.8, style: .realistic,
                 rotation: 0.92, pitch: 0.05),
            star("star-red-giant", "Red giant", kelvin: 3600, radiusSolar: 120, style: .realistic),
            star("star-mira", "Mira", system: .mira, time: 40),
            star("star-betelgeuse", "Betelgeuse with dust", system: .betelgeuseSupergiant),
            star("star-rigel", "Rigel", system: .rigel),
            star("star-wr104", "WR 104 pinwheel", system: .wr104),
            star("star-eta-carinae", "Eta Carinae", system: .etaCarinae)
        ]
    }

    // MARK: Exotic objects

    static var exotic: [ReferenceScene] {
        var out: [ReferenceScene] = []
        for (preset, title) in [(BlackHoleSystemPreset.isolated, "Black hole with disk"),
                                (.gaiaBH1Like, "Gaia BH1, lensed companion"),
                                (.rocheOverflowLike, "Roche-lobe overflow")] {
            out.append(ReferenceScene(id: "bh-\(preset.rawValue)", title: title, group: .exotic) { device, w, h in
                let bh = try BlackHoleRenderer(device: device)
                preset.apply(to: bh)
                bh.syncRadiusToMass()
                bh.camera.distanceRs = preset == .isolated ? 28 : 45
                bh.camera.yaw = 0.55; bh.camera.pitch = 0.12
                if preset != .isolated { bh.placeCompanionBehindHole(offsetRadians: preset == .gaiaBH1Like ? 0.035 : 1.4) }
                return try bh.capture(width: w, height: h).image
            })
        }
        for (ns, id, title) in [(NeutronStarSystem.vela, "ns-vela", "Vela pulsar"),
                                (.magnetar, "ns-magnetar", "Magnetar")] {
            out.append(ReferenceScene(id: id, title: title, group: .exotic) { device, w, h in
                let r = try NeutronStarRenderer(device: device)
                r.star = ns
                r.camera.pitch = 0.25
                return try r.capture(width: w, height: h)
            })
        }
        for (b, id, title) in [(CloseBinary.wUMa, "binary-w-uma", "W UMa contact binary"),
                               (.awUMa, "binary-aw-uma", "AW UMa, extreme mass ratio"),
                               (.betaLyrae, "binary-beta-lyrae", "β Lyrae mass transfer")] {
            out.append(ReferenceScene(id: id, title: title, group: .exotic) { device, w, h in
                let r = try CloseBinaryRenderer(device: device)
                r.binary = b
                r.yaw = -1.3; r.pitch = 0.45
                return try r.capture(width: w, height: h)
            })
        }
        for n in Nebula.allPresets {
            out.append(ReferenceScene(id: "nebula-\(SystemBody.slug(n.name))", title: n.name, group: .exotic) { device, w, h in
                let r = try NebulaRenderer(device: device)
                r.nebula = n
                return try r.capture(width: w, height: h)
            })
        }
        out.append(ReferenceScene(id: "nebula-ring-fast", title: "Ring Nebula, fast quality", group: .exotic) { device, w, h in
            let r = try NebulaRenderer(device: device)
            r.nebula = .ring
            r.quality = .fast
            return try r.capture(width: w, height: h)
        })
        for d in ProtoplanetaryDisk.allPresets {
            out.append(ReferenceScene(id: "disk-\(SystemBody.slug(d.name))", title: d.name, group: .exotic) { device, w, h in
                let r = try ProtoplanetaryDiskRenderer(device: device)
                r.disk = d
                return try r.capture(width: w, height: h)
            })
        }
        return out
    }

    // MARK: Systems

    static var systems: [ReferenceScene] {
        func system(_ id: String, _ title: String, _ s: PlanetSystem, years: Double = 0) -> ReferenceScene {
            ReferenceScene(id: id, title: title, group: .systems) { device, w, h in
                let r = try SystemRenderer(device: device, system: s, mapWidth: 256)
                r.presentation = .off
                r.yearsPerSecond = 0
                r.years = years
                r.showOrbits = true
                r.showBelts = true
                r.frameSystem()
                r.camera.yaw = 0.8; r.camera.pitch = 0.5
                return try r.capture(width: w, height: h).image
            }
        }
        return [
            system("system-sol", "Sol", .solWithBelts),
            system("system-comets", "Sol with comets", .solWithComets, years: 0.5),
            system("system-fomalhaut", "Fomalhaut debris belt", .fomalhaut),
            system("system-psr-b1257", "PSR B1257+12 pulsar planets", .psrB1257)
        ]
    }
}
