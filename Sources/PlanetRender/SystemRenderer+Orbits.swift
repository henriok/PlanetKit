import PlanetCore
import simd

/// Orbit line shapes for one system (#101), `segments + 1` points per body in
/// `system.bodies` order. Top-level orbits are absolute (fixed ellipses around
/// the star); a child's orbit is its local path over one period relative to
/// its parent, and `parents[i]` names the node whose current display position
/// it must be offset by.
struct OrbitCache {
    let points: [SIMD3<Float>]
    let parents: [String?]
    var hasChildren: Bool { parents.contains { $0 != nil } }

    init(system: PlanetSystem, segments: Int) {
        var pts: [SIMD3<Float>] = []
        pts.reserveCapacity(system.bodies.count * (segments + 1))
        var parents: [String?] = []
        for b in system.bodies {
            let path = SystemLayout.orbitPath(ofId: b.id, in: system, years: 0, segments: segments)
            if let p = b.parentId {
                let centre = SystemLayout.displayPosition(ofId: p, in: system, years: 0)
                pts += path.map { SIMD3<Float>($0 - centre) }
            } else {
                pts += path.map { SIMD3<Float>($0) }
            }
            // Keep the strip layout fixed even if a path comes back short.
            if path.count < segments + 1 {
                pts += Array(repeating: pts.last ?? .zero, count: segments + 1 - path.count)
            }
            parents.append(b.parentId)
        }
        points = pts
        self.parents = parents
    }
}
