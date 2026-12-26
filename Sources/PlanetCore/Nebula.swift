import Foundation

/// A glowing gas cloud round a dead or dying star (#73, #111): planetary
/// nebulae round white dwarfs, supernova remnants and pulsar wind nebulae.
/// Selectable states, not events: the gas only expands slowly in display
/// time. Rendered by `NebulaRenderer`; carried in `PlanetSystem.nebula`.
public struct Nebula: Codable, Sendable, Equatable {
    /// New cases may be added in minor releases; switch with `@unknown default`
    /// or show `displayName`.
    public enum Shape: String, Codable, Sendable, CaseIterable {
        /// Thin spherical shell (Cas A, young remnants).
        case shell
        /// Thick torus seen near pole-on (Ring Nebula, Helix).
        case ring
        /// Two lobes along an axis with a pinched waist (Butterfly, Homunculus).
        case bipolar
        /// Torn web of thin filaments (Veil, old remnants).
        case filaments
        /// Filament cage round a synchrotron glow (Crab).
        case windNebula
    }

    /// What sits at the centre.
    /// New cases may be added in minor releases; switch with `@unknown default`
    /// or show `displayName`.
    public enum Centre: String, Codable, Sendable {
        /// Nothing visible at the centre.
        case none
        /// Hot white dwarf (planetary nebulae).
        case whiteDwarf
        /// Neutron star or pulsar (supernova remnants, wind nebulae).
        case neutronStar
        /// A living star.
        case star
    }

    /// Display name.
    public var name: String
    /// Overall form.
    public var shape: Shape
    /// What sits at the centre.
    public var centre: Centre
    /// Outer radius in light years (display scale is set by the renderer).
    public var radiusLy: Double
    /// Shell thickness as a share of the radius (0.05 … 0.9).
    public var thickness: Double
    /// Symmetry axis tilt to the line of sight in degrees (0 = pole-on).
    public var axisTiltDeg: Double
    /// Position angle of the axis on the sky in degrees.
    public var axisAngleDeg: Double
    /// Line strengths 0 … 2: Hα 656 nm (red), [N II] 658 nm (deep red),
    /// [O III] 501 nm (teal); synchrotron is blue-white continuum.
    public var hAlpha: Double
    /// [N II] emission strength (red).
    public var nitrogen: Double
    /// [O III] emission strength (teal).
    public var oxygen: Double
    /// Synchrotron glow strength (blue-white, wind nebulae).
    public var synchrotron: Double
    /// Clumpiness 0 … 1 (knots and filaments).
    public var turbulence: Double
    /// Expansion speed in km/s (sets the display growth rate).
    public var expansionKmS: Double
    /// Age in years (fragmentation grows with age).
    public var ageYears: Double
    /// Centre star temperature in K (white dwarfs 25 000–200 000 K).
    public var centreTemperatureK: Double
    /// Seed for the filaments and turbulence.
    public var seed: UInt64

    /// A nebula; see the properties for units.
    public init(name: String = "Nebula", shape: Shape = .shell, centre: Centre = .whiteDwarf, radiusLy: Double = 1,
                thickness: Double = 0.25, axisTiltDeg: Double = 30, axisAngleDeg: Double = 0, hAlpha: Double = 1,
                nitrogen: Double = 0.4, oxygen: Double = 0.8, synchrotron: Double = 0, turbulence: Double = 0.5,
                expansionKmS: Double = 25, ageYears: Double = 10_000, centreTemperatureK: Double = 100_000,
                seed: UInt64 = 1) {
        self.name = name
        self.shape = shape
        self.centre = centre
        self.radiusLy = min(max(radiusLy, 0.01), 200)
        self.thickness = min(max(thickness, 0.05), 0.9)
        self.axisTiltDeg = min(max(axisTiltDeg, 0), 90)
        self.axisAngleDeg = axisAngleDeg
        self.hAlpha = min(max(hAlpha, 0), 2)
        self.nitrogen = min(max(nitrogen, 0), 2)
        self.oxygen = min(max(oxygen, 0), 2)
        self.synchrotron = min(max(synchrotron, 0), 2)
        self.turbulence = min(max(turbulence, 0), 1)
        self.expansionKmS = max(expansionKmS, 0)
        self.ageYears = max(ageYears, 1)
        self.centreTemperatureK = min(max(centreTemperatureK, 3000), 300_000)
        self.seed = seed
    }

    /// Fractional growth of the radius per display second: real expansion
    /// (radius / age) sped up so a minute shows a visible but gentle swell.
    public var displayGrowthPerSecond: Double { 0.002 * min(max(expansionKmS / 1000, 0.02), 10).squareRoot() }

    /// Radius scale at display time `seconds`: 1 at 0, easing towards 1.25,
    /// so the gas visibly swells but the framing stays bounded.
    public func displayScale(seconds: Double) -> Double {
        1 + 0.25 * (1 - exp(-displayGrowthPerSecond * max(seconds, 0)))
    }

    /// Mean apparent colour of the emission (linear RGB, brightest channel 1),
    /// for the system view's central glow and host UI swatches.
    public var emissionColor: SIMD3<Double> {
        let c = SIMD3(1.0, 0.18, 0.22) * hAlpha + SIMD3(0.85, 0.1, 0.3) * nitrogen
            + SIMD3(0.12, 0.85, 0.75) * oxygen + SIMD3(0.65, 0.78, 1.0) * synchrotron
        let m = max(c.x, c.y, c.z, 1e-6)
        return c / m
    }
}

extension Nebula.Shape {
    /// English name for labels; covers every case, so hosts need no switch.
    public var displayName: String {
        switch self {
        case .shell: "Shell"
        case .ring: "Ring"
        case .bipolar: "Bipolar"
        case .filaments: "Filaments"
        case .windNebula: "Pulsar wind nebula"
        }
    }
}

extension Nebula.Centre {
    /// English name for labels; covers every case, so hosts need no switch.
    public var displayName: String {
        switch self {
        case .none: "None"
        case .whiteDwarf: "White dwarf"
        case .neutronStar: "Neutron star"
        case .star: "Star"
        }
    }
}
