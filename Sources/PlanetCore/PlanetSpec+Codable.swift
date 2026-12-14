import Foundation
import simd

/// Decoding with defaults: only `fab` is required. Every missing field takes
/// the value of `PlanetSpec.preset(fab, seed:)`, so files written by older
/// versions keep loading when fields are added.
extension PlanetSpec {
    enum CodingKeys: String, CodingKey {
        case name, fab, seed, radiusKm, waterCoverage, vegetation, mountainHeightKm, plateCount
        case craterDensity, cloudCoverage, axialTiltDeg, iceCoverage, atmosphereDensity
        case rockColor, vegetationColor, oceanColor, atmosphereColor
        case bandColorA, bandColorB, hasRings, ringInnerRadii, ringOuterRadii, starTemperatureK
        case population, techLevel, cloudColor, haze, volcanism, aurora
        case insolation, starAngularDiameterDeg
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let fab = try c.decode(FABCode.self, forKey: .fab)
        let seed = try c.decodeIfPresent(UInt64.self, forKey: .seed) ?? Self.defaultSeed
        var s = PlanetSpec.preset(fab, seed: seed)
        func read<T: Decodable>(_ key: CodingKeys, into value: inout T) throws {
            if let v = try c.decodeIfPresent(T.self, forKey: key) { value = v }
        }
        try read(.name, into: &s.name)
        try read(.radiusKm, into: &s.radiusKm)
        try read(.waterCoverage, into: &s.waterCoverage)
        try read(.vegetation, into: &s.vegetation)
        try read(.mountainHeightKm, into: &s.mountainHeightKm)
        try read(.plateCount, into: &s.plateCount)
        try read(.craterDensity, into: &s.craterDensity)
        try read(.cloudCoverage, into: &s.cloudCoverage)
        try read(.axialTiltDeg, into: &s.axialTiltDeg)
        try read(.iceCoverage, into: &s.iceCoverage)
        try read(.atmosphereDensity, into: &s.atmosphereDensity)
        try read(.rockColor, into: &s.rockColor)
        try read(.vegetationColor, into: &s.vegetationColor)
        try read(.oceanColor, into: &s.oceanColor)
        try read(.atmosphereColor, into: &s.atmosphereColor)
        try read(.bandColorA, into: &s.bandColorA)
        try read(.bandColorB, into: &s.bandColorB)
        try read(.hasRings, into: &s.hasRings)
        try read(.ringInnerRadii, into: &s.ringInnerRadii)
        try read(.ringOuterRadii, into: &s.ringOuterRadii)
        try read(.starTemperatureK, into: &s.starTemperatureK)
        try read(.population, into: &s.population)
        try read(.techLevel, into: &s.techLevel)
        try read(.cloudColor, into: &s.cloudColor)
        try read(.haze, into: &s.haze)
        try read(.volcanism, into: &s.volcanism)
        try read(.aurora, into: &s.aurora)
        try read(.insolation, into: &s.insolation)
        try read(.starAngularDiameterDeg, into: &s.starAngularDiameterDeg)
        self = s
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name)
        try c.encode(fab, forKey: .fab)
        try c.encode(seed, forKey: .seed)
        try c.encode(radiusKm, forKey: .radiusKm)
        try c.encode(waterCoverage, forKey: .waterCoverage)
        try c.encode(vegetation, forKey: .vegetation)
        try c.encode(mountainHeightKm, forKey: .mountainHeightKm)
        try c.encode(plateCount, forKey: .plateCount)
        try c.encode(craterDensity, forKey: .craterDensity)
        try c.encode(cloudCoverage, forKey: .cloudCoverage)
        try c.encode(axialTiltDeg, forKey: .axialTiltDeg)
        try c.encode(iceCoverage, forKey: .iceCoverage)
        try c.encode(atmosphereDensity, forKey: .atmosphereDensity)
        try c.encode(rockColor, forKey: .rockColor)
        try c.encode(vegetationColor, forKey: .vegetationColor)
        try c.encode(oceanColor, forKey: .oceanColor)
        try c.encode(atmosphereColor, forKey: .atmosphereColor)
        try c.encode(bandColorA, forKey: .bandColorA)
        try c.encode(bandColorB, forKey: .bandColorB)
        try c.encode(hasRings, forKey: .hasRings)
        try c.encode(ringInnerRadii, forKey: .ringInnerRadii)
        try c.encode(ringOuterRadii, forKey: .ringOuterRadii)
        try c.encode(starTemperatureK, forKey: .starTemperatureK)
        try c.encode(population, forKey: .population)
        try c.encode(techLevel, forKey: .techLevel)
        try c.encode(cloudColor, forKey: .cloudColor)
        try c.encode(haze, forKey: .haze)
        try c.encode(volcanism, forKey: .volcanism)
        try c.encode(aurora, forKey: .aurora)
        try c.encode(insolation, forKey: .insolation)
        try c.encode(starAngularDiameterDeg, forKey: .starAngularDiameterDeg)
    }
}

