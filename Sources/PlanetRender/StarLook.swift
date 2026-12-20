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
    /// Displayed disc level (0…1, after tone mapping) at the centre.
    static let systemStarDiscGain: Float = 0.97
    /// Disc profile: base + weight · mu. Nearly flat (no dark limb): at
    /// system scale a star reads as a glowing ball, not a shaded sphere.
    static let systemStarLimbBase: Float = 0.88
    static let systemStarLimbWeight: Float = 0.12
    /// The disc's edge colour fades into the halo over ~1/falloff radii.
    static let systemStarEdgeFalloff: Float = 9.0
    /// Halo: gain · exp(−falloff · (r − 1)) / r.
    static let systemStarGlowFalloff: Float = 1.6
    static let systemStarGlowGain: Float = 0.6
    /// Extra saturation of the flat system-view disc, to match the close-ups
    /// (whose limb darkening and texture deepen the colour).
    static let systemStarTintBoost: Float = 1.35

    // MARK: Star colour (all views)

    /// `StarColor.display` = blackbody^exponent: pushes the pale blackbody
    /// towards the familiar spectral-class colours (G yellow-white, K orange,
    /// M red-orange, A/B/O white-blue to blue).
    static let tintExponent: Float = 5.0
    /// Milder push for hot (bluish) stars, so they read white-blue, not navy.
    static let tintExponentHot: Float = 2.2

    /// Shared Metal helpers so every star view derives its palette from the
    /// same tint: `starGlow` (saturated: halo, corona, flames, loops) and
    /// `starEmber` (deep: lanes, spots, cool plasma). Both keep the tint's
    /// brightness (variability scales it).
    static let metalHelpers = """
    inline float3 starShade(float3 tint, float e) {
        float m = max(max(tint.x, tint.y), max(tint.z, 1e-4));
        float3 c = pow(max(tint / m, 1e-4), float3(e));
        return c / max(max(c.x, c.y), c.z) * m;
    }
    // StarColor.display from a physical (normalised) blackbody colour.
    inline float3 starTint(float3 rgb) {
        return starShade(rgb, rgb.z > rgb.x ? kStarTintExponentHot : kStarTintExponent);
    }
    inline float3 starGlow(float3 tint) { return starShade(tint, 1.6); }
    inline float3 starEmber(float3 tint) { return starShade(tint, 3.0); }
    // Inverse of the ACES fit in Post.metal (per channel): the HDR value that
    // tone maps to display value y. Lets a disc keep its exact colour while
    // staying bright enough (> 1) to bloom.
    inline float3 acesInverse(float3 y) {
        y = clamp(y, 0.0, 0.985);
        float3 a = 2.51 - 2.43 * y, b = 0.03 - 0.59 * y, c = -0.14 * y;
        return (-b + sqrt(b * b - 4.0 * a * c)) / (2.0 * a);
    }
    // The System view's star: an evenly glowing disc in the display colour
    // that runs smoothly into its halo. `r` in star radii from the centre,
    // `tint` = display colour (brightness scales it), `exposure` = the
    // presentation's exposure scale. Shared by System.metal and the
    // close-up's .system style so the two always match.
    inline float3 systemStar(float r, float3 tint, float exposure) {
        float m = max(max(tint.x, tint.y), tint.z);
        float3 hue = pow(tint / max(m, 1e-4), float3(kSysStarTintBoost));
        float lvl = clamp(kSysStarDiscGain * m, 0.0, 1.0);
        float ex = max(exposure, 1e-4);
        if (r < 1.0) {
            float mu = sqrt(1.0 - r * r);
            return acesInverse(hue * lvl * (kSysStarLimbBase + kSysStarLimbWeight * mu)) / ex;
        }
        float3 edge = acesInverse(hue * lvl * kSysStarLimbBase) / ex;
        return edge * exp(-(r - 1.0) * kSysStarEdgeFalloff)
             + starGlow(tint) * exp(-(r - 1.0) * kSysStarGlowFalloff) * kSysStarGlowGain / r;
    }
    """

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
            ("kSysStarEdgeFalloff", systemStarEdgeFalloff),
            ("kSysStarGlowGain", systemStarGlowGain),
            ("kStarTintExponent", tintExponent),
            ("kStarTintExponentHot", tintExponentHot),
            ("kSysStarTintBoost", systemStarTintBoost)
        ]
        // `Float.description` is the shortest text that round-trips, so Metal
        // parses exactly the same value.
        return "// Generated from StarLook.swift.\n"
            + values.map { "constant float \($0.0) = \($0.1.description);" }.joined(separator: "\n") + "\n"
            + metalHelpers + "\n"
    }
}
