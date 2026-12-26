import Foundation
import Metal
import PlanetCore
import PlanetGen
@_spi(Diagnostics) @testable import PlanetRender
import Testing

/// Magma-ocean geography of solid protoplanets (F:N, #105).
@Suite("Protoplanet global layer")
@MainActor
struct ProtoplanetGlobalTests {
    static func neaSpec() -> PlanetSpec { .preset(FABCode("NEA")!, seed: 0x3a07_4dbc_ac22_12f7) }

    @Test func magmaOceanClimateAndBiomes() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let r = try PlanetRenderer(device: device, spec: Self.neaSpec(), globalFieldResolution: 64)
        let f = r.computeGlobalFields(n: 64)
        #expect(f.melt.count == f.grid.cellCount)
        #expect(!f.biomes.contains(.desert))
        #expect(f.biomes.allSatisfy { $0 == .magma || $0 == .lavaCrust })
        #expect(f.biomes.contains(.magma) && f.biomes.contains(.lavaCrust))
        #expect((f.climate.temperature.max() ?? 0) > 1_000)
        #expect((f.climate.temperature.min() ?? 0) > 200)
        #expect(f.climate.rain.allSatisfy { $0 == 0 })
        #expect(f.river.allSatisfy { $0 == 0 })
        #expect(f.lake.allSatisfy { $0 < -1e8 })
        for c in f.grid.cellCount / 7 ..< f.grid.cellCount / 7 + 50 {
            #expect((f.biomes[c] == .magma) == (f.melt[c] >= Biome.magmaThreshold))
        }
    }

    /// The melt field is the summary emission map's pattern, in its projection.
    @Test func meltMatchesSummaryEmission() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        var spec = Self.neaSpec()
        spec.cloudCoverage = 0   // clouds dim the emission map; compare the bare glow
        spec.haze = 0
        let r = try PlanetRenderer(device: device, spec: spec, globalFieldResolution: 64)
        let f = r.computeGlobalFields(n: 64)
        let s = r.summary(mapWidth: 512)
        #expect(!s.emission.isEmpty)
        var xs: [Double] = [], ys: [Double] = []
        for c in stride(from: 0, to: f.grid.cellCount, by: 3) {
            let d = f.grid.direction(c)
            let lat = asin(max(-1, min(1, d.y))), lon = atan2(d.z, d.x)
            let x = min(s.mapWidth - 1, Int((lon + .pi) / (2 * .pi) * Double(s.mapWidth)))
            let y = min(s.mapHeight - 1, Int((.pi / 2 - lat) / .pi * Double(s.mapHeight)))
            let red = Double(s.emission[(y * s.mapWidth + x) * 4]) / 255
            // Emission red = (1.2 · melt)^(1/2.2), clamped.
            xs.append(min(1, 1.2 * Double(f.melt[c])))
            ys.append(pow(red, 2.2))
        }
        let mx = xs.reduce(0, +) / Double(xs.count), my = ys.reduce(0, +) / Double(ys.count)
        var sxy = 0.0, sxx = 0.0, syy = 0.0
        for k in xs.indices { sxy += (xs[k] - mx) * (ys[k] - my); sxx += (xs[k] - mx) * (xs[k] - mx); syy += (ys[k] - my) * (ys[k] - my) }
        let corr = sxy / (sxx * syy).squareRoot()
        let meanErr = zip(xs, ys).map { abs($0 - $1) }.reduce(0, +) / Double(xs.count)
        #expect(corr > 0.9, "correlation \(corr)")
        #expect(meanErr < 0.08, "mean error \(meanErr)")
    }

    @Test func settledWorldsHaveNoMelt() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        for code in ["FAC", "ACA"] {
            let f = try PlanetRenderer(device: device, spec: .preset(FABCode(code)!), globalFieldResolution: 32)
                .computeGlobalFields(n: 32)
            #expect(f.melt.isEmpty)
            #expect(!f.biomes.contains(.magma) && !f.biomes.contains(.lavaCrust))
        }
    }
}
