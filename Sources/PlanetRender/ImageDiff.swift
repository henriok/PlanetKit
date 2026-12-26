import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Perceptual comparison of two renders (#91), for golden-image tests and
/// the gallery's "what changed" view.
///
/// Both images are drawn into sRGB at the same size and converted to CIE Lab
/// (D65). The per-pixel difference is CIE76 ΔE: about 1 is just noticeable,
/// 2–3 is visible side by side, above 10 is a different colour. A small
/// 3 × 3 tolerance window forgives one-pixel shifts of sharp edges (stars,
/// orbit lines) that the eye does not see as a change.
@_spi(Diagnostics) public struct ImageDiff: Sendable, CustomStringConvertible {
    /// Mean ΔE over all pixels.
    public let meanDeltaE: Double
    /// 99th-percentile ΔE: what the worst visible region looks like.
    public let p99DeltaE: Double
    /// Share of pixels with ΔE above `visibleDeltaE` (0 … 1).
    public let changedFraction: Double
    /// ΔE per pixel, row-major, `width × height`.
    public let deltaE: [Float]
    public let width: Int
    public let height: Int

    /// Above this a pixel counts as visibly changed.
    public static let visibleDeltaE: Float = 6

    public var description: String {
        String(format: "mean ΔE %.2f, p99 ΔE %.1f, changed %.2f %%", meanDeltaE, p99DeltaE, changedFraction * 100)
    }

    /// Thresholds a render must stay within against its golden.
    public struct Tolerance: Sendable {
        public var meanDeltaE: Double
        public var p99DeltaE: Double
        public var changedFraction: Double
        public init(meanDeltaE: Double = 1.0, p99DeltaE: Double = 12, changedFraction: Double = 0.01) {
            self.meanDeltaE = meanDeltaE
            self.p99DeltaE = p99DeltaE
            self.changedFraction = changedFraction
        }
        public static let standard = Tolerance()
    }

    public func passes(_ t: Tolerance = .standard) -> Bool {
        meanDeltaE <= t.meanDeltaE && p99DeltaE <= t.p99DeltaE && changedFraction <= t.changedFraction
    }

    /// Compares `actual` with `expected`, resampled to `expected`'s size.
    public init(expected: CGImage, actual: CGImage) {
        let w = expected.width, h = expected.height
        let a = Self.lab(expected, w, h), b = Self.lab(actual, w, h)
        var d = [Float](repeating: 0, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                let i = y * w + x
                // Best match within the 3 × 3 neighbourhood, both ways round.
                var best = Float.greatestFiniteMagnitude, back = Float.greatestFiniteMagnitude
                for dy in -1...1 {
                    let yy = min(max(y + dy, 0), h - 1)
                    for dx in -1...1 {
                        let j = yy * w + min(max(x + dx, 0), w - 1)
                        best = min(best, Self.distance(a, i, b, j))
                        back = min(back, Self.distance(b, i, a, j))
                    }
                }
                d[i] = max(best, back)
            }
        }
        deltaE = d
        width = w
        height = h
        meanDeltaE = Double(d.reduce(0, +)) / Double(max(d.count, 1))
        let sorted = d.sorted()
        p99DeltaE = Double(sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.99))])
        changedFraction = Double(d.filter { $0 > Self.visibleDeltaE }.count) / Double(max(d.count, 1))
    }

    /// Heat map of the difference: black = same, red to yellow = changed.
    public func heatMap() -> CGImage? {
        var px = [UInt8](repeating: 0, count: width * height * 4)
        for i in 0..<deltaE.count {
            let t = min(deltaE[i] / 20, 1)
            px[i * 4] = UInt8(255 * min(t * 2, 1))
            px[i * 4 + 1] = UInt8(255 * max(t * 2 - 1, 0))
            px[i * 4 + 3] = 255
        }
        let info = CGImageAlphaInfo.noneSkipLast.rawValue
        return px.withUnsafeMutableBytes { buf in
            CGContext(data: buf.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info)?.makeImage()
        }
    }

    // MARK: Colour

    private static func distance(_ a: [SIMD3<Float>], _ i: Int, _ b: [SIMD3<Float>], _ j: Int) -> Float {
        let v = a[i] - b[j]
        return (v * v).sum().squareRoot()
    }

    /// Lab values of `image` drawn at `w × h`.
    static func lab(_ image: CGImage, _ w: Int, _ h: Int) -> [SIMD3<Float>] {
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let info = CGImageAlphaInfo.noneSkipLast.rawValue
        px.withUnsafeMutableBytes { buf in
            let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info)
            ctx?.interpolationQuality = .high
            ctx?.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        func lin(_ c: UInt8) -> Float {
            let v = Float(c) / 255
            return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        func f(_ t: Float) -> Float { t > 0.008856 ? cbrt(t) : 7.787 * t + 16 / 116 }
        var out = [SIMD3<Float>](repeating: .zero, count: w * h)
        for i in 0..<(w * h) {
            let r = lin(px[i * 4]), g = lin(px[i * 4 + 1]), b = lin(px[i * 4 + 2])
            let x = (0.4124 * r + 0.3576 * g + 0.1805 * b) / 0.95047
            let y = 0.2126 * r + 0.7152 * g + 0.0722 * b
            let z = (0.0193 * r + 0.1192 * g + 0.9505 * b) / 1.08883
            let fx = f(x), fy = f(y), fz = f(z)
            out[i] = SIMD3(116 * fy - 16, 500 * (fx - fy), 200 * (fy - fz))
        }
        return out
    }
}

@_spi(Diagnostics) public extension CGImage {
    /// Writes the image as PNG.
    func writePNG(to url: URL) throws {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(dest, self, nil)
        guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
    }

    /// Reads a PNG (or any ImageIO format).
    static func read(from url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }
}
