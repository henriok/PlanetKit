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
    /// Development 0...1 per cell (heartlands high, frontier low).
    public var region: [Float] = []
    /// Built-up share 0...1 per cell, grown from each city along cheap
    /// terrain (roads, coasts, valleys); empty without population.
    public var urban: [Float] = []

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

        // Development: people cluster in a few heartlands (history, trade,
        // politics), not evenly over all good land. Seeded blobs of varied
        // reach and weight; low population gives fewer, more isolated cores.
        let landCells = (0..<n).filter { land[$0] && suit[$0] > 0.4 }
        var region = [Float](repeating: 0.06, count: n)
        if !landCells.isEmpty {
            let cores = 4 + Int(p.population * 14)
            for k in 0..<cores {
                let c = landCells[Int(hash01(UInt64(k) &* 7919, p.seed) * Float(landCells.count - 1))]
                let centre = grid.direction(c)
                let reach = 0.12 + 0.35 * Double(hash01(UInt64(k) &* 104_729, p.seed))
                let weight = 0.3 + 0.7 * hash01(UInt64(k) &* 15_485_863, p.seed)
                let cosMax = cos(reach * 2.5)
                for c2 in 0..<n where land[c2] {
                    let dot = simd_dot(grid.direction(c2), centre)
                    guard dot > cosMax else { continue }
                    let a = acos(min(1, dot)) / reach
                    region[c2] = max(region[c2], weight * Float(exp(-a * a)))
                }
            }
        }

        // Rural density: suitability within developed regions.
        let density = (0..<n).map { c -> Float in
            guard land[c] else { return 0 }
            let v = suit[c] * region[c]
            let threshold = 0.25 - 0.18 * p.population
            return smooth(threshold, threshold + 0.4, v) * (0.3 + 0.7 * p.population)
        }

        // Cities: greedy by suitability × development. Spacing is tight in
        // the heartlands and wide in the periphery, so cores grow dense
        // urban clusters while the frontier has a few lonely towns.
        let landCount = land.filter { $0 }.count
        let target = max(3, Int(Float(landCount) / 5000 * (6 + 120 * p.population * p.population)))
        let base = 0.05 * Double(1.6 - p.population)
        let score = (0..<n).map { suit[$0] * (0.15 + 0.85 * region[$0]) }
        let order = (0..<n).filter { land[$0] && score[$0] > 0.05 }.sorted { score[$0] > score[$1] }
        var picked: [Int] = []
        var pickedDirs: [SIMD3<Double>] = []
        for c in order {
            if picked.count >= target { break }
            let d = grid.direction(c)
            let cosMin = cos(base * Double(1.8 - 1.4 * region[c]))
            if pickedDirs.contains(where: { simd_dot($0, d) > cosMin }) { continue }
            picked.append(c); pickedDirs.append(d)
        }
        // Sizes: steep rank–size (Zipf exponent ~1.1) with lognormal-like
        // scatter, then a primacy boost for each heartland's best city, so a
        // few metropolises dwarf a long tail of towns.
        var sizes = picked.enumerated().map { k, c -> Float in
            let jitter = Float(exp(Double(hash01(UInt64(c), p.seed &+ 99) - 0.5) * 1.6))
            return Float(pow(Double(k + 1), -1.1)) * jitter * (0.3 + 0.7 * region[c])
        }
        let byRank = sizes.indices.sorted { sizes[$0] > sizes[$1] }
        var cities: [City] = []
        let m = max(byRank.first.map { sizes[$0] } ?? 0, 1e-6)
        for i in sizes.indices { sizes[i] = min(1, sizes[i] / m) }
        for (i, c) in picked.enumerated() {
            cities.append(City(cell: c, direction: pickedDirs[i], size: sizes[i], coastal: coastal[c]))
        }
        cities.sort { $0.size > $1.size }

        // Roads, hierarchical: every town joins its nearest larger city; the
        // big cities (top 15 %) also join their two nearest big neighbours.
        // This gives trunk lines between metropolises and spurs to towns,
        // instead of an even mesh.
        var roadSet = Set<Int64>()
        func link(_ a: City, _ b: City, _ limit: Double) {
            let ang = acos(min(1, simd_dot(a.direction, b.direction)))
            if ang > limit { return }
            if let path = landPath(from: a.cell, to: b.cell, grid: grid, heights: heights, land: land,
                                   river: river, nb: nb, kmPerUnit: p.kmPerUnit, limit: ang * 1.3 + 0.02) {
                for (u, v) in zip(path, path.dropFirst()) {
                    roadSet.insert(Int64(min(u, v)) << 32 | Int64(max(u, v)))
                }
            }
        }
        let bigCount = max(2, cities.count * 15 / 100)
        for i in 1..<max(cities.count, 1) {
            let a = cities[i]
            // Towns in the periphery are often unconnected.
            if a.size < 0.02 && region[a.cell] < 0.15 { continue }
            if let j = (0..<i).max(by: { simd_dot(cities[$0].direction, a.direction) < simd_dot(cities[$1].direction, a.direction) }) {
                link(a, cities[j], base * 3)
            }
        }
        for i in 0..<min(bigCount, cities.count) {
            let a = cities[i]
            let near = (0..<min(bigCount, cities.count)).filter { $0 != i }
                .sorted { simd_dot(cities[$0].direction, a.direction) > simd_dot(cities[$1].direction, a.direction) }
                .prefix(2)
            for j in near where j > i { link(a, cities[j], base * 6) }
        }
        let roads = roadSet.sorted().map { (Int($0 >> 32), Int($0 & 0xFFFF_FFFF)) }
        let urban = urbanShare(cities: cities, grid: grid, heights: heights, land: land, coastal: coastal,
                               river: river, nb: nb, kmPerUnit: p.kmPerUnit, roads: roadSet)
        return Settlements(density: density, cities: cities, roads: roads, region: region, urban: urban)
    }

    /// Built-up share per cell. Each city grows outwards from its centre by
    /// travel cost rather than as a disc: cheap along roads (ribbon
    /// development), coasts and river valleys, dear up slopes and across
    /// rivers; sea and lakes stop it. The cost budget grows with sqrt(size),
    /// so a metropolis spreads over several cells and a town stays a speck.
    public static func urbanShare(cities: [City], grid: CubeGrid, heights: [Float], land: [Bool], coastal: [Bool],
                           river: [Float], nb: [Int32], kmPerUnit: Float, roads: Set<Int64>) -> [Float] {
        var u = [Float](repeating: 0, count: grid.cellCount)
        for (ci, city) in cities.enumerated() {
            let s = Float(city.size).squareRoot()
            let budget = (0.35 + 5.5 * s) * 1.5          // in cell steps over open flat land
            let peak = 0.35 + 0.65 * s
            var cost: [Int: Float] = [city.cell: 0]
            var heap = MinHeap()
            heap.push(0, Int32(city.cell))
            while let (cc, c32) = heap.pop() {
                let c = Int(c32)
                guard cc <= cost[c] ?? .infinity else { continue }
                if land[c] { u[c] = max(u[c], peak * (1 - cc / budget)) }
                for k in 0..<8 {
                    let d = Int(nb[c * 8 + k])
                    guard land[d] else { continue }
                    var step: Float = k < 4 ? 1 : 1.414
                    let climb = abs(heights[d] - heights[c]) * kmPerUnit
                    step *= 1 + climb * 25
                    if river[d] > 0.3 && river[c] <= 0.3 { step *= 1.8 }      // a crossing
                    else if river[d] > 0 { step *= 0.5 }                      // along the valley
                    if coastal[d] && coastal[c] { step *= 0.45 }               // along the shore
                    // Ribbon development: a trunk road carries the city about
                    // four times as far as open country.
                    if roads.contains(Int64(min(c, d)) << 32 | Int64(max(c, d))) { step *= 0.25 }
                    // Seeded friction (land ownership, soil, history) that is
                    // coherent over a few cells: white noise per cell averages
                    // out along a path and still grows a disc; patches of cheap
                    // and dear ground grow lobes, fingers and gaps.
                    let fr = valueNoise(grid.direction(d) * Double(grid.n) / 3.5, seed: UInt64(ci) &* 0x9E37 &+ 17)
                    step *= Float(exp(2.4 * (Double(fr) - 0.5)))
                    let nc = cc + step
                    guard nc < budget, nc < cost[d] ?? .infinity else { continue }
                    cost[d] = nc
                    heap.push(nc, Int32(d))
                }
            }
        }
        return u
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

    /// Smooth value noise 0...1 on a 3-D lattice (trilinear, smoothstep weights).
    static func valueNoise(_ p: SIMD3<Double>, seed: UInt64) -> Float {
        let f = floor(p), t = p - f
        let w = t * t * (3 - 2 * t)
        func h(_ i: Int, _ j: Int, _ k: Int) -> Float {
            let x = UInt64(bitPattern: Int64(f.x) + Int64(i)), y = UInt64(bitPattern: Int64(f.y) + Int64(j))
            let z = UInt64(bitPattern: Int64(f.z) + Int64(k))
            return hash01(x &* 73_856_093 ^ y &* 19_349_663 ^ z &* 83_492_791, seed)
        }
        func lerp(_ a: Float, _ b: Float, _ t: Double) -> Float { a + (b - a) * Float(t) }
        let x00 = lerp(h(0, 0, 0), h(1, 0, 0), w.x), x10 = lerp(h(0, 1, 0), h(1, 1, 0), w.x)
        let x01 = lerp(h(0, 0, 1), h(1, 0, 1), w.x), x11 = lerp(h(0, 1, 1), h(1, 1, 1), w.x)
        return lerp(lerp(x00, x10, w.y), lerp(x01, x11, w.y), w.z)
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

