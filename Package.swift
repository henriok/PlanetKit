// swift-tools-version: 6.0
import PackageDescription

// PlanetKit is shared between PlanetGen and Galaxy Simulator.
// PlanetCore: FAB schema, planet and system data (no GPU dependency).
// PlanetRender: Metal renderers for systems, planets, stars and black holes.
let package = Package(
    name: "PlanetKit",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "PlanetCore", targets: ["PlanetCore"]),
        .library(name: "PlanetForge", targets: ["PlanetForge"]),
        .library(name: "PlanetRender", targets: ["PlanetRender"])
    ],
    targets: [
        .target(name: "PlanetCore", resources: [.copy("Fixtures")]),
        // Deterministic planet systems for any star, and the exoplanet FAB classifier (no GPU).
        .target(name: "PlanetForge", dependencies: ["PlanetCore"]),
        // Global layer: erosion, flow, climate and biomes on a coarse cube grid (CPU, no Metal).
        .target(name: "PlanetGen", dependencies: ["PlanetCore"]),
        .target(
            name: "PlanetRender",
            dependencies: ["PlanetCore", "PlanetGen"],
            // Shaders are compiled at runtime from source so the package builds
            // identically with `swift build` and Xcode.
            resources: [.copy("Shaders"), .copy("SystemShaders"), .copy("PostShaders"), .copy("BlackHoleShaders"), .copy("StarShaders"), .copy("NeutronStarShaders"), .copy("BinaryShaders"), .copy("NebulaShaders"), .copy("DiskShaders")]
        ),
        // Format fixtures are read from the source tree (#135, #140), not bundled.
        .testTarget(name: "PlanetCoreTests", dependencies: ["PlanetCore"], exclude: ["Fixtures"]),
        .testTarget(name: "PlanetForgeTests", dependencies: ["PlanetCore", "PlanetForge"], resources: [.copy("Fixtures")]),
        .testTarget(name: "PlanetGenTests", dependencies: ["PlanetCore", "PlanetGen"]),
        // Golden images (#91) are read from the source tree, not bundled.
        .testTarget(name: "PlanetRenderTests", dependencies: ["PlanetCore", "PlanetGen", "PlanetRender"], exclude: ["Golden"]),
        .executableTarget(name: "planet-shots", dependencies: ["PlanetCore", "PlanetForge", "PlanetRender"])
    ]
)
