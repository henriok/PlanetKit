import CoreGraphics
import Foundation
import Metal
@_spi(Diagnostics) import PlanetRender

/// #91: `GALLERY=1 planet-shots <dir> [w h]` renders every reference scene
/// into `<dir>/index.html`, grouped like the test matrix. Scenes that drift
/// from their committed golden (`Tests/PlanetRenderTests/Golden`) are
/// flagged with the ΔE numbers and a heat map, so a release shows what changed.
enum Gallery {
    @MainActor
    static func run(device: MTLDevice, outDir: URL, width: Int, height: Int, goldenDir: URL) throws {
        let img = outDir.appendingPathComponent("img")
        try FileManager.default.createDirectory(at: img, withIntermediateDirectories: true)
        var sections: [String] = []
        var changed = 0
        for group in ReferenceScene.Group.allCases {
            var cards: [String] = []
            for scene in ReferenceScene.all where scene.group == group {
                let t0 = Date()
                let image = try scene.image(device: device, width: width, height: height)
                try image.writePNG(to: img.appendingPathComponent("\(scene.id).png"))
                var note = ""
                if let golden = CGImage.read(from: goldenDir.appendingPathComponent("\(scene.id).png")) {
                    let small = try scene.image(device: device, width: golden.width, height: golden.height)
                    let diff = ImageDiff(expected: golden, actual: small)
                    if !diff.passes() {
                        changed += 1
                        try diff.heatMap()?.writePNG(to: img.appendingPathComponent("\(scene.id)-diff.png"))
                        note = "<p class=changed>Changed: \(diff)</p><img class=diff src=\"img/\(scene.id)-diff.png\" alt=\"difference\">"
                    }
                } else {
                    note = "<p class=changed>New scene (no golden yet)</p>"
                }
                print(String(format: "%@  %.1fs", scene.id, Date().timeIntervalSince(t0)))
                cards.append("""
                <figure id="\(scene.id)"><a href="img/\(scene.id).png"><img src="img/\(scene.id).png" alt="\(escape(scene.title))" loading=lazy></a>
                <figcaption>\(escape(scene.title)) <code>\(scene.id)</code></figcaption>\(note)</figure>
                """)
            }
            sections.append("<h2>\(group.rawValue.capitalized)</h2><div class=grid>\(cards.joined(separator: "\n"))</div>")
        }
        let version = (try? String(contentsOf: goldenDir.appendingPathComponent("../../../CHANGELOG.md"), encoding: .utf8))
            .flatMap { $0.firstMatch(of: /## \[(\d+\.\d+\.\d+)\]/).map { String($0.1) } } ?? "main"
        let html = """
        <!doctype html><html lang=en><meta charset=utf-8><meta name=viewport content="width=device-width,initial-scale=1">
        <title>PlanetKit gallery</title>
        <style>
        body{background:#07080c;color:#d8dce6;font:15px -apple-system,system-ui,sans-serif;margin:0;padding:24px 32px}
        h1{font-weight:600;margin:0 0 4px}h2{font-weight:500;margin:32px 0 12px;border-bottom:1px solid #222;padding-bottom:6px}
        .meta{color:#8a90a0;margin:0}.grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(320px,1fr));gap:18px}
        figure{margin:0;background:#0e1016;border-radius:8px;overflow:hidden}figure img{width:100%;display:block}
        figcaption{padding:8px 10px}code{color:#7f8799;font-size:12px;margin-left:6px}
        .changed{color:#ffb454;margin:0 10px 8px;font-size:13px}.diff{opacity:.85}
        </style>
        <h1>PlanetKit gallery</h1>
        <p class=meta>Version \(version) · \(ReferenceScene.all.count) reference scenes · \(changed) changed against the goldens · rendered \(ISO8601DateFormatter().string(from: Date()))</p>
        \(sections.joined(separator: "\n"))
        </html>
        """
        try html.write(to: outDir.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        print("gallery: \(ReferenceScene.all.count) scenes, \(changed) changed → \(outDir.path)/index.html")
    }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
    }
}
