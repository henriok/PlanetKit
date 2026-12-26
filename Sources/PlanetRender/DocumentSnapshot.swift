import CoreGraphics
import Foundation
import Metal
import PlanetCore

/// Still images of `.planet` and `.planetsystem` files without a view, for
/// Quick Look previews and thumbnails, file browsers and share sheets.
///
/// Each call builds its own renderer on the system GPU, renders at fixed
/// exposure without bloom (so the same file gives the same image) and
/// releases everything again. A planet is framed whole (rings included); a
/// system is seen from above at an angle with every orbit and belt in view;
/// a system with a black hole shows the lensed hole (and its companion).
///
/// ```swift
/// let content = try PlanetFileContent.read(from: url)
/// let image = try DocumentSnapshot.render(content, width: 1024, height: 768)
/// ```
@MainActor
public enum DocumentSnapshot {
    /// Detail versus speed. Quick Look gives thumbnails a short time budget.
    public enum Purpose: Sendable {
        /// Small icons: coarse planet maps, few frames, fast black-hole march.
        case thumbnail
        /// Full previews: finer maps and more frames to settle detail.
        case preview
    }

    /// Why a snapshot could not be drawn.
    public enum SnapshotError: Error, CustomStringConvertible {
        /// The Mac has no Metal device (for example a virtual machine without GPU).
        case noMetalDevice
        public var description: String {
            switch self { case .noMetalDevice: "No Metal device available." }
        }
    }

    /// Renders whatever the file holds.
    public static func render(_ content: PlanetFileContent, width: Int, height: Int,
                              purpose: Purpose = .preview, device: MTLDevice? = nil) throws -> CGImage {
        switch content {
        case .planet(let s): try render(planet: s, width: width, height: height, purpose: purpose, device: device)
        case .system(let s): try render(system: s, width: width, height: height, purpose: purpose, device: device)
        }
    }

    /// Reads and renders a `.planet` or `.planetsystem` file.
    public static func render(fileAt url: URL, width: Int, height: Int,
                              purpose: Purpose = .preview, device: MTLDevice? = nil) throws -> CGImage {
        try render(PlanetFileContent.read(from: url), width: width, height: height, purpose: purpose, device: device)
    }

    /// One planet, whole disc in view against black space.
    public static func render(planet spec: PlanetSpec, width: Int, height: Int,
                              purpose: Purpose = .preview, device: MTLDevice? = nil) throws -> CGImage {
        let device = try device ?? defaultDevice()
        let r = try PlanetRenderer(device: device, spec: spec,
                                   globalFieldResolution: purpose == .thumbnail ? 64 : 192)
        r.globalLayerSynchronous = true
        r.presentation = .off
        r.spinSpeed = 0
        try r.prepareOffscreen()
        // Whole disc (or ring system) inside the narrower field of view, with
        // a margin; the 50° vertical fov matches `PlanetRenderer`.
        let half = min(25 * Double.pi / 180, atan(tan(25 * Double.pi / 180) * aspect(width, height)))
        let extent = spec.hasRings ? Double(spec.ringOuterRadii) : 1.04   // atmosphere rim
        let fill = purpose == .thumbnail ? 0.9 : 0.8
        r.camera.altitude = extent / sin(half * fill) - 1
        r.camera.yaw = 0.75
        r.camera.pitch = spec.hasRings ? 0.4 : 0.2
        return try r.capture(width: width, height: height, maxFrames: purpose == .thumbnail ? 40 : 120)
    }

    /// A star system: black holes and lone neutron stars through their
    /// close-up renderers, everything else from above at an angle with
    /// orbits, belts and the habitable zone (pulsar planets included).
    public static func render(system: PlanetSystem, width: Int, height: Int,
                              purpose: Purpose = .preview, device: MTLDevice? = nil) throws -> CGImage {
        let device = try device ?? defaultDevice()
        if let hole = system.blackHole { return try render(blackHole: hole, width: width, height: height, purpose: purpose, device: device) }
        if system.protoplanetaryDisk != nil, system.bodies.isEmpty {
            let r = try ProtoplanetaryDiskRenderer(device: device)
            r.apply(system)
            r.quality = purpose == .thumbnail ? .battery : .high
            var p = r.presentation
            p.bloomEnabled = purpose == .preview
            r.presentation = p
            return try r.capture(width: width, height: height)
        }
        if let n = system.nebula, system.bodies.isEmpty {
            let r = try NebulaRenderer(device: device)
            r.nebula = n
            r.quality = purpose == .thumbnail ? .battery : .high
            var p = r.presentation
            p.bloomEnabled = purpose == .preview
            r.presentation = p
            return try r.capture(width: width, height: height)
        }
        if let cb = system.closeBinary, system.bodies.isEmpty {
            let r = try CloseBinaryRenderer(device: device)
            r.binary = cb
            r.yaw = -1.3; r.pitch = 0.45
            var p = r.presentation
            p.bloomEnabled = purpose == .preview
            r.presentation = p
            return try r.capture(width: width, height: height)
        }
        if let ns = system.neutronStar, system.bodies.isEmpty {
            return try render(neutronStar: ns, width: width, height: height, purpose: purpose, device: device)
        }
        let r = try SystemRenderer(device: device, system: system, mapWidth: purpose == .thumbnail ? 128 : 512)
        r.presentation = .off
        r.yearsPerSecond = 0
        r.showOrbits = true
        r.showBelts = true
        // A soft zone helps read a preview; a thumbnail is too small for it.
        r.showHabitableZone = purpose == .preview && !system.bodies.isEmpty && system.starLuminositySolar > 0
        r.showsHabitableMarkers = false
        r.showsSmallBodyMarkers = false
        r.frameSystem()
        r.camera.yaw = 0.8
        r.camera.pitch = 0.5
        // `frameSystem` sets 2.1 × the outermost orbit for a wide window; keep
        // that orbit inside the horizontal fov (45° vertical) of narrow frames too.
        let outer = r.camera.distance / 2.1
        r.camera.distance = max(r.camera.distance, outer * 1.15 / (tan(22.5 * Double.pi / 180) * aspect(width, height))) * 1.1
        return try r.capture(width: width, height: height)
    }

    private static func aspect(_ w: Int, _ h: Int) -> Double { Double(w) / Double(max(h, 1)) }

    /// A black hole (and companion) at its own exposure bias.
    public static func render(blackHole: BlackHoleSystem, width: Int, height: Int,
                              purpose: Purpose = .preview, device: MTLDevice? = nil) throws -> CGImage {
        let r = try BlackHoleRenderer(device: try device ?? defaultDevice())
        r.system = blackHole
        r.quality = purpose == .thumbnail ? .battery : .high
        var p = r.presentation
        p.bloomEnabled = purpose == .preview
        r.presentation = p
        return try r.capture(width: width, height: height)
    }

    /// A neutron star or pulsar close-up (#75), beams frozen mid-sweep.
    public static func render(neutronStar: NeutronStarSystem, width: Int, height: Int,
                              purpose: Purpose = .preview, device: MTLDevice? = nil) throws -> CGImage {
        let r = try NeutronStarRenderer(device: try device ?? defaultDevice())
        r.star = neutronStar
        r.camera.pitch = 0.25
        r.quality = purpose == .thumbnail ? .battery : .high
        var p = r.presentation
        p.bloomEnabled = purpose == .preview
        r.presentation = p
        return try r.capture(width: width, height: height)
    }

    private static func defaultDevice() throws -> MTLDevice {
        guard let d = MTLCreateSystemDefaultDevice() else { throw SnapshotError.noMetalDevice }
        return d
    }
}
