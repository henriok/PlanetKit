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
}
