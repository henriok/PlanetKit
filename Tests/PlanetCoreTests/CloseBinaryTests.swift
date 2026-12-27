import Foundation
import PlanetCore
import Testing

/// #113: Roche geometry, shapes and light curves of close binaries.
@Suite struct CloseBinaryTests {
    @Test func lagrangePointsAndLobes() {
        // q = 1: L1 midway, equal lobes of 0.379 a (Eggleton).
        let eq = CloseBinary(kind: .detached, massRatio: 1)
        #expect(abs(eq.lagrangeX(1) - 0.5) < 1e-6)
        #expect(abs(eq.primaryLobeRadius - 0.3789) < 1e-3)
        // Lighter secondary: L1 moves towards it, its lobe shrinks.
        let small = CloseBinary(kind: .detached, massRatio: 0.2)
        #expect(small.lagrangeX(1) > 0.6)
        #expect(small.secondaryLobeRadius < small.primaryLobeRadius)
        #expect(small.potentialL1 > small.potentialL2, "L1 is the deeper saddle")
        #expect(small.lagrangeX(2) > 1 && small.lagrangeX(3) < 0)
    }

    @Test func contactPairSharesAnEnvelope() {
        let w = CloseBinary.wUMa
        // The neck at L1 is inside the common envelope.
        #expect(w.inside(SIMD3(w.lagrangeX(1), 0, 0)))
        // A detached pair has a gap there.
        #expect(!CloseBinary.spica.inside(SIMD3(CloseBinary.spica.lagrangeX(1), 0, 0)))
        // Semi-detached: the donor reaches L1, the gainer does not.
        let a = CloseBinary.algolRoche
        let lx = a.lagrangeX(1)
        #expect(a.inside(SIMD3(lx + 0.01, 0, 0)))
        #expect(!a.inside(SIMD3(lx - 0.02, 0, 0)))
    }

    @Test func lightCurvesHaveEllipsoidalSwingAndEclipses() {
        let c = CloseBinary.wUMa.lightCurve(samples: 32, grid: 32)
        // Maxima at quadrature (0.25, 0.75), minima at conjunction (0, 0.5).
        #expect(c[8] > c[0] && c[24] > c[16])
        let amp = CloseBinary.wUMa.amplitudeMag(samples: 32)
        #expect(amp > 0.3 && amp < 1.0, "W UMa swings ~0.7 mag, got \(amp)")
        // Seen pole-on there is neither eclipse nor ellipsoidal swing.
        var top = CloseBinary.wUMa; top.inclinationDeg = 0
        let flat = top.lightCurve(samples: 16, grid: 24)
        #expect((flat.min() ?? 0) > 0.97)
        // Algol: deep primary eclipse (hot star hidden), shallow secondary.
        let al = CloseBinary.algolRoche.lightCurve(samples: 40, grid: 32)
        #expect(al[0] < al[20] && al[20] < al[10])
    }

    @Test func streamsAndFormat() throws {
        #expect(CloseBinary.betaLyrae.streamPath().count == 24)
        #expect(CloseBinary.wUMa.streamPath().isEmpty)
        for s in [PlanetSystem.wUrsaeMajoris, .betaLyrae, .algolRoche, .spica] {
            let doc = PlanetSystemDocument(system: s)
            #expect(doc.version == 4)
            #expect(try PlanetSystemDocument.decode(doc.encoded()).system == s)
        }
        #expect(DocumentFact.rows(for: .wUrsaeMajoris).contains { $0.label == "Close binary" && $0.value.hasPrefix("Contact") })
    }

    /// #123: far off the axis Ω rises again (centrifugal term); AW UMa had
    /// spurious "inside" points between its envelope (r ≈ 0.64) and r = 0.8.
    @Test func offAxisPointsAreNotInside() {
        let aw = CloseBinary.awUMa, s = aw.shape
        #expect(s.crossRadius > 0.63 && s.crossRadius < 0.72, "AW UMa cross radius \(s.crossRadius)")
        var spurious = 0
        for i in 0..<60 {
            let x = s.xMin + (s.xMax - s.xMin) * Double(i) / 59
            for r in stride(from: 0.7, through: 0.8, by: 0.01) where aw.inside(SIMD3(x, 0, r)) || aw.inside(SIMD3(x, r, 0)) {
                spurious += 1
            }
        }
        #expect(spurious == 0)
        // The envelope itself is untouched: the neck and the stars' centres.
        #expect(aw.inside(SIMD3(aw.lagrangeX(1), 0, 0)) && aw.inside(SIMD3(0, 0, 0.3)))
    }

    /// #147: past the companion, out towards L2, the corners of the bounds
    /// had "inside" points not connected to any star (loose arcs beyond
    /// AW UMa's companion, near x ≈ 1.32, off-axis ≈ 0.67). Every inside
    /// point must reach its star's centre along a straight line.
    @Test func everyInsidePointIsConnected() {
        for b in [CloseBinary.awUMa, .wUMa, .algolRoche, .betaLyrae, .spica] {
            let s = b.shape
            var stray = 0
            func check(_ p: SIMD3<Double>) {
                guard s.contains(p) else { return }
                let c = SIMD3<Double>(p.x < s.l1 ? 0 : 1, 0, 0)
                if (1..<80).contains(where: { !s.contains(c + (p - c) * Double($0) / 80) }) { stray += 1 }
            }
            let n = 120
            for i in 0..<n {
                for j in 0..<n {
                    let r = s.crossRadius * (Double(j) + 0.5) / Double(n)
                    check(SIMD3(s.xMin + (s.xMax - s.xMin) * (Double(i) + 0.5) / Double(n), r, 0))
                    // The outer ends, where the stray corners were.
                    check(SIMD3(s.xMax - 0.02 * Double(i) / Double(n), r, 0))
                    check(SIMD3(s.xMin + 0.02 * Double(i) / Double(n), r, 0))
                }
            }
            #expect(stray == 0, "q = \(b.massRatio): \(stray) stray inside points")
        }
    }

    @Test func lightCurveIsCached() {
        var b = CloseBinary.spica
        b.inclinationDeg = 61.5          // a key no other test uses
        #expect(!b.hasCachedLightCurve(samples: 12, grid: 12))
        let a = b.lightCurve(samples: 12, grid: 12)
        #expect(b.hasCachedLightCurve(samples: 12, grid: 12))
        #expect(b.lightCurve(samples: 12, grid: 12) == a)
    }
}
