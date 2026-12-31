import CoreGraphics
import Foundation
import ImageIO
import Metal
import PlanetCore
import simd
@_spi(Diagnostics) import PlanetRender
import UniformTypeIdentifiers

/// #158: `FINAL_WORLD=FAC[,FFC] [FINAL_N=768] [FINAL_W=4096] planet-shots <dir>`
/// bakes the full-detail world maps (albedo, shaded relief, night lights) and
/// the real-time summary map for comparison.
@MainActor enum FinalWorldMaps {
    static func run(device: MTLDevice, fabs: [String], outDir: URL) throws {
        let env = ProcessInfo.processInfo.environment
        let n = Int(env["FINAL_N"] ?? "") ?? FinalWorld.defaultFieldResolution
        let w = Int(env["FINAL_W"] ?? "") ?? 4096
        let seed = env["SEED"].flatMap { UInt64($0, radix: 16) } ?? 0x5EED
        for fab in fabs {
            let spec = PlanetSpec.preset(FABCode(fab)!, seed: seed)
            let t0 = Date()
            let world = try FinalWorld(device: device, spec: spec, fieldResolution: n)
            let t1 = Date()
            let maps = try world.bakeMaps(width: w)
            let t2 = Date()
            print(String(format: "%@ final world: field n=%d %.1fs, maps %dx%d %.1fs", fab, n,
                         t1.timeIntervalSince(t0), maps.width, maps.height, t2.timeIntervalSince(t1)))
            try write(maps, fab: fab, outDir: outDir)
            stats(maps, fab: fab)
            // Real-time comparison: the same world at the default field size.
            let r = try PlanetRenderer(device: device, spec: spec, globalFieldResolution: 192, globalLayerSynchronous: true)
            try r.writeAlbedoMap(to: outDir.appendingPathComponent("\(fab)-realtime-map.png"))
        }
    }

    static func write(_ m: FinalWorld.Maps, fab: String, outDir: URL) throws {
        let w = m.width, h = m.height
        var albedo = [UInt8](repeating: 255, count: w * h * 4)
        var relief = albedo, night = albedo
        // Fixed light from the north-west, 35° up, in each texel's local frame.
        for y in 0..<h {
            let lat = Float.pi / 2 - (Float(y) + 0.5) / Float(h) * .pi
            for x in 0..<w {
                let lon = (Float(x) + 0.5) / Float(w) * 2 * .pi - .pi
                let i = y * w + x
                let up = SIMD3(cos(lat) * cos(lon), sin(lat), cos(lat) * sin(lon))
                let east = SIMD3(-sin(lon), 0, cos(lon))
                let north = simd_cross(up, east) * -1
                let l = simd_normalize(up * 0.57 + (north - east) * 0.58)
                let nrm = SIMD3(m.normal[i * 4], m.normal[i * 4 + 1], m.normal[i * 4 + 2])
                let shade = max(simd_dot(simd_normalize(nrm), l), 0) * 1.15 + 0.12
                for c in 0..<3 {
                    let a = max(m.albedo[i * 4 + c], 0)
                    albedo[i * 4 + c] = srgb(a * 1.6)
                    relief[i * 4 + c] = srgb(a * 1.6 * shade)
                }
                let e = abs(m.heightLights[i * 2 + 1])
                night[i * 4] = srgb(e * 1.0); night[i * 4 + 1] = srgb(e * 0.75); night[i * 4 + 2] = srgb(e * 0.45)
            }
        }
        try png(albedo, w, h, outDir.appendingPathComponent("\(fab)-final-albedo.png"))
        try png(relief, w, h, outDir.appendingPathComponent("\(fab)-final-relief.png"))
        try png(night, w, h, outDir.appendingPathComponent("\(fab)-final-night.png"))
    }

