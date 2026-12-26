import Metal
import PlanetCore
@_spi(Diagnostics) @testable import PlanetRender
import Testing

/// The flat map must show the same maria as the globe: dark basalt basins on
/// a Moon-type body (user-reported seed with several large maria).
@Test @MainActor func mapShowsMaria() throws {
    guard let device = MTLCreateSystemDefaultDevice() else { return }
    let spec = PlanetSpec.preset(FABCode("ACA")!, seed: 0xbc55db92b0879925)
    let r = try PlanetRenderer(device: device, spec: spec)
    let w = 512, h = 256
    let px = r.albedoMap(width: w, height: h)
    var lum: [Double] = []
    for i in stride(from: 0, to: px.count, by: 4) {
        lum.append(0.2126 * Double(px[i]) + 0.7152 * Double(px[i + 1]) + 0.0722 * Double(px[i + 2]))
    }
    let mean = lum.reduce(0, +) / Double(lum.count)
    // Maria are much darker than the highlands: a clear share of the map sits
    // well below the mean.
    let dark = Double(lum.filter { $0 < mean * 0.75 }.count) / Double(lum.count)
    print("map mean \(mean), dark share \(dark)")
    #expect(dark > 0.05)
}
