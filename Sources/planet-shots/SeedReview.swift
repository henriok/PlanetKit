import CoreGraphics
import Metal
import Foundation
import ImageIO
import PlanetCore
import PlanetGen
@_spi(Diagnostics) import PlanetRender
import UniformTypeIdentifiers

/// Phase 4 exit review: N random seeds per FAB class as albedo maps on one
/// contact sheet, plus per-seed statistics so outliers can be spotted.
enum SeedReview {
    @MainActor
    static func run(device: MTLDevice, fabs: [String], seeds: Int, outDir: URL) throws {
        let w = 360, h = 180, pad = 4
        let sheetW = seeds * (w + pad) + pad, sheetH = fabs.count * (h + pad) + pad
        var sheet = [UInt8](repeating: 20, count: sheetW * sheetH * 4)
        var rows: [String] = ["fab\tseed\tland%\tmaxKm\tbiggestContinent%\trivers%\tdesert%\tforest%\tice%\tsec"]
        for (fi, fab) in fabs.enumerated() {
            for si in 0..<seeds {
                let seed = UInt64(0xC0FFEE) &+ UInt64(si) &* 0x9E3779B97F4A7C15
                let spec = PlanetSpec.preset(FABCode(fab)!, seed: seed)
                let r = try PlanetRenderer(device: device, spec: spec)
                let px = r.albedoMap(width: w, height: h)
                let ox = pad + si * (w + pad), oy = pad + fi * (h + pad)
                for y in 0..<h {
                    let src = y * w * 4, dst = ((oy + y) * sheetW + ox) * 4
                    sheet.replaceSubrange(dst..<dst + w * 4, with: px[src..<src + w * 4])
                }
                rows.append(stats(fab: fab, seed: seed, renderer: r, spec: spec))
            }
        }
        try write(sheet, width: sheetW, height: sheetH, to: outDir.appendingPathComponent("seed-review.png"))
        let table = rows.joined(separator: "\n")
        try table.write(to: outDir.appendingPathComponent("seed-review.tsv"), atomically: true, encoding: .utf8)
        print(table)
    }

    @MainActor
    private static func stats(fab: String, seed: UInt64, renderer r: PlanetRenderer, spec: PlanetSpec) -> String {
        let s = String(seed, radix: 16)
        guard let f = r.globalFields else { return "\(fab)\t\(s)\t-" }
        let n = f.grid.cellCount
        let landCells = (0..<n).filter { f.heights[$0] > f.seaLevel }
        _ = r
        let land = Double(landCells.count) / Double(n) * 100
        // Relief above sea level, or above the median surface on dry worlds.
        let ref = f.seaLevel > -1 ? f.seaLevel : f.heights.sorted()[n / 2]
        let km = ((f.heights.max() ?? 0) - ref) * spec.mountainHeightKm
        // Largest connected landmass as a share of all land (8-neighbour flood fill).
        let nb = f.grid.neighbours()
        var seen = [Bool](repeating: false, count: n), biggest = 0
        for c in landCells where !seen[c] {
            var stack = [c], size = 0
            seen[c] = true
            while let x = stack.popLast() {
                size += 1
                for k in 0..<8 {
                    let y = Int(nb[x * 8 + k])
                    if !seen[y] && f.heights[y] > f.seaLevel { seen[y] = true; stack.append(y) }
                }
            }
            biggest = max(biggest, size)
        }
        let L = Double(max(landCells.count, 1))
        func share(_ p: (Biome) -> Bool) -> Double { Double(landCells.filter { p(f.biomes[$0]) }.count) / L * 100 }
        let rivers = Double(landCells.filter { f.river[$0] > 0 }.count) / L * 100
        let desert = share { $0 == .desert }
        let forest = share { [.borealForest, .temperateForest, .temperateRainforest, .tropicalForest, .tropicalRainforest].contains($0) }
        let ice = share { $0 == .iceSheet }
        return String(format: "%@\t%@\t%.0f\t%.1f\t%.0f\t%.1f\t%.0f\t%.0f\t%.0f\t%.2f", fab, s, land, km,
                      Double(biggest) / L * 100, rivers, desert, forest, ice, f.seconds)
    }

    private static func write(_ px: [UInt8], width: Int, height: Int, to url: URL) throws {
        var px = px
        guard let ctx = CGContext(data: &px, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let image = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
    }
}
