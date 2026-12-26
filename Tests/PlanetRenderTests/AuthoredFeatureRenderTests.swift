import Foundation
import Metal
import Testing
@testable import PlanetCore
@_spi(Diagnostics) @testable import PlanetRender

/// #94 step 2: authored features, band palettes, ring colours and gaps
/// shape the render; without them, output is unchanged.
@Suite @MainActor struct AuthoredFeatureRenderTests {
    private func map(_ spec: PlanetSpec, _ device: MTLDevice, width: Int = 256) throws -> [UInt8] {
        try PlanetRenderer(device: device, spec: spec).summary(mapWidth: width).map
    }

    private func pixel(_ map: [UInt8], width w: Int, lat: Double, lon: Double) -> SIMD3<Float> {
        let h = w / 2
        // Summary maps run west to east with x = 0 at lon -180 in the shader's
        // frame, where GeoCoordinate east is -z: shader lon = -geo lon.
        let shaderLon = -lon
        let x = Int(((shaderLon + 180) / 360 * Double(w)).rounded(.down)) % w
        let y = min(h - 1, max(0, Int((90 - lat) / 180 * Double(h))))
        let i = (y * w + x) * 4
        return SIMD3(Float(map[i]), Float(map[i + 1]), Float(map[i + 2])) / 255
    }

    private func mean(_ map: [UInt8]) -> Float {
        var s: Float = 0
        for i in stride(from: 0, to: map.count, by: 4) { s += Float(map[i]) + Float(map[i + 1]) + Float(map[i + 2]) }
        return s / Float(map.count / 4 * 3) / 255
    }

    @Test func noFeaturesLeavesRenderUnchanged() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        var spec = PlanetSpec.preset(FABCode("FAC")!)
        let base = try map(spec, device, width: 128)
        spec.features = [PlanetFeature(id: "note", kind: .storm, name: "Ignored on solid bodies",
                                       shape: .init(center: [0, 0], extentDeg: 10))]
        #expect(try map(spec, device, width: 128) == base)
    }

    @Test func authoredRegionPaintsItsBiome() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        var spec = PlanetSpec.preset(FABCode("DCA")!)
        spec.iceCoverage = 0
        spec.features = [PlanetFeature(id: "dark", kind: .region, name: "Dark", shape: .init(center: [0, 60], extentDeg: 30),
                                       color: [0.05, 0.02, 0.01])]
        let m = try map(spec, device)
        let inside = pixel(m, width: 256, lat: 0, lon: 60), outside = pixel(m, width: 256, lat: 0, lon: -120)
        #expect(inside.x + inside.y + inside.z < (outside.x + outside.y + outside.z) * 0.6,
                "region \(inside) should be darker than \(outside)")
    }

    @Test func authoredLandmassMakesLandOnOceanWorld() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        var spec = PlanetSpec.preset(FABCode("FAC")!)
        spec.population = 0
        spec.features = [PlanetFeature(id: "isle", kind: .landmass, name: "Isle", shape: .init(blobs: [[10, 30, 18]]), elevation: 0.4)]
        let r = try PlanetRenderer(device: device, spec: spec)
        let inside = GeoCoordinate(latitudeDeg: 10, longitudeDeg: 30).direction
        let far = GeoCoordinate(latitudeDeg: -10, longitudeDeg: -150).direction
        let h = r.terrainHeights(at: [SIMD3<Float>(inside), SIMD3<Float>(far)], octaves: 0)
        #expect(h[0] > r.waterLevel, "blob centre should be land (h \(h[0]) vs sea \(r.waterLevel))")
        #expect(h[1] < r.waterLevel, "far from the blob should be sea")
    }

    @Test func bandPaletteChangesGiantColours() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        var spec = PlanetSpec.preset(FABCode("TFA")!)
        spec.stormCount = 0
        let base = mean(try map(spec, device, width: 128))
        spec.bandColors = [[0.1, 0.1, 0.4], [0.05, 0.05, 0.3]]
        spec.bandCount = 6; spec.bandTurbulence = 0.3
        let m = try map(spec, device, width: 128)
        let px = pixel(m, width: 128, lat: 10, lon: 0)
        #expect(px.z > px.x + 0.1, "palette should turn the bands blue, got \(px)")
        #expect(mean(m) < base)
    }

    @Test func authoredStormSitsWhereStored() throws {
        var spec = PlanetSpec.preset(FABCode("TFA")!)
        spec.features = [PlanetFeature(id: "grs", kind: .storm, name: "Great Red Spot",
                                       shape: .init(center: [-22, 40], extentDeg: 14), color: [0.75, 0.35, 0.22])]
        let storms = GiantStorms.storms(for: spec)
        let first = try #require(storms.first)
        #expect(abs(first.coordinate.latitudeDeg + 22) < 1e-6 && abs(first.coordinate.longitudeDeg - 40) < 1e-6)
        #expect(first.isGreat && first.color == [0.75, 0.35, 0.22])
        #expect(storms.filter(\.isGreat).count == 1)
    }

    @Test func ringGapsAndOpacityShapeTheRing() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        var spec = PlanetSpec.preset(FABCode("SFA")!)
        spec.ringInnerRadii = 1.24; spec.ringOuterRadii = 2.27
        spec.ringGaps = [[1.95, 2.03]]; spec.ringOpacity = 0.85; spec.ringColor = [0.88, 0.8, 0.66]
        let s = try PlanetRenderer(device: device, spec: spec).summary(mapWidth: 64)
        #expect(s.ringColor == [0.88, 0.8, 0.66])
        let n = s.ringDensity.count
        func at(_ r: Float) -> Float { s.ringDensity[min(n - 1, Int((r - 1.24) / (2.27 - 1.24) * Float(n)))] }
        #expect(at(1.99) < 0.1, "gap at 1.99 should be empty, got \(at(1.99))")
        #expect(s.ringDensity.max()! <= 0.85 + 1e-4)
    }

    /// #98: Pluto bright and warm, Charon darker and grey.
    @Test func plutoIsBrighterAndRedderThanCharon() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        func body(_ n: String) throws -> PlanetSpec { try #require(PlanetSystem.plutoCharon.bodies.first { $0.spec.name == n }).spec }
        let pluto = try map(try body("Pluto"), device), charon = try map(try body("Charon"), device)
        #expect(mean(pluto) > mean(charon) + 0.1, "Pluto \(mean(pluto)) vs Charon \(mean(charon))")
        let heart = pixel(pluto, width: 256, lat: 20, lon: 177), cthulhu = pixel(pluto, width: 256, lat: -5, lon: 100)
        #expect(heart.x + heart.y + heart.z > (cthulhu.x + cthulhu.y + cthulhu.z) * 2, "heart \(heart) vs Cthulhu \(cthulhu)")
        #expect(cthulhu.x > cthulhu.z, "Cthulhu Macula should be red-brown")
        let mordor = pixel(charon, width: 256, lat: 85, lon: 0), plain = pixel(charon, width: 256, lat: 0, lon: 0)
        #expect(mordor.x + mordor.y + mordor.z < plain.x + plain.y + plain.z, "Mordor Macula darker than Charon's plains")
    }
}
