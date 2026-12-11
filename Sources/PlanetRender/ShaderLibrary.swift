import Foundation
import Metal
import simd

/// Loads and compiles the procedural shaders shipped as package resources.
/// Files are concatenated in name order, so shared helpers come first.
enum ShaderLibrary {
    static func make(device: MTLDevice) throws -> MTLLibrary {
        guard let dir = Bundle.module.url(forResource: "Shaders", withExtension: nil) else {
            throw RenderError.missingShaders
        }
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "metal" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        var source = ""
        for f in files {
            // Each file repeats the standard includes for editor tooling; that is harmless.
            source += try String(contentsOf: f, encoding: .utf8) + "\n"
        }
        let options = MTLCompileOptions()
        options.mathMode = .fast
        options.languageVersion = .version3_2
        return try device.makeLibrary(source: source, options: options)
    }
}

public enum RenderError: Error {
    case missingShaders
    case noDevice
}

/// Orbit camera. Position is kept in doubles (planet radii) so camera-relative
/// rendering stays precise from orbit down to a few hundred metres.
public struct OrbitCamera: Sendable {
    public var yaw: Double = 0.6
    public var pitch: Double = 0.25
    /// Altitude above the surface in planet radii.
    public var altitude: Double = 2.0
    /// Tilts the view towards the horizon when close to the ground.
    public var horizonTilt: Double = 0

    public init() {}

    public var position: SIMD3<Double> {
        let r = 1.0 + altitude
        return SIMD3(cos(pitch) * cos(yaw), sin(pitch), cos(pitch) * sin(yaw)) * r
    }
}
