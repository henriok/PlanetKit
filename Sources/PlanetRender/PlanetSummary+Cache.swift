import CryptoKit
import Foundation
import PlanetCore
import simd

/// Disk form of a summary: a small JSON header plus the raw map bytes.
/// Reading is a memcpy, so a cached system opens in a few milliseconds.
extension PlanetSummary {
    /// Format version; bump when the layout or the summary shaders change
    /// enough that cached summaries should be rebuilt (see RELEASING.md).
    public static let cacheVersion = 2

    struct Header: Codable {
        var version: Int
        var spec: PlanetSpec
        var mapWidth: Int, mapHeight: Int
        var hasEmission: Bool
        var meanColor: [Float], albedo: Float
        var atmosphereColor: [Float], atmosphereDensity: Float
        var ringInner: Float, ringOuter: Float, ringCount: Int, ringColor: [Float]
    }

    /// Serialises the summary (header, colour map, emission map, ring profile).
    public func encoded() throws -> Data {
        let h = Header(version: Self.cacheVersion, spec: spec, mapWidth: mapWidth, mapHeight: mapHeight,
                       hasEmission: !emission.isEmpty,
                       meanColor: [meanColor.x, meanColor.y, meanColor.z], albedo: albedo,
                       atmosphereColor: [atmosphereColor.x, atmosphereColor.y, atmosphereColor.z],
                       atmosphereDensity: atmosphereDensity, ringInner: ringInner, ringOuter: ringOuter,
                       ringCount: ringDensity.count, ringColor: [ringColor.x, ringColor.y, ringColor.z])
        let json = try JSONEncoder().encode(h)
        var out = Data("PKSM".utf8)
        withUnsafeBytes(of: UInt32(json.count).littleEndian) { out.append(contentsOf: $0) }
        out.append(json)
        out.append(contentsOf: map)
        out.append(contentsOf: emission)
        ringDensity.withUnsafeBytes { out.append(contentsOf: $0) }
        return out
    }

    /// Reads `encoded()` data. Throws for other versions or damaged data.
    public init(cacheData data: Data) throws {
        func fail(_ why: String) -> Error {
            DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Summary cache: \(why)"))
        }
        guard data.count >= 8, data.prefix(4) == Data("PKSM".utf8) else { throw fail("not a summary") }
        let len = Int(data.subdata(in: 4..<8).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian)
        guard data.count >= 8 + len else { throw fail("truncated header") }
        let h = try JSONDecoder().decode(Header.self, from: data.subdata(in: 8..<(8 + len)))
        guard h.version == Self.cacheVersion else { throw fail("version \(h.version), expected \(Self.cacheVersion)") }
        let mapBytes = h.mapWidth * h.mapHeight * 4
        let emitBytes = h.hasEmission ? mapBytes : 0
        var o = 8 + len
        guard h.mapWidth > 0, h.mapHeight > 0, data.count == o + mapBytes + emitBytes + h.ringCount * 4,
              h.meanColor.count == 3, h.atmosphereColor.count == 3, h.ringColor.count == 3 else { throw fail("size mismatch") }
        let map = [UInt8](data.subdata(in: o..<(o + mapBytes))); o += mapBytes
        let emission = [UInt8](data.subdata(in: o..<(o + emitBytes))); o += emitBytes
        let ring = data.subdata(in: o..<data.count).withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        self.init(spec: h.spec, map: map, mapWidth: h.mapWidth, mapHeight: h.mapHeight, emission: emission,
                  meanColor: SIMD3(h.meanColor[0], h.meanColor[1], h.meanColor[2]), albedo: h.albedo,
                  atmosphereColor: SIMD3(h.atmosphereColor[0], h.atmosphereColor[1], h.atmosphereColor[2]),
                  atmosphereDensity: h.atmosphereDensity, ringInner: h.ringInner, ringOuter: h.ringOuter,
                  ringDensity: ring, ringColor: SIMD3(h.ringColor[0], h.ringColor[1], h.ringColor[2]))
    }

    /// Stable cache key for a spec and build options (SHA-256, hex). Changes
    /// with any spec field, the options and `cacheVersion`.
    public static func cacheKey(spec: PlanetSpec, options: SummaryOptions = .standard) -> String {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        var data = (try? enc.encode(spec)) ?? Data()
        data.append((try? enc.encode(options)) ?? Data())
        data.append(Data("v\(cacheVersion)".utf8))
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