/// Value checks for a spec: ranges, and consistency between the sliders and
/// the FAB code. Errors make a spec unrenderable or contradict the code;
/// notes flag values the code does not describe well.
public extension PlanetSpec {
    var findings: [FABFinding] {
        var out = fab.findings
        func range<T: Comparable>(_ name: String, _ v: T, _ r: ClosedRange<T>) {
            if !r.contains(v) { out.append(.init(.error, "\(name) \(v) is outside \(r.lowerBound)…\(r.upperBound).")) }
        }
        range("Radius (km)", radiusKm, 100...300_000)
        range("Water", waterCoverage, 0...1)
        range("Vegetation", vegetation, 0...1)
        range("Mountain height (km)", mountainHeightKm, 0...30)
        range("Plates", plateCount, 0...64)
        range("Craters", craterDensity, 0...1)
        range("Clouds", cloudCoverage, 0...1)
        range("Axial tilt (°)", axialTiltDeg, 0...180)
        range("Ice", iceCoverage, 0...1)
        range("Atmosphere density", atmosphereDensity, 0...10)
        range("Star temperature (K)", starTemperatureK, 2000...40_000)
        range("Population", population, 0...1)
        range("Tech level", techLevel, 0...1)
        range("Haze", haze, 0...1)
        range("Volcanism", volcanism, 0...1)
        range("Aurora", aurora, 0...1)
        range("Insolation", insolation, 0...100_000)
        range("Star angular diameter (°)", starAngularDiameterDeg, 0...180)
        for (name, c) in [("Rock", rockColor), ("Vegetation", vegetationColor), ("Ocean", oceanColor),
                          ("Atmosphere", atmosphereColor), ("Band A", bandColorA), ("Band B", bandColorB), ("Cloud", cloudColor)]
        where c.min() < 0 || c.max() > 1 {
            out.append(.init(.error, "\(name) colour components must be within 0…1."))
        }
        if hasRings && !(ringInnerRadii > 1 && ringOuterRadii > ringInnerRadii) {
            out.append(.init(.error, "Rings need 1 < inner radius < outer radius (in planet radii)."))
        }

        // Consistency with the FAB code.
        let solid = !fab.isGiant
        if fab.atmosphere == "C" && atmosphereDensity > 0.05 {
            out.append(.init(.note, "A:C is practical vacuum; atmosphere density \(atmosphereDensity) reads as air."))
        }
        if fab.atmosphere != "C" && solid && atmosphereDensity == 0 {
            out.append(.init(.note, "A:\(fab.atmosphere) has gas, but atmosphere density is 0."))
        }
        if solid && fab.biology == "A" && vegetation > 0.05 {
            out.append(.init(.note, "B:A is sterile; vegetation \(vegetation) suggests life."))
        }
        if solid && "AEI".contains(fab.physical) && waterCoverage > 0.2 {
            out.append(.init(.note, "F:\(fab.physical) is dry; water \(waterCoverage) reads as mixed land and sea."))
        }
        if solid && "GK".contains(fab.physical) && waterCoverage < 0.8 && iceCoverage < 0.8 {
            out.append(.init(.note, "F:\(fab.physical) is ocean-dominated; water \(waterCoverage) reads as mixed."))
        }
        return out
    }
}
