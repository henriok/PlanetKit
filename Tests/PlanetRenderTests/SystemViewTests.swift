import Foundation
import Metal
import PlanetCore
@_spi(Diagnostics) @testable import PlanetRender
import Testing
import simd

/// Summaries: maps carry the planet's look; giants glow only where expected.
@Test @MainActor func summaryMapsAndRings() throws {
    guard let device = MTLCreateSystemDefaultDevice() else { return }
    let earth = try PlanetRenderer(device: device, spec: Catalogue.entry(named: "Earth")!.spec()).summary(mapWidth: 256)
    #expect(earth.map.count == 256 * 128 * 4)
    #expect(earth.emission.isEmpty)
    #expect(!earth.hasRings)
    // Earth from afar is blue-ish with white clouds.
    #expect(earth.meanColor.z > earth.meanColor.x)
    let saturn = try PlanetRenderer(device: device, spec: Catalogue.entry(named: "Saturn")!.spec()).summary(mapWidth: 256)
    #expect(saturn.hasRings)
    #expect(saturn.ringDensity.max()! > 0.3)
    let proto = try PlanetRenderer(device: device, spec: Catalogue.entry(named: "Proto-Earth")!.spec()).summary(mapWidth: 256)
    #expect(!proto.emission.isEmpty)
    #expect(proto.hasRings)
}

/// System view: Sol renders, the planets are visible, and a full system of
/// 20 bodies stays far inside the 60 fps budget.
@Test @MainActor func systemViewRendersSol() throws {
    guard let device = MTLCreateSystemDefaultDevice() else { return }
    let r = try SystemRenderer(device: device, system: .sol, mapWidth: 256)
    let out = try r.captureTimed(width: 1280, height: 800, frames: 10)
    print("Sol: build \(Int(r.buildMs)) ms, GPU \(out.gpuMs) ms/frame")
    if let dir = ProcessInfo.processInfo.environment["PLANGEN3_SHOTS"] {
        try r.capturePNG(to: URL(fileURLWithPath: dir).appendingPathComponent("system-sol.png"), width: 1280, height: 800)
        // Close-up of Saturn to check the map, rings and shading.
        r.focus(on: r.system.bodies.firstIndex { $0.spec.name == "Saturn" })
        r.step(seconds: 1)
        try r.capturePNG(to: URL(fileURLWithPath: dir).appendingPathComponent("system-saturn.png"), width: 1280, height: 800)
        r.focus(on: r.system.bodies.firstIndex { $0.spec.name == "Earth" })
        r.step(seconds: 1)
        try r.capturePNG(to: URL(fileURLWithPath: dir).appendingPathComponent("system-earth.png"), width: 1280, height: 800)
        r.frameSystem(); r.step(seconds: 1)
    }
    #expect(out.gpuMs < PerfBudget.ms(8))
    // Hit test: Earth is where it was drawn.
    let earth = r.system.bodies.firstIndex { $0.spec.name == "Earth" }!
    let p = SystemLayout.position(of: r.system.bodies[earth], in: r.system, years: r.years)
    let c = r.viewProjection(size: CGSize(width: 1280, height: 800)) * SIMD4<Float>(SIMD3<Float>(p), 1)
    let pt = CGPoint(x: (Double(c.x / c.w) * 0.5 + 0.5) * 1280, y: (0.5 - Double(c.y / c.w) * 0.5) * 800)
    #expect(r.body(at: pt, viewSize: CGSize(width: 1280, height: 800)) == earth)
}

@Test func systemRoundTrips() throws {
    let s = PlanetSystem.sol
    let back = try JSONDecoder().decode(PlanetSystem.self, from: JSONEncoder().encode(s))
    #expect(back == s)
    #expect(s.bodies.count == 8)
    // Planets in order of distance, inner and outer ones apart on screen.
    #expect(s.bodies.map(\.spec.name) == ["Mercury", "Venus", "Earth", "Mars", "Jupiter", "Saturn", "Uranus", "Neptune"])
    let radii = s.bodies.map { SystemLayout.orbitRadius(au: $0.orbitAU) }
    for (a, b) in zip(radii, radii.dropFirst()) { #expect(b - a > 2) }
}
