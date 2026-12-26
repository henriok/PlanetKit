import CoreGraphics
import Foundation
import Metal
@_spi(Diagnostics) @testable import PlanetRender
import PlanetCore
import Testing

/// Shader start-up cost (#137). Cold: a unique comment defeats Metal's shader
/// cache, as on the first launch after an install or OS update. Warm: the same
/// source again, as on every later launch.
///
/// M1, Release (0.30): cold 37–370 ms per folder, about 1 s for all nine;
/// warm under 1 ms. First frame at 640×400 is 7–25 ms for the ray-marched
/// renderers, 170 ms for the system view and 550 ms for a planet, which is
/// terrain generation on the CPU rather than shaders. Precompiling a
/// `.metallib` would only shorten the one cold launch, so the source path
/// stays; these budgets guard it.
@MainActor @Suite(.serialized) struct StartupTests {
    static let folders = ["Shaders", "SystemShaders", "PostShaders", "BlackHoleShaders", "StarShaders",
                          "NeutronStarShaders", "BinaryShaders", "NebulaShaders", "DiskShaders"]

    static func ms(_ body: () throws -> Void) rethrows -> Double {
        let t = CFAbsoluteTimeGetCurrent(); try body(); return (CFAbsoluteTimeGetCurrent() - t) * 1000
    }

    @Test func shaderCompileTimes() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        var lines: [String] = []
        var coldTotal = 0.0
        for folder in Self.folders {
            let src = try ShaderLibrary.source(folder: folder)
            let cold = try Self.ms { _ = try ShaderLibrary.compile(device: device, source: src + "\n// \(UUID())\n", folder: folder) }
            _ = try ShaderLibrary.compile(device: device, source: src, folder: folder)
            let warm = try Self.ms { _ = try ShaderLibrary.compile(device: device, source: src, folder: folder) }
            lines.append(String(format: "%@: cold %.0f ms, warm %.1f ms", folder, cold, warm))
            coldTotal += cold
            #expect(warm < PerfBudget.ms(30), "\(folder) warm compile \(warm) ms: shader cache missed?")
        }
        print("SHADER COMPILE\n" + lines.joined(separator: "\n"))
        #expect(coldTotal < PerfBudget.ms(3000), "cold compile of all shaders \(coldTotal) ms")
    }

    static let makers: [(String, (MTLDevice) throws -> any PlanetKitRenderer)] = [
        ("planet", { d in
            let p = try PlanetRenderer(device: d, spec: .preset(FABCode("FAC")!, seed: 1), globalLayerSynchronous: true)
            p.adaptiveDetail = false
            return p
        }),
        ("system", { try SystemRenderer(device: $0, system: .sol) }),
        ("star", { try StarSurfaceRenderer(device: $0) }),
        ("blackHole", { try BlackHoleRenderer(device: $0) }),
        ("neutronStar", { try NeutronStarRenderer(device: $0) }),
        ("closeBinary", { try CloseBinaryRenderer(device: $0) }),
        ("nebula", { try NebulaRenderer(device: $0) }),
        ("disk", { try ProtoplanetaryDiskRenderer(device: $0) }),
    ]

    @Test func timeToFirstFrame() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        var lines: [String] = []
        for (name, make) in Self.makers {
            #if DEBUG
            // Terrain generation dominates these in Debug (25 s); measure them in Release.
            if name == "planet" || name == "system" { continue }
            #endif
            var r: (any PlanetKitRenderer)?
            let first = try Self.ms { r = try make(device); _ = try r!.capture(width: 640, height: 400) }
            let second = try Self.ms { _ = try make(device).capture(width: 640, height: 400) }
            lines.append(String(format: "%@: first %.0f ms, again %.0f ms", name, first, second))
            // Budget for the shader-bound renderers; planet and system are CPU-bound set-up.
            if name != "planet" && name != "system" {
                #expect(first < PerfBudget.ms(250), "\(name) first frame \(first) ms")
            }
        }
        print("FIRST FRAME 640×400\n" + lines.joined(separator: "\n"))
    }
}
