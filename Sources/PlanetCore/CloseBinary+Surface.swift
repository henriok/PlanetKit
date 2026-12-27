import Foundation
import simd

/// Surfaces of a `CloseBinary`, precomputed for fast inside tests. The
/// centrifugal term makes Ω rise again far from the stars, so points are
/// only inside between L3 and L2 along the axis and near the orbit axis.
package struct RocheShape: Sendable {
    /// The binary the shape was computed for.
    package let binary: CloseBinary
    /// Surface potential Ω of the primary.
    package let primary: Double
    /// Surface potential Ω of the secondary.
    package let secondary: Double
    /// x of the inner Lagrange point L1, separations.
    package let l1: Double
    /// Leftmost x any surface reaches.
    package let xMin: Double
    /// Rightmost x any surface reaches.
    package let xMax: Double
    /// Bound on the distance from the x axis: a little beyond the widest
    /// cross-section of the stars. The centrifugal term lifts Ω above the
    /// surface value again far off the axis (AW UMa from r ≈ 0.8), so points
    /// out there are not inside although their potential says so (#123).
    package let crossRadius: Double

    /// Whether `p` (binary frame, separations) is inside either star.
    package func contains(_ p: SIMD3<Double>) -> Bool {
        guard p.x > xMin, p.x < xMax, p.y * p.y + p.z * p.z < crossRadius * crossRadius else { return false }
        return binary.potential(p) >= (p.x < l1 ? primary : secondary)
    }
}

public extension CloseBinary {
    /// Polar radius (along +z from the star's centre) of the surface with
    /// potential `omega`, in units of a. `secondary` picks the star.
    package func polarRadius(potential omega: Double, secondary: Bool) -> Double {
        let c = secondary ? SIMD3<Double>(1, 0, 0) : .zero
        var lo = 1e-4, hi = 1.0
        for _ in 0..<60 {
            let m = (lo + hi) / 2
            if potential(c + SIMD3(0, 0, m)) > omega { lo = m } else { hi = m }
        }
        return (lo + hi) / 2
    }

    /// Surface potential of each star (larger = smaller star). Contact pairs
    /// share one value between Ω(L1) and Ω(L2); the others take the
    /// potential at `fill` × the critical lobe's polar radius.
    package var surfacePotentials: (primary: Double, secondary: Double) {
        let l1 = potentialL1
        if kind == .contact {
            let o = l1 - contactFill * (l1 - potentialL2)
            return (o, o)
        }
        func omega(_ fill: Double, _ sec: Bool) -> Double {
            guard fill < 0.9999 else { return l1 }
            let rp = polarRadius(potential: l1, secondary: sec) * fill
            return potential((sec ? SIMD3(1, 0, 0) : .zero) + SIMD3(0, 0, rp))
        }
        let pf = kind == .semiDetached ? min(primaryFill, 0.98) : primaryFill
        return (omega(pf, false), omega(kind == .semiDetached ? 1 : secondaryFill, true))
    }

    /// Whether `p` lies inside a star (closest-centre star's potential).
    package func inside(_ p: SIMD3<Double>) -> Bool { shape.contains(p) }

    /// Precomputed surface potentials and bounds (cheap repeated tests).
    package var shape: RocheShape {
        let s = surfacePotentials
        let l1 = lagrangeX(1), l3 = lagrangeX(3), l2 = lagrangeX(2)
        // Real extent along the axis (#147): L3/L2 overshoot a star that does
        // not fill its outer lobe, and the corners out there are where Ω
        // rises again off the axis (stray fragments beyond AW UMa's companion).
        func edge(from c: Double, to limit: Double, omega: Double) -> Double {
            var lo = c, hi = limit
            guard potential(SIMD3(hi, 0, 0)) < omega else { return limit }
            for _ in 0..<40 {
                let m = (lo + hi) / 2
                if potential(SIMD3(m, 0, 0)) >= omega { lo = m } else { hi = m }
            }
            return min(hi + 0.002 * abs(limit - c), limit)
        }
        let xMin = edge(from: 0, to: l3, omega: s.primary), xMax = edge(from: 1, to: l2, omega: s.secondary)
        return RocheShape(binary: self, primary: s.primary, secondary: s.secondary, l1: l1, xMin: xMin, xMax: xMax,
                          crossRadius: min(1.05 * envelopeCrossRadius(s, l1: l1, xMin: xMin, xMax: xMax) + 0.01, 0.8))
    }

    /// Widest distance from the x axis of the connected star surfaces:
    /// marched outward from the axis, so the far-off-axis region where Ω
    /// rises again is never reached.
    private func envelopeCrossRadius(_ s: (primary: Double, secondary: Double), l1: Double,
                                     xMin: Double, xMax: Double) -> Double {
        var widest = 0.0
        let n = 48
        for i in 0..<n {
            let x = xMin + (xMax - xMin) * (Double(i) + 0.5) / Double(n)
            let omega = x < l1 ? s.primary : s.secondary
            guard potential(SIMD3(x, 0, 0)) >= omega else { continue }
            for k in 0...4 {
                let a = Double(k) * .pi / 8, dir = SIMD3(0, cos(a), sin(a))
                var lo = 0.0, hi = 0.005
                while hi < 0.8 && potential(SIMD3(x, 0, 0) + dir * hi) >= omega { lo = hi; hi += 0.005 }
                for _ in 0..<12 {
                    let m = (lo + hi) / 2
                    if potential(SIMD3(x, 0, 0) + dir * m) >= omega { lo = m } else { hi = m }
                }
                widest = max(widest, lo)
            }
        }
        return widest
    }

    /// Phase 0 … 1 at `seconds` (one orbit per `displayCycleSeconds`).
    func phase(seconds: Double) -> Double {
        let x = seconds / displayCycleSeconds
        return x - x.rounded(.down)
    }