    /// Sanity numbers (the maps are reviewed by eye too): NaNs, water share,
    /// area-weighted mean albedo, lit share, and how fine the height detail is
    /// (mean height step between neighbouring texels, in metres).
    static func stats(_ m: FinalWorld.Maps, fab: String) {
        let w = m.width, h = m.height
        var nan = 0, water = 0.0, lit = 0.0, wsum = 0.0, step = 0.0, steps = 0.0
        var mean = SIMD3<Double>()
        for y in 0..<h {
            let cw = cos((0.5 - (Double(y) + 0.5) / Double(h)) * .pi)
            for x in 0..<w {
                let i = y * w + x
                let a = SIMD3(Double(m.albedo[i * 4]), Double(m.albedo[i * 4 + 1]), Double(m.albedo[i * 4 + 2]))
                if !a.x.isFinite || !a.y.isFinite || !a.z.isFinite || !m.heightLights[i * 2].isFinite { nan += 1; continue }
                mean += a * cw; wsum += cw
                if m.albedo[i * 4 + 3] > 0.5 { water += cw } else if x + 1 < w {
                    step += Double(abs(m.heightLights[(i + 1) * 2] - m.heightLights[i * 2])); steps += 1
                }
                if abs(m.heightLights[i * 2 + 1]) > 0.02 { lit += cw }
            }
        }
        mean /= max(wsum, 1e-9)
        // Albedo split by water and land (cos-latitude weighted).
        var wa = SIMD3<Double>(), la = SIMD3<Double>(), ww = 0.0, lw = 0.0
        for y in stride(from: 0, to: h, by: 4) {
            let cw = cos((0.5 - (Double(y) + 0.5) / Double(h)) * .pi)
            for x in stride(from: 0, to: w, by: 4) {
                let i = y * w + x
                let a = SIMD3(Double(m.albedo[i * 4]), Double(m.albedo[i * 4 + 1]), Double(m.albedo[i * 4 + 2]))
                if m.albedo[i * 4 + 3] > 0.5 { wa += a * cw; ww += cw } else if a.y < 0.6 { la += a * cw; lw += cw }
            }
        }
        print(String(format: "%@ albedo: water %.3f %.3f %.3f, land %.3f %.3f %.3f", fab,
                     wa.x / max(ww, 1e-9), wa.y / max(ww, 1e-9), wa.z / max(ww, 1e-9),
                     la.x / max(lw, 1e-9), la.y / max(lw, 1e-9), la.z / max(lw, 1e-9)))
        print(String(format: "%@ stats: NaN %d, water %.1f%%, lit %.2f%%, mean albedo %.3f %.3f %.3f, land step %.5f units",
                     fab, nan, water / wsum * 100, lit / wsum * 100, mean.x, mean.y, mean.z, step / max(steps, 1)))
    }

    static func srgb(_ v: Float) -> UInt8 {
        let c = min(max(v, 0), 1)
        let s = c <= 0.0031308 ? c * 12.92 : 1.055 * pow(c, 1 / 2.4) - 0.055
        return UInt8(s * 255 + 0.5)
    }

    static func png(_ px: [UInt8], _ w: Int, _ h: Int, _ url: URL) throws {
        var px = px
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let image = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
    }
}

