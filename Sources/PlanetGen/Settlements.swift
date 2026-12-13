import Foundation
import simd

/// Civilisation on the global grid: where people live, their cities and the
/// roads between them. Deterministic per seed; pure CPU, no Metal.
///
/// Placement follows what draws real settlement: mild climate, enough rain
/// (or a river), flat lowland, coasts, river mouths and confluences. Cities
/// are picked greedily by suitability with a spacing rule that shrinks with
/// population (central-place spacing); sizes follow a rank–size (Zipf) law.
/// Roads join each city to its nearest neighbours along the cheapest path
/// over land (slope and height cost, rivers and sea block).
public struct Settlements: Sendable {
    public struct City: Sendable, Equatable {
        public let cell: Int
        public let direction: SIMD3<Double>
        /// Relative size 0...1 (largest city = 1).
        public let size: Float
        public let coastal: Bool
    }

    /// Settlement density per cell 0...1 (rural lights, farmland), before cities.
    public let density: [Float]
    public let cities: [City]
    /// Road segments as cell-index pairs (adjacent cells), deduplicated.
    public let roads: [(Int, Int)]

    public struct Parameters: Sendable {
        public var population: Float = 0.45
        public var seed: UInt64 = 0
        /// km per height unit (for slope cost).
        public var kmPerUnit: Float = 10
        public init() {}
    }

    public static func compute(grid: CubeGrid, heights: [Float], seaLevel: Float, neighbours nb: [Int32],
                               temperature: [Float], rain: [Float], river: [Float], lake: [Float],
                               parameters p: Parameters) -> Settlements {
        let n = grid.cellCount
        guard p.population > 0.001, seaLevel > -1 else { return Settlements(density: [Float](repeating: 0, count: n), cities: [], roads: []) }
        let land = (0..<n).map { heights[$0] > seaLevel && lake[$0] < -1e8 }
        // Suitability per land cell.
        var suit = [Float](repeating: 0, count: n)
        var coastal = [Bool](repeating: false, count: n)
        for c in 0..<n where land[c] {
            let t = temperature[c], r = rain[c]
            // Comfortable 8–24 °C, falling off to zero near -5 and 35 °C.
            let warm = smooth(-5, 10, t) * (1 - smooth(26, 36, t))
            // Water: rain, or a river (oases along rivers in deserts).
            let water = max(smooth(0.08, 0.35, r), min(1, river[c] * 1.5))
            let km = (heights[c] - seaLevel) * p.kmPerUnit
            var slope: Float = 0
            var sea = false, riverNear = false
            for k in 0..<8 {
                let d = Int(nb[c * 8 + k])
                slope = max(slope, abs(heights[d] - heights[c]) * p.kmPerUnit)
                if !land[d] { sea = true }
                if river[d] > 0.2 { riverNear = true }
            }
            coastal[c] = sea
            let low = 1 - smooth(0.4, 3.0, km)
            let flat = 1 - smooth(0.15, 1.2, slope)
            var s = warm * water * (0.25 + 0.75 * low) * (0.2 + 0.8 * flat)
            // Coasts, rivers and river mouths attract trade and farming.
            if sea { s *= 1.25 }
            if river[c] > 0 || riverNear { s *= 1.2 + 0.5 * river[c] }
            if sea && river[c] > 0 { s *= 1.3 }
            // Seeded jitter so equal land does not settle uniformly.
            s *= 0.75 + 0.5 * hash01(UInt64(c), p.seed)
            suit[c] = s
        }
        // Normalise to the 95th percentile of land so a few prime spots do not
        // push all other land towards zero.
        let landSuit = (0..<n).filter { land[$0] }.map { suit[$0] }.sorted()
        let ref = max(landSuit.isEmpty ? 1 : landSuit[Int(Double(landSuit.count - 1) * 0.95)], 1e-6)
        for c in 0..<n { suit[c] = min(1, suit[c] / ref) }

        // Rural density: suitability shaped by population (more people → more land settled).
        let density = (0..<n).map { c -> Float in
            guard land[c] else { return 0 }
            let threshold = 0.55 - 0.45 * p.population
            return smooth(threshold, threshold + 0.35, suit[c]) * (0.3 + 0.7 * p.population)
        }

        // Cities: greedy by suitability with minimum spacing (radians).
        let landCount = land.filter { $0 }.count
        // About 4 cities per 5000 land cells (n = 192) at low population, up to ~45.
        let target = max(3, Int(Float(landCount) / 5000 * (4 + 90 * p.population * p.population)))
        let spacing = 0.06 * Double(1.6 - p.population)
        let order = (0..<n).filter { land[$0] && suit[$0] > 0.25 }.sorted { suit[$0] > suit[$1] }
        var picked: [Int] = []
        var pickedDirs: [SIMD3<Double>] = []
        for c in order {
            if picked.count >= target { break }
            let d = grid.direction(c)
            let cosMin = cos(spacing)
            if pickedDirs.contains(where: { simd_dot($0, d) > cosMin }) { continue }
            picked.append(c); pickedDirs.append(d)
        }
        // Rank–size: k-th city ~ 1 / k^0.9, scaled by local suitability.
        var cities: [City] = []
        for (k, c) in picked.enumerated() {
            let size = max(0.12, Float(pow(Double(k + 1), -0.7))) * (0.6 + 0.4 * suit[c])
            cities.append(City(cell: c, direction: pickedDirs[k], size: size, coastal: coastal[c]))
        }
        if let m = cities.map(\.size).max(), m > 0 {
            cities = cities.map { City(cell: $0.cell, direction: $0.direction, size: $0.size / m, coastal: $0.coastal) }
        }

        // Roads: each city to its 2–3 nearest (by angle), cheapest land path (Dijkstra, bounded).
        var roadSet = Set<Int64>()
        let links = p.population > 0.5 ? 3 : 2
        for (i, a) in cities.enumerated() {
            let near = cities.indices.filter { $0 != i }
                .sorted { simd_dot(cities[$0].direction, a.direction) > simd_dot(cities[$1].direction, a.direction) }
                .prefix(links)
            for j in near where j > i || !near.contains(i) {
                let b = cities[j]
                // Skip links across oceans or very far.
                if acos(min(1, simd_dot(a.direction, b.direction))) > spacing * 4 { continue }
                if let path = landPath(from: a.cell, to: b.cell, grid: grid, heights: heights, land: land,
                                       river: river, nb: nb, kmPerUnit: p.kmPerUnit, limit: spacing * 5) {
                    for (u, v) in zip(path, path.dropFirst()) {
                        let key = Int64(min(u, v)) << 32 | Int64(max(u, v))
                        roadSet.insert(key)
                    }
                }
            }
        }
        let roads = roadSet.sorted().map { (Int($0 >> 32), Int($0 & 0xFFFF_FFFF)) }
        return Settlements(density: density, cities: cities, roads: roads)
    }

