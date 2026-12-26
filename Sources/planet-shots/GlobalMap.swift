import CoreGraphics
import Foundation
import ImageIO
import PlanetGen
@_spi(Diagnostics) import PlanetRender
import simd
import UniformTypeIdentifiers

/// Debug map of the global layer: equirectangular, height shaded, rivers by
/// accumulated area. Analysis output only; nothing here reaches the renderer.
enum GlobalMap {
    static func write(_ f: GlobalFields, to url: URL, width: Int = 1024, height: Int = 512) throws {
        var px = [UInt8](repeating: 0, count: width * height * 4)
        let land = f.heights.filter { $0 > f.seaLevel }
        let hMax = max(land.max() ?? 1, f.seaLevel + 0.01)
        let hMin = f.heights.min() ?? 0
        // Rivers: cells draining more than `riverCells` upstream cells.
        let riverCells = Float(f.grid.cellCount) * 0.0004
        let roadCells = Set(f.settlements.roads.flatMap { [$0.0, $0.1] })
        // GLOBAL_CENTRE=lat,lon,spanDeg zooms the map on a region (degrees).
        let zoom = ProcessInfo.processInfo.environment["GLOBAL_CENTRE"]?.split(separator: ",").compactMap { Double($0) }
        for y in 0..<height {
            var lat = .pi / 2 - (Double(y) + 0.5) / Double(height) * .pi
            if let z = zoom, z.count == 3 { lat = (z[0] + z[2] / 4 - (Double(y) + 0.5) / Double(height) * z[2] / 2) * .pi / 180 }
            for x in 0..<width {
                var lon = (Double(x) + 0.5) / Double(width) * 2 * .pi - .pi
                if let z = zoom, z.count == 3 { lon = (z[1] - z[2] / 2 + (Double(x) + 0.5) / Double(width) * z[2]) * .pi / 180 }
                let d = SIMD3(cos(lat) * cos(lon), sin(lat), cos(lat) * sin(lon))
                let c = f.grid.cell(of: d)
                let h = f.heights[c]
                var rgb: SIMD3<Float>
                let urban = f.settlements.urban
                if ProcessInfo.processInfo.environment["GLOBAL_URBAN"] != nil {
                    // City shapes: built-up share in orange over dark land, roads in white.
                    rgb = h <= f.seaLevel ? SIMD3(0.04, 0.07, 0.15) : SIMD3(0.16, 0.18, 0.14)
                    if f.river[c] > 0 { rgb = SIMD3(0.1, 0.25, 0.5) }
                    if c < urban.count, urban[c] > 0 { rgb += (SIMD3(1.0, 0.6, 0.2) - rgb) * min(1, urban[c] * 1.4) }
                    if roadCells.contains(c) { rgb = rgb * 0.4 + SIMD3(0.6, 0.6, 0.6) }
                } else if ProcessInfo.processInfo.environment["GLOBAL_BIOME"] != nil {
                    // Biome map with shaded relief and rivers (linear → rough sRGB).
                    let lc = f.biomes[c].color; rgb = SIMD3(pow(lc.x, 1 / 2.2), pow(lc.y, 1 / 2.2), pow(lc.z, 1 / 2.2))
                    if h > f.seaLevel {
                        rgb *= 0.8 + 0.4 * min(1, (h - f.seaLevel) / (hMax - f.seaLevel))
                        if f.river[c] > 0 { rgb = rgb * (1 - f.river[c]) + SIMD3(0.25, 0.5, 0.95) * f.river[c] }
                    }
                } else if h <= f.seaLevel {
                    let t = (h - hMin) / max(f.seaLevel - hMin, 1e-3)
                    rgb = SIMD3(0.05, 0.12, 0.3) + SIMD3(0.1, 0.2, 0.35) * t
                } else {
                    let t = (h - f.seaLevel) / (hMax - f.seaLevel)
                    rgb = t < 0.5 ? SIMD3(0.25, 0.45, 0.2) + SIMD3(0.4, 0.2, 0.05) * (t * 2)
                                  : SIMD3(0.65, 0.65, 0.25) + SIMD3(0.3, 0.3, 0.7) * ((t - 0.5) * 2)
                    let acc = f.hydrology.accumulation[c]
                    if acc > riverCells {
                        let w = min(1, log(acc / riverCells) / 4 + 0.35)
                        rgb = rgb * (1 - w) + SIMD3(0.2, 0.55, 1.0) * w
                    }
                }
                let i = (y * width + x) * 4
                px[i] = UInt8(min(255, rgb.x * 255)); px[i + 1] = UInt8(min(255, rgb.y * 255))
                px[i + 2] = UInt8(min(255, rgb.z * 255)); px[i + 3] = 255
            }
        }
        guard let ctx = CGContext(data: &px, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let image = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
    }
}