/// #159: `FINAL_PHOTO=FAC [PHOTO_W=1600 PHOTO_H=1000 PHOTO_SPP=16 FINAL_N=768]`
/// renders the A1 orbit view as a final photo next to the real-time capture.
@MainActor enum FinalPhotoShot {
    static func run(device: MTLDevice, fab: String, outDir: URL) throws {
        let env = ProcessInfo.processInfo.environment
        let w = Int(env["PHOTO_W"] ?? "") ?? 1600, h = Int(env["PHOTO_H"] ?? "") ?? 1000
        let spp = Int(env["PHOTO_SPP"] ?? "") ?? 16
        let n = Int(env["FINAL_N"] ?? "") ?? FinalWorld.defaultFieldResolution
        let seed = env["SEED"].flatMap { UInt64($0, radix: 16) } ?? 0x5EED
        var spec = PlanetSpec.preset(FABCode(fab)!, seed: seed)
        if env["PHOTO_CLEAR"] == "1" { spec.cloudCoverage = 0 }
        if env["PHOTO_UNPOPULATED"] == "1" { spec.population = 0 }
        let r = try PlanetRenderer(device: device, spec: spec, globalFieldResolution: 192, globalLayerSynchronous: true)
        try r.prepareOffscreen()
        r.spinSpeed = 0
        r.camera.altitude = Double(env["ALT"] ?? "") ?? 1.3
        r.camera.yaw = Double(env["YAW"] ?? "") ?? 0.9
        r.camera.pitch = Double(env["PITCH"] ?? "") ?? 0.25
        try r.capturePNG(to: outDir.appendingPathComponent("\(fab)-photo-realtime.png"), width: w, height: h)
        let t0 = Date()
        let world = try FinalWorld(device: device, spec: spec, fieldResolution: n)
        let photo = try FinalPhoto(world: world)
        if env["PHOTO_WEATHER_MAP"] != nil {
            let mw = 1024, mh = 512
            let m = try photo.weatherMap(width: mw)
            var rgb = [UInt8](repeating: 0, count: mw * mh * 4)
            for i in 0..<(mw * mh) {
                let c = UInt8(min(max(m[i].x, 0), 1) * 255), t = UInt8(min(max(m[i].y, 0), 1) * 255)
                rgb[i * 4] = max(c, t); rgb[i * 4 + 1] = c; rgb[i * 4 + 2] = c; rgb[i * 4 + 3] = 255
            }
            let cg = CGContext(data: &rgb, width: mw, height: mh, bitsPerComponent: 8, bytesPerRow: mw * 4,
                               space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            if let im = cg.makeImage(),
               let d = CGImageDestinationCreateWithURL(outDir.appendingPathComponent("\(fab)-weather.png") as CFURL,
                                                       UTType.png.identifier as CFString, 1, nil) {
                CGImageDestinationAddImage(d, im, nil); CGImageDestinationFinalize(d)
            }
            let mean = m.reduce(Float(0)) { $0 + $1.x } / Float(m.count)
            print(String(format: "%@ weather map: mean cloud %.2f (coverage %.2f)", fab, mean, spec.cloudCoverage))
            var bands = ""
            for b in 0..<9 {
                var s: Float = 0
                for y in (b * mh / 9)..<((b + 1) * mh / 9) { for x in 0..<mw { s += m[y * mw + x].x } }
                bands += String(format: " %+3d°:%.2f", 80 - b * 20, s / Float(mw * (mh / 9)))
            }
            print("  zonal" + bands)
            return
        }
        let t1 = Date()
        let px = try photo.render(view: r.finalPhotoView(aspect: Double(w) / Double(h)), width: w, height: h, samples: spp)
        let t2 = Date()
        let exposure = Float(env["EXPOSURE"] ?? "") ?? 6
        guard let img = FinalPhoto.image(px, width: w, height: h, exposure: exposure),
              let dest = CGImageDestinationCreateWithURL(outDir.appendingPathComponent("\(fab)-photo-final.png") as CFURL,
                                                         UTType.png.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, img, nil)
        CGImageDestinationFinalize(dest)
        let lum = px.map { simd_dot($0, SIMD3(0.2126, 0.7152, 0.0722)) }
        let bad = lum.filter { !$0.isFinite }.count
        let sorted = lum.filter(\.isFinite).sorted()
        print(String(format: "%@ photo %dx%d spp %d: world %.1fs, render %.1fs, NaN %d, lum median %.4f p99 %.4f",
                     fab, w, h, spp, t1.timeIntervalSince(t0), t2.timeIntervalSince(t1), bad,
                     sorted[sorted.count / 2], sorted[Int(Double(sorted.count) * 0.99)]))
    }
}
