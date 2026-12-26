import CoreGraphics
import Foundation
import ImageIO
import Metal
import PlanetCore
import PlanetForge
@_spi(Diagnostics) import PlanetRender
import UniformTypeIdentifiers

/// FEATURE_MAPS=<file>: albedo maps (equirectangular, west to east) of every
/// body in a `.planetsystem` or a Galaxy Simulator system JSON, so authored
/// features, band palettes and rings can be reviewed (#94 step 2).
@MainActor enum FeatureMaps {
    static func run(device: MTLDevice, file: URL, outDir: URL, width: Int) throws {
        let data = try Data(contentsOf: file)
        let system = try (try? PlanetSystemDocument.decode(data).system) ?? GalaxySimulatorLegacy.system(from: data)
        for body in system.bodies where body.parentId == nil || body.spec.radiusKm > 500 {
            let spec = system.spec(of: body)
            let r = try PlanetRenderer(device: device, spec: spec)
            if ProcessInfo.processInfo.environment["NO_GLOBAL"] != nil { r.globalLayerEnabled = false }
            let w = width, h = width / 2
            var px = r.albedoMap(width: w, height: h)
            // The shader runs east to west (lon = atan2(z, x), east is -z):
            // flip each row so the map reads west to east like an atlas.
            for y in 0..<h {
                for x in 0..<(w / 2) {
                    for c in 0..<4 { px.swapAt((y * w + x) * 4 + c, (y * w + w - 1 - x) * 4 + c) }
                }
            }
            let url = outDir.appendingPathComponent("map-\(body.id).png")
            guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
                  let image = ctx.makeImage(),
                  let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { continue }
            CGImageDestinationAddImage(dest, image, nil)
            CGImageDestinationFinalize(dest)
            print("map-\(body.id).png  features=\(spec.features.count)")
        }
    }
}