    /// Unit vector from the system towards the observer, in the co-rotating
    /// frame, at orbital `phase`. Phase 0: the secondary is in front of the
    /// primary (primary eclipse).
    func observerDirection(phase: Double) -> SIMD3<Double> {
        let i = inclinationDeg * .pi / 180, a = 2 * .pi * phase
        // At phase 0 the observer is on +x (secondary in front); in the
        // co-rotating frame it turns opposite to the orbit.
        return SIMD3(cos(a) * sin(i), -sin(a) * sin(i), cos(i))
    }

    /// Relative flux seen at orbital `phase` (#113): the projected stars
    /// summed on a `grid`² raster, surface brightness ∝ g (von Zeipel,
    /// T⁴ ∝ g for radiative envelopes) × T⁴ × linear limb darkening. Gives
    /// the ellipsoidal swing and both eclipses. Not normalised; see `lightCurve`.
    package func rawFlux(phase: Double, grid: Int = 48) -> Double {
        let v = observerDirection(phase: phase)
        let ref: SIMD3<Double> = abs(v.z) < 0.9 ? SIMD3(0, 0, 1) : SIMD3(1, 0, 0)
        let u = simd_normalize(simd_cross(ref, v)), w = simd_cross(v, u)
        let shape = self.shape
        let s = (primary: shape.primary, secondary: shape.secondary), lx = shape.l1
        let g1 = simd_length(potentialGradient(SIMD3(0, 0, polarRadius(potential: s.primary, secondary: false))))
        let g2 = simd_length(potentialGradient(SIMD3(1, 0, polarRadius(potential: s.secondary, secondary: true))))
        let t1 = pow(primaryTemperatureK / 5772, 4), t2 = pow(secondaryTemperatureK / 5772, 4)
        // One raster per star, sized to it, so a small hot star is not
        // aliased by a coarse grid; a contact envelope is one raster.
        var regions: [(centre: SIMD3<Double>, half: Double, star: Int)] = []
        if kind == .contact {
            regions = [(SIMD3((shape.xMin + shape.xMax) / 2, 0, 0), (shape.xMax - shape.xMin) / 2, -1)]
        } else {
            let r1 = polarRadius(potential: s.primary, secondary: false) * 1.55
            let r2 = polarRadius(potential: s.secondary, secondary: true) * 1.55
            regions = [(.zero, min(r1, lx), 0), (SIMD3(1, 0, 0), min(r2, 1 - lx + 0.02), 1)]
        }
        var sum = 0.0
        let n = max(grid, 8)
        for region in regions {
            let half = region.half, step = 2 * half / Double(n)
            let dt = max(half / 40, 0.002)
            for j in 0..<n {
                for k in 0..<n {
                    let o = region.centre + u * (-half + (Double(j) + 0.5) * step)
                        + w * (-half + (Double(k) + 0.5) * step) + v * 2
                    // March from the observer side towards the stars.
                    var t = 0.0, hit: SIMD3<Double>?
                    while t < 4 {
                        if shape.contains(o - v * t) {
                            var a = max(t - dt, 0), b = t
                            for _ in 0..<12 { let m = (a + b) / 2; if shape.contains(o - v * m) { b = m } else { a = m } }
                            hit = o - v * b
                            break
                        }
                        t += dt
                    }
                    guard let p = hit else { continue }
                    let primary = p.x < lx
                    // Each raster counts only its own star (the other may be in front).
                    if region.star == 0 && !primary || region.star == 1 && primary { continue }
                    let grad = potentialGradient(p)
                    let g = simd_length(grad)
                    let normal = -grad / max(g, 1e-12)   // Ω falls outward
                    let mu = max(simd_dot(normal, v), 0)
                    sum += (primary ? t1 * g / g1 : t2 * g / g2) * (1 - 0.6 * (1 - mu)) * step * step
                }
            }
        }
        return sum
    }

    /// Light curve over one orbit, normalised to its maximum. Results are
    /// cached per binary and settings for the process (#123): the raster
    /// costs 0.05 s in release and seconds in debug builds.
    func lightCurve(samples: Int = 64, grid: Int = 40) -> [Double] {
        let key = LightCurveCache.Key(binary: self, samples: max(samples, 4), grid: grid)
        if let hit = LightCurveCache.shared.get(key) { return hit }
        let n = key.samples
        let raw = (0..<n).map { rawFlux(phase: Double($0) / Double(n), grid: grid) }
        let peak = max(raw.max() ?? 1, 1e-12)
        let curve = raw.map { $0 / peak }
        LightCurveCache.shared.put(key, curve)
        return curve
    }

    /// Whether `lightCurve(samples:grid:)` is already cached (hosts can
    /// compute it off the main thread first, for example in a `Task.detached`).
    func hasCachedLightCurve(samples: Int = 64, grid: Int = 40) -> Bool {
        LightCurveCache.shared.get(.init(binary: self, samples: max(samples, 4), grid: grid)) != nil
    }
}

/// Process-wide light-curve memo (small: a handful of binaries per session).
final class LightCurveCache: @unchecked Sendable {
    struct Key: Hashable {
        let binary: CloseBinary
        let samples: Int
        let grid: Int
    }
    static let shared = LightCurveCache()
    private let lock = NSLock()
    private var curves: [Key: [Double]] = [:]

    func get(_ key: Key) -> [Double]? { lock.lock(); defer { lock.unlock() }; return curves[key] }

    func put(_ key: Key, _ curve: [Double]) {
        lock.lock(); defer { lock.unlock() }
        if curves.count >= 64 { curves.removeAll() }
        curves[key] = curve
    }
}
