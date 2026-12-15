import Foundation
import simd

/// Experimental eye-height camera for the surface view spike (#4).
/// Not public API: available through `@_spi(SurfaceSpike) import PlanetRender`.
@_spi(SurfaceSpike)
public struct SurfaceSpikeCamera: Sendable {
    /// Planet-fixed position (rotates with the planet).
    public var latitudeDeg: Double
    public var longitudeDeg: Double
    /// Eye height above terrain, or above the water surface over oceans.
    public var heightAboveGroundM: Double = 2
    /// 0 = north, 90 = east.
    public var headingDeg: Double = 0
    /// Positive looks up.
    public var pitchDeg: Double = 0

    public init(latitudeDeg: Double, longitudeDeg: Double, heightAboveGroundM: Double = 2,
                headingDeg: Double = 0, pitchDeg: Double = 0) {
        self.latitudeDeg = latitudeDeg
        self.longitudeDeg = longitudeDeg
        self.heightAboveGroundM = heightAboveGroundM
        self.headingDeg = headingDeg
        self.pitchDeg = pitchDeg
    }

    /// Unit direction from the planet centre in the planet frame (+Y = spin axis).
    var localDirection: SIMD3<Double> {
        let la = latitudeDeg * .pi / 180, lo = longitudeDeg * .pi / 180
        return SIMD3(cos(la) * cos(lo), sin(la), cos(la) * sin(lo))
    }
}

/// Local frame of a surface observer in world space.
struct SurfaceFrame {
    var up: SIMD3<Double>
    var north: SIMD3<Double>
    var east: SIMD3<Double>

    init(up: SIMD3<Double>, axis: SIMD3<Double>) {
        self.up = up
        // Tangent towards the spin axis; any tangent at the poles.
        var n = axis - up * simd_dot(axis, up)
        if simd_length(n) < 1e-9 { n = simd_cross(up, abs(up.x) < 0.9 ? SIMD3(1, 0, 0) : SIMD3(0, 0, 1)) }
        north = simd_normalize(n)
        east = simd_cross(north, up)
    }

    /// View direction for a heading (from north towards east) and a pitch (up positive), degrees.
    func direction(headingDeg: Double, pitchDeg: Double) -> SIMD3<Double> {
        let h = headingDeg * .pi / 180, p = pitchDeg * .pi / 180
        return simd_normalize((north * cos(h) + east * sin(h)) * cos(p) + up * sin(p))
    }
}

extension PlanetRenderer {
    /// Frame setup for `surfaceSpike`: camera at eye height over the local ground,
    /// near plane scaled to that height.
    func surfaceFrameSetup(_ s: SurfaceSpikeCamera, size: CGSize, rot: simd_float4x4,
                           rotD: simd_double3x3) -> FrameSetup {
        let local = s.localDirection
        // Point sample straight below (the orbit probe takes the max over kilometres).
        let h = terrainHeights(at: [SIMD3<Float>(local)], octaves: 13).first ?? 0
        let groundR = 1.0 + Double(max(h, waterLevel) * mountainScale)
        let metre = 1.0 / (spec.radiusKm * 1000)
        let upW = rotD * local
        let camPos = upW * (groundR + max(s.heightAboveGroundM, 0.1) * metre)
        let frame = SurfaceFrame(up: upW, axis: rotD * SIMD3(0, 1, 0))
        let forward = frame.direction(headingDeg: s.headingDeg, pitchDeg: s.pitchDeg)
        // A quarter of the eye height, as in orbit; reversed-Z float depth keeps the far range.
        let near = Float(max(s.heightAboveGroundM, 0.1) * 0.25 * metre)
        let aspect = Float(size.width / max(size.height, 1))
        let proj = reversedInfinitePerspective(fovY: 50 * .pi / 180, aspect: aspect, near: near)
        let view = lookAt(eye: .zero, target: SIMD3<Float>(forward), up: SIMD3<Float>(upW))
        return FrameSetup(rot: rot, rotD: rotD, camPos: camPos, camLocal: rotD.transpose * camPos,
                          altitude: simd_length(camPos) - 1, near: near, aspect: aspect,
                          proj: proj, view: view, forward: forward)
    }

    /// Sea level in the same units as `terrainHeights(at:octaves:)`.
    @_spi(SurfaceSpike) public var spikeWaterLevel: Float { waterLevel }

    /// Earth-like physical scattering scaled by the spec's density, in planet radii.
    /// Rayleigh 8 km / Mie 1.2 km scale heights; coefficients at sea level per metre.
    func spikeSkyUniforms(invViewProj: simd_float4x4, camRelCentre: SIMD3<Float>) -> GPUSkyUniforms {
        let rM = spec.radiusKm * 1000
        let d = Double(spec.atmosphereDensity)
        // Tint: Rayleigh ratios nudged towards the spec's air colour.
        let earth = SIMD3<Double>(5.8e-6, 13.5e-6, 33.1e-6)
        let c = SIMD3<Double>(spec.atmosphereColor)
        let tint = simd_mix(SIMD3<Double>(1, 1, 1), c / max(c.max(), 1e-3) * 1.5, SIMD3(repeating: 0.25))
        var u = GPUSkyUniforms()
        u.invViewProj = invViewProj
        u.camRelCentre = camRelCentre
        u.hR = Float(8000 / rM)
        u.hM = Float(1200 / rM)
        u.betaR = SIMD3<Float>(earth * tint * d * rM)
        u.betaM = Float(21e-6 * d * rM)
        u.top = Float(1 + 80_000 / rM)
        u.sunIntensity = 9
        u.ozone = Float(rM * d)
        return u
    }

    /// World direction for a sun at the given altitude and azimuth (degrees) seen
    /// from the spike observer, for `sunDirection`. Uses the current planet rotation.
    @_spi(SurfaceSpike)
    public func spikeSunDirection(altitudeDeg: Double, azimuthDeg: Double) -> SIMD3<Double>? {
        guard let s = surfaceSpike else { return nil }
        let f = frameSetup(size: CGSize(width: 1, height: 1))
        let frame = SurfaceFrame(up: f.rotD * s.localDirection, axis: f.rotD * SIMD3(0, 1, 0))
        return frame.direction(headingDeg: azimuthDeg, pitchDeg: altitudeDeg)
    }
}
