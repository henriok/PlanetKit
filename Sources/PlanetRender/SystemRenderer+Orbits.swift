import PlanetCore
import simd

/// Orbit line shapes for one system (#101), `segments + 1` points per strip:
/// first every body in `system.bodies` order, then every barycentre (the
/// path its centre traces, e.g. Pluto–Charon around the Sun). Top-level
/// orbits are absolute (fixed ellipses around the star); a child's orbit is
/// its local path over one period relative to its parent, and `parents[i]`
/// names the node whose current display position it must be offset by.
struct OrbitCache {
    let points: [SIMD3<Float>]
    let parents: [String?]
    /// Node id of each strip.
    let ids: [String]
    var hasChildren: Bool { parents.contains { $0 != nil } }

    init(system: PlanetSystem, segments: Int) {
        let nodes = system.bodies.map { ($0.id, $0.parentId) } + system.barycentres.map { ($0.id, $0.parentId) }
        var pts: [SIMD3<Float>] = []
        pts.reserveCapacity(nodes.count * (segments + 1))
        for (id, parent) in nodes {
            let path = SystemLayout.orbitPath(ofId: id, in: system, years: 0, segments: segments)
            if let parent {
                let centre = SystemLayout.displayPosition(ofId: parent, in: system, years: 0)
                pts += path.map { SIMD3<Float>($0 - centre) }
            } else {
                pts += path.map { SIMD3<Float>($0) }
            }
            // Keep the strip layout fixed even if a path comes back short.
            if path.count < segments + 1 {
                pts += Array(repeating: pts.last ?? .zero, count: segments + 1 - path.count)
            }
        }
        points = pts
        parents = nodes.map(\.1)
        ids = nodes.map(\.0)
    }

    /// The same cache without some strips (tests compare renders with and without).
    init(dropping drop: [String], from c: OrbitCache) {
        let n = c.ids.isEmpty ? 0 : c.points.count / c.ids.count
        let keep = c.ids.indices.filter { !drop.contains(c.ids[$0]) }
        points = keep.flatMap { c.points[$0 * n..<($0 + 1) * n] }
        parents = keep.map { c.parents[$0] }
        ids = keep.map { c.ids[$0] }
    }
}
