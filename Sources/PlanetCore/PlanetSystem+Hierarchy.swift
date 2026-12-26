import Foundation
import simd

/// Validation and recursive positions for moons and binary pairs (#26).
///
/// Frames: every orbit's elements are relative to the system reference plane
/// (the x–z frame of `Orbit`, prograde +x → −z), not to the parent's orbital
/// plane. Positions compose by vector addition up the tree.
public extension PlanetSystem {
    /// A body or barycentre, looked up by id.
    enum Node: Sendable, Equatable {
        /// A rendered body.
        case body(SystemBody)
        /// A barycentre.
        case barycentre(Barycentre)

        public var id: String { switch self { case let .body(b): b.id; case let .barycentre(c): c.id } }
        /// Parent id; nil orbits the star.
        public var parentId: String? { switch self { case let .body(b): b.parentId; case let .barycentre(c): c.parentId } }
    }

    /// The body or barycentre with `id`, or nil.
    func node(_ id: String) -> Node? {
        if let b = bodies.first(where: { $0.id == id }) { return .body(b) }
        return barycentres.first(where: { $0.id == id }).map { .barycentre($0) }
    }

    /// Parent id (nil: the star).
    func parent(of id: String) -> String? { node(id)?.parentId }

    /// Direct children of a node (nil: the star), barycentres first.
    func children(of id: String?) -> [String] {
        barycentres.filter { $0.parentId == id }.map(\.id) + bodies.filter { $0.parentId == id }.map(\.id)
    }

    /// All ids below a node, depth first.
    func descendants(of id: String) -> [String] {
        children(of: id).flatMap { [$0] + descendants(of: $0) }
    }

    /// Total mass in kg below and including a node: a body's own mass plus
    /// everything orbiting it, or for a barycentre the sum of its subtree.
    /// Ordinary moons without a mass count as test particles (0 kg). Throws
    /// `missingMass` for a pair component or a host of orbits without a mass.
    func enclosedMassKg(of id: String) throws -> Double {
        var total = 0.0
        for i in [id] + descendants(of: id) {
            guard case let .body(b)? = node(i) else { continue }
            if let m = b.massKg { total += m; continue }
            if b.component != nil || !children(of: i).isEmpty { throw HierarchyError.missingMass(i) }
        }
        return total
    }

    // MARK: Validation

    /// Checks ids, parents, cycles, distances, masses and pairs. Flat systems
    /// are always valid (no masses needed).
    func validateHierarchy() throws {
        var seen = Set<String>()
        for id in bodies.map(\.id) + barycentres.map(\.id) {
            guard seen.insert(id).inserted else { throw HierarchyError.duplicateId(id) }
        }
        let all: [Node] = bodies.map { .body($0) } + barycentres.map { .barycentre($0) }
        for n in all {
            if let p = n.parentId, node(p) == nil { throw HierarchyError.missingParent(id: n.id, parentId: p) }
            var cur = n.parentId, steps = 0
            while let c = cur {
                steps += 1
                if c == n.id || steps > all.count { throw HierarchyError.cycle(n.id) }
                cur = parent(of: c)
            }
        }
        for b in bodies {
            if let m = b.massKg, !(m.isFinite && m > 0) { throw HierarchyError.invalidMass(b.id) }
            if !(b.eccentricity >= 0 && b.eccentricity < 1) { throw HierarchyError.invalidEccentricity(b.id) }
            if b.component != nil {
                guard let p = b.parentId, case let .barycentre(c)? = node(p), c.pairOrbit != nil else {
                    throw HierarchyError.componentOutsidePair(b.id)
                }
                if b.orbitKm != nil || b.orbitAU != 0 { throw HierarchyError.componentHasDistance(b.id) }
                if b.massKg == nil { throw HierarchyError.missingMass(b.id) }
                continue
            }
            if b.parentId == nil {
                if b.orbitKm != nil { throw HierarchyError.orbitDistance(b.id) }
                if !(b.orbitAU.isFinite && b.orbitAU > 0) { throw HierarchyError.invalidDistance(b.id) }
            } else {
                guard let km = b.orbitKm, b.orbitAU == 0 else { throw HierarchyError.orbitDistance(b.id) }
                if !(km.isFinite && km > 0) { throw HierarchyError.invalidDistance(b.id) }
                if case let .body(host)? = node(b.parentId!), host.massKg == nil { throw HierarchyError.missingMass(host.id) }
            }
        }
        for c in barycentres {
            let d = c.parentId == nil ? c.orbitAU : c.orbitKm
            if (c.orbitAU == nil) == (c.orbitKm == nil) || (c.parentId == nil) != (c.orbitAU != nil) {
                throw HierarchyError.orbitDistance(c.id)
            }
            if let d, !(d.isFinite && d > 0) { throw HierarchyError.invalidDistance(c.id) }
            if !(c.eccentricity >= 0 && c.eccentricity < 1) { throw HierarchyError.invalidEccentricity(c.id) }
            let comps = bodies.filter { $0.parentId == c.id && $0.component != nil }
            if let pair = c.pairOrbit {
                guard comps.count == 2, Set(comps.compactMap(\.component)).count == 2 else { throw HierarchyError.pairComponents(c.id) }
                if !(pair.separationKm.isFinite && pair.separationKm > 0) { throw HierarchyError.invalidDistance(c.id) }
                if !(pair.eccentricity >= 0 && pair.eccentricity < 1) { throw HierarchyError.invalidEccentricity(c.id) }
            } else if !comps.isEmpty {
                throw HierarchyError.componentOutsidePair(comps[0].id)
            }
            // A barycentre hosts orbits, so every body below needs a mass.
            _ = try enclosedMassKg(of: c.id)
        }
    }
}
