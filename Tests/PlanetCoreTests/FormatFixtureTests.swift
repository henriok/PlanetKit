import Foundation
@testable import PlanetCore
import Testing

/// #135: the file formats are frozen for 1.x. Each fixture in
/// `Fixtures/Format` was written once by the release that introduced its
/// version and must keep opening, unchanged in meaning, in every later
/// release. Never re-record an existing fixture; add a new one instead.
///
/// A missing fixture is written when `RECORD_FORMAT_FIXTURES=1` is set:
///
///     RECORD_FORMAT_FIXTURES=1 swift test --filter FormatFixtureTests
@Suite struct FormatFixtureTests {
    static let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("Fixtures/Format")

    /// File name, the version it must be written with, the system it was
    /// recorded from, and what must still be there after decoding.
    static let systems: [(file: String, version: Int, make: @Sendable () -> PlanetSystem,
                          holds: @Sendable (PlanetSystem) -> Bool)] = [
        ("v1-sol", 1, { .sol }, { $0.bodies.count == 8 && !$0.isHierarchical }),
        ("v2-pluto-charon", 2, { .plutoCharon }, { !$0.barycentres.isEmpty }),
        ("v3-gaia-bh1", 3, { .gaiaBH1 }, { $0.blackHole != nil }),
        ("v4-vela-pulsar", 4, { .velaPulsar }, { $0.neutronStar != nil }),
        ("v4-w-ursae-majoris", 4, { .wUrsaeMajoris }, { $0.closeBinary != nil }),
        ("v4-ring-nebula", 4, { .ringNebula }, { $0.nebula != nil }),
        ("v4-sol-comets", 4, { .solWithComets }, { !$0.comets.isEmpty }),
        ("v4-hl-tauri", 4, { .hlTauri }, { $0.protoplanetaryDisk != nil }),
        ("v4-betelgeuse-wind", 4, { .betelgeuseSupergiant }, { $0.starWind != nil }),
    ]

    static var record: Bool { ProcessInfo.processInfo.environment["RECORD_FORMAT_FIXTURES"] != nil }

    static func fixture(_ name: String, ext: String, recording data: () throws -> Data) throws -> Data {
        let url = dir.appendingPathComponent("\(name).\(ext)")
        if !FileManager.default.fileExists(atPath: url.path) {
            try #require(record, "missing fixture \(url.lastPathComponent); record it with RECORD_FORMAT_FIXTURES=1")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try data().write(to: url)
        }
        return try Data(contentsOf: url)
    }

    @Test(arguments: systems.map(\.file))
    func systemFixtureStillOpens(_ file: String) throws {
        let entry = try #require(Self.systems.first { $0.file == file })
        let data = try Self.fixture(file, ext: PlanetSystemDocument.fileExtension) {
            try PlanetSystemDocument(system: entry.make()).encoded()
        }
        let doc = try PlanetSystemDocument.decode(data)
        #expect(doc.version == entry.version, "\(file) must stay a version \(entry.version) file")
        #expect(entry.holds(doc.system), "\(file) lost the content that defines its version")
        // Writing it again keeps the lowest version that holds it, and reads back the same.
        let again = try PlanetSystemDocument.decode(doc.encoded())
        #expect(again == doc)
        #expect(again.version == entry.version)
    }

    @Test func everyVersionHasAFixture() {
        let versions = Set(Self.systems.map(\.version))
        #expect(versions == Set(1...PlanetSystemDocument.currentVersion),
                "add a fixture for every new .planetsystem version")
        #expect(PlanetDocument.currentVersion == 1, "add a .planet fixture for the new version")
    }

    @Test func planetFixtureStillOpens() throws {
        let data = try Self.fixture("v1-earth", ext: "planet") {
            try PlanetDocument(spec: .preset(FABCode("FAC")!, seed: 24301)).encoded()
        }
        let doc = try PlanetDocument.decode(data)
        #expect(doc.version == 1)
        #expect(doc.spec.fab.description == "FAC")
        #expect(try PlanetDocument.decode(doc.encoded()) == doc)
    }

    /// Newer files are rejected rather than half-read.
    @Test func newerVersionIsRejected() throws {
        let data = try Self.fixture("v1-sol", ext: PlanetSystemDocument.fileExtension) {
            try PlanetSystemDocument(system: .sol).encoded()
        }
        var json = try #require(String(data: data, encoding: .utf8))
        json = json.replacingOccurrences(of: "\"version\" : 1", with: "\"version\" : \(PlanetSystemDocument.currentVersion + 1)")
        #expect(throws: PlanetDocument.LoadError.self) { _ = try PlanetSystemDocument.decode(Data(json.utf8)) }
    }

    /// Files written by PlanetGen (#140), copied from its frozen
    /// `Tests/Fixtures`. They must open in PlanetKit too, keep the version in
    /// their name and survive a save, so a format break fails here first.
    static let planetGenDir = dir.deletingLastPathComponent().appendingPathComponent("PlanetGen")

    static var planetGenFiles: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: planetGenDir.path)) ?? []).sorted()
    }

    @Test func planetGenFixturesArePresent() {
        #expect(Self.planetGenFiles.count >= 14)
        let versions = Set(Self.planetGenFiles.compactMap { name in
            name.hasSuffix(".planetsystem") ? Int(name.dropFirst().prefix { $0.isNumber }) : nil
        })
        #expect(versions == Set(1...PlanetSystemDocument.currentVersion))
    }

    @Test(arguments: planetGenFiles)
    func planetGenFixtureOpens(_ file: String) throws {
        let data = try Data(contentsOf: Self.planetGenDir.appendingPathComponent(file))
        let version = try #require(Int(file.dropFirst().prefix { $0.isNumber }), "name must start with vN-")
        if file.hasSuffix(".planet") {
            let doc = try PlanetDocument.decode(data)
            #expect(doc.version == version)
            #expect(try PlanetDocument.decode(doc.encoded()) == doc)
        } else {
            let doc = try PlanetSystemDocument.decode(data)
            #expect(doc.version == version, "\(file) must stay a version \(version) file")
            let again = try PlanetSystemDocument.decode(doc.encoded())
            #expect(again == doc)
            #expect(again.version == version)
        }
    }

    /// Every complete JSON sample in `docs/PLANET_FORMAT.md` opens (#140).
    @Test func formatDocExamplesDecode() throws {
        let doc = Self.dir.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("docs/PLANET_FORMAT.md")
        let text = try String(contentsOf: doc, encoding: .utf8)
        let blocks = text.components(separatedBy: "```json\n").dropFirst()
            .compactMap { $0.components(separatedBy: "\n```").first }
        var systems: Set<Int> = []
        // Samples that shorten a body to `"spec": { }` show structure only.
        for json in blocks where json.contains("\"format\": \"planetgen.system\"") && !json.contains("\"spec\": { }") {
            let d = try PlanetSystemDocument.decode(Data(json.utf8))
            systems.insert(d.version)
        }
        #expect(systems.count >= 3)
        #expect(systems.contains(PlanetSystemDocument.currentVersion), "document an example of the newest version")
    }
}
