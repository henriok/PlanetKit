import Foundation

/// Presentation constants for how stars look and light their planets.
///
/// These are *not* physical quantities: they are tuned so a star reads well
/// on an SDR display with the current per-shader tone mapping. Physical star
/// inputs (temperature, radius, luminosity, mass) live in `PlanetSystem`; see
/// `docs/STARS.md` for which value is which.
///
/// The shader constants are injected into both Metal libraries by
/// `ShaderLibrary` (see `metalSource`), so Swift and Metal share one source.
/// Changing a value changes rendered output and the reference images.
enum StarLook {
    // MARK: Light on the planet (PlanetRenderer)

    /// Gain on the blackbody colour for the light reaching a planet.
    static let sunLightGain: Float = 1.7
    /// Daylight compression: brightness = clamp(insolation ^ exponent, min, max).
    static let daylightExponent: Float = 0.4
    static let daylightMin: Float = 0.02
    static let daylightMax: Float = 3

    // MARK: Sky seen from the surface (PlanetRenderer+Atmosphere, 55_Sky.metal)

    /// Gain on scattered sunlight in the surface sky pass (radiance scale before
    /// tone mapping). The scattering coefficients themselves are physical.
    static let surfaceSkySunIntensity: Float = 9

    // MARK: Star disc seen from a planet (sun billboard, 50_Shells.metal)

    /// Billboard half-size in disc radii (room for the glow).
    static let sunQuad: Float = 4.0
    /// HDR gain of the photosphere before tone mapping.
    static let sunDiscGain: Float = 6.0
    /// Limb darkening: base + weight · sqrt(1 − r²).
    static let sunLimbBase: Float = 0.6
    static let sunLimbWeight: Float = 0.4
    /// Near halo: gain · exp(−falloff · (r − 1)), faded out from `glowFadeStart · sunQuad`.
    static let sunGlowFalloff: Float = 2.2
    static let sunGlowGain: Float = 0.35
    static let sunGlowFadeStart: Float = 0.6

    // MARK: Star in the system view (System.metal)

    /// Billboard extent in star radii (room for the halo).
    static let systemStarQuad: Float = 6.0
    /// HDR gain of the photosphere before tone mapping.
    static let systemStarDiscGain: Float = 3.0
    /// Limb darkening: base + weight · mu.
    static let systemStarLimbBase: Float = 0.4
    static let systemStarLimbWeight: Float = 0.6
    /// Halo: gain · exp(−falloff · (r − 1)) / r.
    static let systemStarGlowFalloff: Float = 1.6
    static let systemStarGlowGain: Float = 0.6

    /// Metal declarations of the shader constants above.
    static var metalSource: String {
        let values: [(String, Float)] = [
            ("kSunQuad", sunQuad),
            ("kSunDiscGain", sunDiscGain),
            ("kSunLimbBase", sunLimbBase),
            ("kSunLimbWeight", sunLimbWeight),
            ("kSunGlowFalloff", sunGlowFalloff),
            ("kSunGlowGain", sunGlowGain),
            ("kSunGlowFadeStart", sunGlowFadeStart),
            ("kSysStarQuad", systemStarQuad),
            ("kSysStarDiscGain", systemStarDiscGain),
            ("kSysStarLimbBase", systemStarLimbBase),
            ("kSysStarLimbWeight", systemStarLimbWeight),
            ("kSysStarGlowFalloff", systemStarGlowFalloff),
            ("kSysStarGlowGain", systemStarGlowGain)
        ]
        // `Float.description` is the shortest text that round-trips, so Metal
        // parses exactly the same value.
        return "// Generated from StarLook.swift.\n"
            + values.map { "constant float \($0.0) = \($0.1.description);" }.joined(separator: "\n") + "\n"
    }
}
