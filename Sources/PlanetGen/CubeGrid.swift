import simd

/// Global-layer grid on the cube sphere: 6 faces × n × n cells, gnomonic
/// mapping (direction = normalize(cube point)), so the inverse is exact and
/// cheap on both CPU and GPU. Cell index = (face * n + j) * n + i.
public struct CubeGrid: Sendable {
    public let n: Int
    public var cellCount: Int { 6 * n * n }

    public init(n: Int) { self.n = n }

    /// Face frames: major axis, u axis, v axis. Must match `fieldFace` in Metal.
    static let axes: [(SIMD3<Double>, SIMD3<Double>, SIMD3<Double>)] = [
        ([1, 0, 0], [0, 0, -1], [0, 1, 0]),   // +X
        ([-1, 0, 0], [0, 0, 1], [0, 1, 0]),   // -X
        ([0, 1, 0], [1, 0, 0], [0, 0, -1]),   // +Y
        ([0, -1, 0], [1, 0, 0], [0, 0, 1]),   // -Y
        ([0, 0, 1], [1, 0, 0], [0, 1, 0]),    // +Z
        ([0, 0, -1], [-1, 0, 0], [0, 1, 0])   // -Z
    ]

    /// Unit direction of the centre of cell (face, i, j).
    public func direction(face: Int, i: Int, j: Int) -> SIMD3<Double> {
        let (m, u, v) = Self.axes[face]
        let a = (Double(i) + 0.5) / Double(n) * 2 - 1
        let b = (Double(j) + 0.5) / Double(n) * 2 - 1
        return simd_normalize(m + u * a + v * b)
    }

    public func direction(_ cell: Int) -> SIMD3<Double> {
        let i = cell % n, j = (cell / n) % n, f = cell / (n * n)
        return direction(face: f, i: i, j: j)
    }

    /// Face and continuous face coordinates in -1...1 for a direction.
    public static func face(of d: SIMD3<Double>) -> (face: Int, a: Double, b: Double) {
        let ad = simd_abs(d)
        let f: Int
        if ad.x >= ad.y && ad.x >= ad.z { f = d.x > 0 ? 0 : 1 }
        else if ad.y >= ad.z { f = d.y > 0 ? 2 : 3 }
        else { f = d.z > 0 ? 4 : 5 }
        let (m, u, v) = axes[f]
        let p = d / simd_dot(d, m)
        return (f, simd_dot(p, u), simd_dot(p, v))
    }

    /// Cell containing a direction.
    public func cell(of d: SIMD3<Double>) -> Int {
        let (f, a, b) = Self.face(of: d)
        let i = min(n - 1, max(0, Int((a + 1) * 0.5 * Double(n))))
        let j = min(n - 1, max(0, Int((b + 1) * 0.5 * Double(n))))
        return (f * n + j) * n + i
    }

    /// Eight neighbours per cell (across face edges via direction lookup).
    /// Order: E, W, N, S, NE, NW, SE, SW in face coordinates.
    public func neighbours() -> [Int32] {
        var out = [Int32](repeating: 0, count: cellCount * 8)
        let offs = [(1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (-1, 1), (1, -1), (-1, -1)]
        for f in 0..<6 {
            let (m, u, v) = Self.axes[f]
            for j in 0..<n {
                for i in 0..<n {
                    let c = (f * n + j) * n + i
                    for (k, (di, dj)) in offs.enumerated() {
                        let ii = i + di, jj = j + dj
                        let nb: Int
                        if ii >= 0 && ii < n && jj >= 0 && jj < n {
                            nb = (f * n + jj) * n + ii
                        } else {
                            // Off the face: project the would-be cell centre back onto the sphere.
                            let a = (Double(ii) + 0.5) / Double(n) * 2 - 1
                            let b = (Double(jj) + 0.5) / Double(n) * 2 - 1
                            nb = cell(of: simd_normalize(m + u * a + v * b))
                        }
                        out[c * 8 + k] = Int32(nb == c ? cell(of: direction(c)) : nb)
                    }
                }
            }
        }
        return out
    }
}
