// swift-tools-version: 6.0
import PackageDescription

// PlanetKit is shared between PlanetGen and the galaxy viewer.
// PlanetCore: FAB schema and planet parameters (no GPU dependency).
// PlanetRender: Metal renderer (view 2 now, view 1 summary later).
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
            resources: [.copy("Shaders"), .copy("SystemShaders"), .copy("PostShaders"), .copy("BlackHoleShaders"), .copy("StarShaders")]
        ),
        .testTarget(name: "PlanetCoreTests", dependencies: ["PlanetCore"]),
        .testTarget(name: "PlanetForgeTests", dependencies: ["PlanetCore", "PlanetForge"]),
        .testTarget(name: "PlanetGenTests", dependencies: ["PlanetCore", "PlanetGen"]),
        .testTarget(name: "PlanetRenderTests", dependencies: ["PlanetCore", "PlanetRender"]),
        .executableTarget(name: "planet-shots", dependencies: ["PlanetCore", "PlanetRender"])
    ]
)
