import simd

/// One node of the cube-sphere quadtree. Node geometry is generated on the GPU
/// on demand and cached; the CPU only decides which nodes are needed.
struct PatchKey: Hashable {
    var face: Int
    var depth: Int
    var x: Int
    var y: Int

    var children: [PatchKey] {
        (0..<4).map { PatchKey(face: face, depth: depth + 1, x: x * 2 + ($0 & 1), y: y * 2 + ($0 >> 1)) }
    }

    /// Cube face frames: origin corner, u span, v span (each face spans -1...1).
    static let faces: [(o: SIMD3<Double>, u: SIMD3<Double>, v: SIMD3<Double>)] = [
        ([1, -1, 1], [0, 0, -2], [0, 2, 0]),    // +X
        ([-1, -1, -1], [0, 0, 2], [0, 2, 0]),   // -X
        ([-1, 1, 1], [2, 0, 0], [0, 0, -2]),    // +Y
        ([-1, -1, -1], [2, 0, 0], [0, 0, 2]),   // -Y
        ([-1, -1, 1], [2, 0, 0], [0, 2, 0]),    // +Z
        ([1, -1, -1], [-2, 0, 0], [0, 2, 0])    // -Z
    ]

    var frame: (o: SIMD3<Double>, u: SIMD3<Double>, v: SIMD3<Double>) {
        let f = Self.faces[face]
        let s = 1.0 / Double(1 << depth)
        return (f.o + f.u * (Double(x) * s) + f.v * (Double(y) * s), f.u * s, f.v * s)
    }

    /// Centre on the unit sphere (same area-preserving map as the shader).
    var centre: SIMD3<Double> {
        let f = frame
        return simd_normalize(Self.cubeToSphere(f.o + f.u * 0.5 + f.v * 0.5))
    }

    /// Angular size estimate of the patch on the unit sphere.
    var arcSize: Double { 2.0 / Double(1 << depth) * 0.9 }

    static func cubeToSphere(_ c: SIMD3<Double>) -> SIMD3<Double> {
        let c2 = c * c
        return SIMD3(c.x * (1 - c2.y / 2 - c2.z / 2 + c2.y * c2.z / 3).squareRoot(),
                     c.y * (1 - c2.z / 2 - c2.x / 2 + c2.z * c2.x / 3).squareRoot(),
                     c.z * (1 - c2.x / 2 - c2.y / 2 + c2.x * c2.y / 3).squareRoot())
    }
}

/// Chooses visible leaves by screen-space error: split while a patch is large
/// relative to its distance from the camera.
struct QuadtreeSelector {
    var maxDepth = 18
    /// Higher value = more geometry (pixels per vertex budget).
    var detail: Double = 5.0

    func select(cameraLocal: SIMD3<Double>, horizonCull: Bool = true,
                forward: SIMD3<Double>? = nil, halfAngle: Double = .pi) -> [PatchKey] {
        var result: [PatchKey] = []
        var stack = (0..<6).map { PatchKey(face: $0, depth: 0, x: 0, y: 0) }
        let camLen = simd_length(cameraLocal)
        let camDir = cameraLocal / camLen
        // Horizon: patches beyond it are hidden by the planet (with margin for mountains).
        let horizonCos = 1.0 / camLen
        let cosHalf = cos(min(halfAngle, .pi))
        while let key = stack.popLast() {
            let c = key.centre
            if horizonCull && simd_dot(c, camDir) < horizonCos - key.arcSize * 1.2 - 0.02 { continue }
            let toPatch = c - cameraLocal
            let dist = max(simd_length(toPatch), 1e-7)
            // View cone culling with the patch's bounding sphere.
            if let f = forward, key.depth > 0 {
                let r = key.arcSize * 0.8 + 0.003
                if dist > r {
                    let cosA = simd_dot(toPatch / dist, f)
                    let angle = acos(max(-1, min(1, cosA))) - asin(min(1, r / dist))
                    if angle > halfAngle && cosA < cosHalf { continue }
                }
            }
            if key.depth < maxDepth && key.arcSize * detail * foreshortening(c, toPatch, dist) > dist {
                stack.append(contentsOf: key.children)
            } else {
                result.append(key)
            }
        }
        return result
    }

    /// Minimum share of detail kept for patches seen edge-on (1 = no reduction).
    var grazingFloor: Double = 1.0

    /// Patches seen at a grazing angle cover fewer pixels along the view
    /// direction, so they need less detail. Kept near 1 while the patch is
    /// large relative to its distance, where its own curvature still faces the camera.
    private func foreshortening(_ normal: SIMD3<Double>, _ toPatch: SIMD3<Double>, _ dist: Double) -> Double {
        guard grazingFloor < 1 else { return 1 }
        let facing = abs(simd_dot(normal, toPatch / dist))
        return grazingFloor + (1 - grazingFloor) * facing.squareRoot()
    }
}
