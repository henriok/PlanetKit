/// Drainage on the global grid: depression filling, one downstream cell per
/// land cell and accumulated upstream area. Ocean cells are the sinks.
public struct Hydrology: Sendable {
    /// Heights with depressions filled (lakes raised to their spill level, plus a tiny slope).
    public let filled: [Float]
    /// Downstream cell per cell; -1 for ocean (or the single outlet on a dry world).
    public let downstream: [Int32]
    /// Upstream area in cells, weighted by `rain` if given (1 per cell otherwise).
    public let accumulation: [Float]
    /// Cells in ascending filled height; reversed, every cell comes before its downstream cell.
    public let order: [Int32]

    /// - Parameters:
    ///   - heights: one height per grid cell.
    ///   - seaLevel: cells at or below it are ocean.
    ///   - neighbours: 8 per cell (`CubeGrid.neighbours()`).
    ///   - rain: optional weight per cell for accumulation (precipitation).
    public static func compute(heights: [Float], seaLevel: Float, neighbours: [Int32],
                               rain: [Float]? = nil) -> Hydrology {
        let count = heights.count
        precondition(neighbours.count == count * 8)
        var filled = heights
        var down = [Int32](repeating: -1, count: count)
        var visited = [Bool](repeating: false, count: count)
        var order: [Int32] = []
        order.reserveCapacity(count)
        var heap = MinHeap()

        // Seeds: all ocean cells. A world without ocean drains to its lowest cell.
        var seeded = false
        for c in 0..<count where heights[c] <= seaLevel {
            visited[c] = true; heap.push(heights[c], Int32(c)); seeded = true
        }
        if !seeded, let low = heights.indices.min(by: { heights[$0] < heights[$1] }) {
            visited[low] = true; heap.push(heights[low], Int32(low))
        }

        // Priority flood: each cell is reached from a lower (or equal) cell,
        // which becomes its downstream neighbour. Filling with a small epsilon
        // gives flats a slope, so every land cell drains without cycles. The
        // epsilon varies per cell (deterministic hash): on flats the flood then
        // advances like invasion percolation and grows branching (dendritic)
        // trees instead of straight, parallel lines radiating from the outlet.
        let eps: Float = 1e-6
        while let (h, c) = heap.pop() {
            order.append(c)
            let base = Int(c) * 8
            for k in 0..<8 {
                let nb = Int(neighbours[base + k])
                if visited[nb] { continue }
                visited[nb] = true
                filled[nb] = max(heights[nb], h + eps * jitter(nb))
                down[nb] = heights[nb] <= seaLevel ? -1 : c
                heap.push(filled[nb], Int32(nb))
            }
        }

        // Accumulate from the highest cells down to the sinks.
        var acc = rain ?? [Float](repeating: 1, count: count)
        for c in order.reversed() {
            let d = down[Int(c)]
            if d >= 0 { acc[Int(d)] += acc[Int(c)] }
        }
        return Hydrology(filled: filled, downstream: down, accumulation: acc, order: order)
    }

    /// Deterministic per-cell factor in 1...41 for the flood epsilon.
    static func jitter(_ c: Int) -> Float {
        var z = UInt64(c) &* 0x9E3779B97F4A7C15
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return 1 + 40 * Float((z ^ (z >> 31)) >> 40) / Float(1 << 24)
    }
}

/// Binary min-heap of (height, cell); ties broken by cell index for determinism.
struct MinHeap {
    private var keys: [Float] = []
    private var vals: [Int32] = []

    private func less(_ i: Int, _ j: Int) -> Bool {
        keys[i] != keys[j] ? keys[i] < keys[j] : vals[i] < vals[j]
    }

    mutating func push(_ k: Float, _ v: Int32) {
        keys.append(k); vals.append(v)
        var i = keys.count - 1
        while i > 0 {
            let p = (i - 1) / 2
            if !less(i, p) { break }
            keys.swapAt(i, p); vals.swapAt(i, p); i = p
        }
    }

    mutating func pop() -> (Float, Int32)? {
        guard let k = keys.first, let v = vals.first else { return nil }
        let last = keys.count - 1
        keys.swapAt(0, last); vals.swapAt(0, last)
        keys.removeLast(); vals.removeLast()
        var i = 0
        while true {
            let l = 2 * i + 1, r = l + 1
            var m = i
            if l < keys.count && less(l, m) { m = l }
            if r < keys.count && less(r, m) { m = r }
            if m == i { break }
            keys.swapAt(i, m); vals.swapAt(i, m); i = m
        }
        return (k, v)
    }
}
