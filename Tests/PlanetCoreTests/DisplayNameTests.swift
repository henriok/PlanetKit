@testable import PlanetCore
import Testing

/// Growing enums carry an English label, so hosts need no exhaustive switch (#139).
@Suite struct DisplayNameTests {
    static func check<E: CaseIterable>(_: E.Type, _ name: (E) -> String) {
        let names = E.allCases.map(name)
        let empty = names.contains { $0.isEmpty }, distinct = Set(names).count == names.count
        #expect(!empty, "\(E.self) has an empty displayName")
        #expect(distinct, "\(E.self) has duplicate displayNames")
    }

    @Test func everyCaseHasADistinctName() {
        Self.check(StellarStage.self, \.displayName)
        Self.check(NeutronStarKind.self, \.displayName)
        Self.check(Nebula.Shape.self, \.displayName)
        Self.check(StarWind.Kind.self, \.displayName)
        Self.check(CloseBinary.Kind.self, \.displayName)
        Self.check(StarVariability.Kind.self, \.displayName)
        Self.check(AsteroidBelt.Composition.self, \.displayName)
        Self.check(PlanetFeature.Kind.self, \.displayName)
        Self.check(GiantStormStyle.self, \.displayName)
        #expect(Nebula.Centre.whiteDwarf.displayName == "White dwarf")
    }
}
