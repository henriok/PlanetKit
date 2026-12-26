import Foundation
import Metal
import simd

/// Loads and compiles the procedural shaders shipped as package resources.
/// Files are concatenated in name order, so shared helpers come first.
enum ShaderLibrary {
    static func make(device: MTLDevice, folder: String = "Shaders") throws -> MTLLibrary {
        try compile(device: device, source: source(folder: folder), folder: folder)
    }

    static func compile(device: MTLDevice, source: String, folder: String) throws -> MTLLibrary {
        let options = MTLCompileOptions()
        options.mathMode = .fast
        options.languageVersion = .version3_2
        do {
            return try device.makeLibrary(source: source, options: options)
        } catch {
            throw RenderError.shaderCompilation(folder: folder, message: error.localizedDescription)
        }
    }

    static func source(folder: String) throws -> String {
        guard let dir = Bundle.module.url(forResource: folder, withExtension: nil) else {
            throw RenderError.missingShaders
        }
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "metal" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        // Shared presentation constants first (star look), then the shader files.
        var source = "#include <metal_stdlib>\nusing namespace metal;\n" + StarLook.metalSource + "\n"
        for f in files {
            // Each file repeats the standard includes for editor tooling; that is harmless.
            source += try String(contentsOf: f, encoding: .utf8) + "\n"
        }
        return source
    }
}


/// Orbit camera. Position is kept in doubles (planet radii) so camera-relative
/// rendering stays precise from orbit down to a few hundred metres.
///
/// `yaw` and `pitch` give a start view (used by scripted shots); `free` is a
/// trackball rotation applied on top, so interactive dragging can go over the
/// poles without gimbal lock or flipping.
public struct OrbitCamera: Sendable {
    /// Start longitude of the view, radians.
    public var yaw: Double = 0.6
    /// Start latitude of the view, radians.
    public var pitch: Double = 0.25
    /// Free rotation applied after yaw and pitch (identity = plain yaw/pitch view).
    public var free = simd_quatd(ix: 0, iy: 0, iz: 0, r: 1)
    /// Altitude above the surface in planet radii.
    public var altitude: Double = 2.0
    /// Tilts the view towards the horizon when close to the ground.
    public var horizonTilt: Double = 0

    /// The default view at two radii altitude.
    public init() {}

    private var baseDirection: SIMD3<Double> {
        SIMD3(cos(pitch) * cos(yaw), sin(pitch), cos(pitch) * sin(yaw))
    }

    /// Unit direction from the planet centre to the camera.
    public var direction: SIMD3<Double> { simd_normalize(free.act(baseDirection)) }

    /// Camera position in planet radii, planet centre at the origin.
    public var position: SIMD3<Double> { direction * (1.0 + altitude) }

    /// Screen-up direction, perpendicular to `direction`.
    public var up: SIMD3<Double> {
        let d = baseDirection
        let east = simd_normalize(simd_cross(SIMD3<Double>(0, 1, 0), d) + SIMD3(1e-9, 0, 0))
        let u = free.act(simd_cross(d, east))
        let dir = direction
        return simd_normalize(u - dir * simd_dot(u, dir))
    }

    /// Grab-and-rotate: the surface follows the cursor. Deltas are in points,
    /// x to the right and y downwards (AppKit drag deltas); `k` is radians per point.
    public mutating func drag(dx: Double, dy: Double, k: Double) {
        let dir = direction, upV = up
        let right = simd_cross(-dir, upV)
        let q = simd_quatd(angle: -dx * k, axis: upV) * simd_quatd(angle: -dy * k, axis: right)
        free = simd_normalize(q * free)
    }

    /// Back to the plain yaw/pitch view with north up.
    public mutating func resetOrientation() { free = simd_quatd(ix: 0, iy: 0, iz: 0, r: 1) }
}
