import CoreGraphics
import Foundation
import Metal
@_spi(Diagnostics) @testable import PlanetRender
import Testing

/// #91: every reference scene against its committed golden image.
///
/// Goldens live in `Tests/PlanetRenderTests/Golden/<id>.png` (240 × 150).
/// After an intended visual change, re-record them and review the diff:
///
///     RECORD_GOLDEN=1 swift test --filter GoldenImageTests
///     git diff --stat Tests/PlanetRenderTests/Golden
///
/// A failing scene writes `expected`, `actual` and a ΔE heat map to
/// `builds/golden-diff/`. `GOLDEN=<prefix>` limits the run to some scenes.
@Suite(.serialized) struct GoldenImageTests {
    static let width = 240, height = 150
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    static let goldenDir = root.appendingPathComponent("Golden")
    static let diffDir = root.appendingPathComponent("../../builds/golden-diff").standardizedFileURL

    @MainActor @Test func referenceScenesMatchGoldens() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let env = ProcessInfo.processInfo.environment
        let record = env["RECORD_GOLDEN"] != nil
        let only = env["GOLDEN"]
        try FileManager.default.createDirectory(at: Self.goldenDir, withIntermediateDirectories: true)
        var failures: [String] = []
        // GOLDEN_REPORT=<file>: metrics for every scene, to tune tolerances on another GPU (#134).
        var report = ["scene\tmeanDeltaE\tp99DeltaE\tchangedPercent\tpasses"]
        defer {
            if let path = env["GOLDEN_REPORT"] {
                try? (report.joined(separator: "\n") + "\n").write(toFile: path, atomically: true, encoding: .utf8)
            }
        }
        for scene in ReferenceScene.all where only.map({ scene.id.hasPrefix($0) }) ?? true {
            let image = try scene.image(device: device, width: Self.width, height: Self.height)
            let url = Self.goldenDir.appendingPathComponent("\(scene.id).png")
            guard !record, let golden = CGImage.read(from: url) else {
                try image.writePNG(to: url)
                if !record { failures.append("\(scene.id): no golden yet (recorded now, commit it)") }
                continue
            }
            let diff = ImageDiff(expected: golden, actual: image)
            report.append(String(format: "%@\t%.3f\t%.2f\t%.3f\t%@", scene.id, diff.meanDeltaE, diff.p99DeltaE,
                                 diff.changedFraction * 100, diff.passes() ? "yes" : "no"))
            if !diff.passes() {
                failures.append("\(scene.id): \(diff)")
                try FileManager.default.createDirectory(at: Self.diffDir, withIntermediateDirectories: true)
                try golden.writePNG(to: Self.diffDir.appendingPathComponent("\(scene.id)-expected.png"))
                try image.writePNG(to: Self.diffDir.appendingPathComponent("\(scene.id)-actual.png"))
                try diff.heatMap()?.writePNG(to: Self.diffDir.appendingPathComponent("\(scene.id)-diff.png"))
            }
        }
        #expect(failures.isEmpty, "Golden mismatches (see builds/golden-diff):\n\(failures.joined(separator: "\n"))")
    }

    @Test func diffIsZeroForTheSameImageAndSeesAChange() throws {
        func solid(_ r: UInt8, _ g: UInt8, _ b: UInt8, patch: Bool = false) -> CGImage {
            var px = [UInt8](repeating: 0, count: 32 * 32 * 4)
            for i in 0..<(32 * 32) {
                let inPatch = patch && (i % 32) < 16 && (i / 32) < 16
                px[i * 4] = inPatch ? 255 - r : r; px[i * 4 + 1] = g; px[i * 4 + 2] = b; px[i * 4 + 3] = 255
            }
            return px.withUnsafeMutableBytes {
                CGContext(data: $0.baseAddress, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 128,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.makeImage()!
            }
        }
        let a = solid(40, 90, 200)
        #expect(ImageDiff(expected: a, actual: a).meanDeltaE == 0)
        let changed = ImageDiff(expected: a, actual: solid(40, 90, 200, patch: true))
        #expect(!changed.passes(), "a quarter of the image changed colour (\(changed))")
        #expect(changed.changedFraction > 0.15 && changed.changedFraction < 0.35)
    }
}