    /// Dijkstra over land cells; cost grows with slope, river crossings cost a bridge.
    static func landPath(from s: Int, to t: Int, grid: CubeGrid, heights: [Float], land: [Bool], river: [Float],
                         nb: [Int32], kmPerUnit: Float, limit: Double) -> [Int]? {
        let target = grid.direction(t)
        let start = grid.direction(s)
        let cosLimit = cos(limit)
        var dist: [Int: Float] = [s: 0]
        var prev: [Int: Int] = [:]
        var heap = MinHeap()
        heap.push(0, Int32(s))
        var visited = Set<Int>()
        while let (dc, c32) = heap.pop() {
            let c = Int(c32)
            if c == t { break }
            if visited.contains(c) { continue }
            visited.insert(c)
            if visited.count > 40_000 { return nil }
            for k in 0..<8 {
                let d = Int(nb[c * 8 + k])
                guard land[d], !visited.contains(d) else { continue }
                let dd = grid.direction(d)
                // Stay inside the corridor around the two cities.
                if simd_dot(dd, start) < cosLimit && simd_dot(dd, target) < cosLimit { continue }
                let step: Float = k < 4 ? 1 : 1.414
                let climb = abs(heights[d] - heights[c]) * kmPerUnit
                let cost = step * (1 + climb * 12) + (river[d] > 0.3 ? 4 : 0)
                let nd = dc + cost
                if nd < dist[d] ?? .infinity {
                    dist[d] = nd; prev[d] = c
                    heap.push(nd, Int32(d))
                }
            }
        }
        guard prev[t] != nil else { return nil }
        var path = [t]
        var c = t
        while let p = prev[c] { path.append(p); c = p }
        return path.reversed()
    }

    static func smooth(_ a: Float, _ b: Float, _ x: Float) -> Float {
        let t = min(max((x - a) / (b - a), 0), 1)
        return t * t * (3 - 2 * t)
    }

    static func hash01(_ x: UInt64, _ seed: UInt64) -> Float {
        var z = x &* 0x9E3779B97F4A7C15 ^ seed &+ 0x632BE59BD9B4E019
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return Float((z ^ (z >> 31)) >> 40) / Float(1 << 24)
    }
}

