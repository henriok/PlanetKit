import Foundation
import Metal
import QuartzCore
import PlanetCore
@_spi(Diagnostics) @testable import PlanetRender
import Testing
import simd

/// Issue #5: async, cacheable summaries.
@MainActor
struct AsyncSummaryTests {
    let device = MTLCreateSystemDefaultDevice()

    /// The background builder gives the same pixels as the renderer path.
    @Test func builderMatchesRenderer() throws {
        guard let device else { return }
        let builder = try SummaryBuilder(device: device)
        for name in ["Earth", "Mars", "Saturn"] {
            let spec = Catalogue.entry(named: name)!.spec()
            let viaRenderer = try PlanetRenderer(device: device, spec: spec, globalFieldResolution: 64).summary(mapWidth: 128)
            let viaBuilder = builder.buildSync(spec: spec, options: SummaryOptions(mapWidth: 128, globalFieldResolution: 64))
            #expect(viaBuilder.mapWidth == 128 && viaBuilder.mapHeight == 64)
            // GPU floating point is deterministic for identical inputs; allow a hair for safety.
            let diff = zip(viaRenderer.map, viaBuilder.map).map { abs(Int($0) - Int($1)) }.max() ?? 255
            #expect(diff <= 2, "\(name): max channel difference \(diff)")
            #expect(simd_distance(viaRenderer.meanColor, viaBuilder.meanColor) < 0.01)
            #expect(viaRenderer.ringDensity.count == viaBuilder.ringDensity.count)
        }
    }

    @Test func asyncBuildRunsOffTheMainActor() async throws {
        guard let device else { return }
        let s = try await PlanetSummary.build(spec: Catalogue.entry(named: "Mars")!.spec(), device: device, options: .distant)
        #expect(s.mapWidth == 128)
        #expect(s.albedo > 0.05)
    }

    @Test func cacheRoundTripIsExactAndFast() throws {
        guard let device else { return }
        let builder = try SummaryBuilder(device: device)
        let original = builder.buildSync(spec: Catalogue.entry(named: "Saturn")!.spec(), options: .standard)
        let data = try original.encoded()
        let t0 = CACurrentMediaTime()
        let back = try PlanetSummary(cacheData: data)
        let ms = (CACurrentMediaTime() - t0) * 1000
        #expect(back == original)
        #expect(ms < 50, "decode took \(ms) ms")
        // Damaged or foreign data is rejected, not misread.
        #expect(throws: (any Error).self) { try PlanetSummary(cacheData: data.prefix(data.count - 3)) }
        #expect(throws: (any Error).self) { try PlanetSummary(cacheData: Data("nope".utf8)) }
    }

    @Test func cacheKeyFollowsSpecAndOptions() {
        let earth = Catalogue.entry(named: "Earth")!.spec()
        var tilted = earth
        tilted.axialTiltDeg += 1
        let k = PlanetSummary.cacheKey(spec: earth)
        #expect(k == PlanetSummary.cacheKey(spec: earth))
        #expect(k.count == 64)
        #expect(k != PlanetSummary.cacheKey(spec: tilted))
        #expect(k != PlanetSummary.cacheKey(spec: earth, options: .distant))
    }

    @Test func placeholderLooksLikeThePreset() throws {
        guard let device else { return }
        let builder = try SummaryBuilder(device: device)
        for name in ["Earth", "Mars", "Jupiter"] {
            let spec = Catalogue.entry(named: name)!.spec()
            let real = builder.buildSync(spec: spec, options: .distant)
            let ph = PlanetSummary.placeholder(spec: spec, mapWidth: 128)
            #expect(ph.mapWidth == 128 && ph.map.count == 128 * 64 * 4)
            #expect(simd_distance(ph.meanColor, real.meanColor) < 0.15, "\(name): \(ph.meanColor) vs \(real.meanColor)")
        }
    }

    /// Opening a system shows placeholders at once, then fills in every body;
    /// a second open served from a cache finishes quickly.
    @Test func loadSystemIsIncrementalAndCacheable() async throws {
        guard let device else { return }
        let sys = PlanetSystem.sol
        let r = try SystemRenderer(device: device, system: PlanetSystem(name: "empty", bodies: []))
        let cache = SummaryCache()
        let t0 = CACurrentMediaTime()
        try r.loadSystem(sys, cached: { spec, o in cache.get(spec, o) }, built: { i, s in
            cache.put(sys.spec(of: sys.bodies[i]), .standard, s)
        })
        let setupMs = (CACurrentMediaTime() - t0) * 1000
        #expect(r.summaries.count == sys.bodies.count)
        #expect(r.isBuildingSummaries)
        #expect(setupMs < PerfBudget.ms(250), "first frame ready after \(setupMs) ms")
        try await waitUntilBuilt(r)
        #expect(cache.count == sys.bodies.count)
        let fresh = r.summaries

        try r.loadSystem(sys, cached: { spec, o in cache.get(spec, o) })
        try await waitUntilBuilt(r)
        #expect(r.summaries == fresh)
        #expect(r.buildMs < PerfBudget.ms(250), "cached reopen took \(r.buildMs) ms")
    }

    @Test func setSummaryRejectsOtherSizes() throws {
        guard let device else { return }
        let sys = PlanetSystem.sol
        let r = try SystemRenderer(device: device, system: PlanetSystem(name: "empty", bodies: []))
        try r.setSummaries(sys.bodies.prefix(2).map { PlanetSummary.placeholder(spec: sys.spec(of: $0), mapWidth: 64) })
        #expect(!r.setSummary(PlanetSummary.placeholder(spec: sys.spec(of: sys.bodies[0]), mapWidth: 128), at: 0))
        #expect(r.setSummary(PlanetSummary.placeholder(spec: sys.spec(of: sys.bodies[1]), mapWidth: 64), at: 0))
        #expect(!r.setSummary(r.summaries[0], at: 5))
    }

    func waitUntilBuilt(_ r: SystemRenderer) async throws {
        for _ in 0..<600 where r.isBuildingSummaries { try await Task.sleep(for: .milliseconds(50)) }
        #expect(!r.isBuildingSummaries)
    }
}

/// Minimal in-memory stand-in for a host's disk cache (stores encoded bytes).
final class SummaryCache: @unchecked Sendable {
    private var store: [String: Data] = [:]
    private let lock = NSLock()
    var count: Int { lock.withLock { store.count } }
    func get(_ spec: PlanetSpec, _ o: SummaryOptions) -> PlanetSummary? {
        let key = PlanetSummary.cacheKey(spec: spec, options: o)
        return lock.withLock { store[key] }.flatMap { try? PlanetSummary(cacheData: $0) }
    }
    func put(_ spec: PlanetSpec, _ o: SummaryOptions, _ s: PlanetSummary) {
        let key = PlanetSummary.cacheKey(spec: spec, options: o)
        if let d = try? s.encoded() { lock.withLock { store[key] = d } }
    }
}
