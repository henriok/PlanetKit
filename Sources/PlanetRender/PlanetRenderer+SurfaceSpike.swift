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
        // Screen-up tilts with the pitch (no roll); stays valid looking straight down.
        let upV = frame.direction(headingDeg: s.headingDeg, pitchDeg: s.pitchDeg + 90)
        // A quarter of the eye height, as in orbit; reversed-Z float depth keeps the far range.
        let near = Float(max(s.heightAboveGroundM, 0.1) * 0.25 * metre)
        let aspect = Float(size.width / max(size.height, 1))
        let proj = reversedInfinitePerspective(fovY: 50 * .pi / 180, aspect: aspect, near: near)
        let view = lookAt(eye: .zero, target: SIMD3<Float>(forward), up: SIMD3<Float>(upV))
        return FrameSetup(rot: rot, rotD: rotD, camPos: camPos, camLocal: rotD.transpose * camPos,
                          altitude: simd_length(camPos) - 1, near: near, aspect: aspect,
                          proj: proj, view: view, forward: forward)
    }

    /// Sea level in the same units as `terrainHeights(at:octaves:)`.
    @_spi(SurfaceSpike) public var spikeWaterLevel: Float { waterLevel }

    /// Share of the surface sky pass at a height above ground: 1 below 1 km,
    /// 0 above 20 km, log-smooth in between. The orbital shell takes the rest.
    @_spi(SurfaceSpike)
    public static func spikeSkyWeight(heightAboveGroundM h: Double) -> Double {
        let x = (log(max(h, 1)) - log(1000.0)) / (log(20_000.0) - log(1000.0))
        let c = min(max(x, 0), 1)
        return 1 - c * c * (3 - 2 * c)
    }

    /// Surface observer straight below an orbit camera, at the camera's altitude,
    /// looking at the planet centre (the orbit view). Uses the current planet rotation.
    @_spi(SurfaceSpike)
    public func spikeSurfaceCamera(below orbit: OrbitCamera) -> SurfaceSpikeCamera {
        let f = frameSetup(size: CGSize(width: 1, height: 1))
        let local = f.rotD.transpose * orbit.direction
        return SurfaceSpikeCamera(latitudeDeg: asin(min(max(local.y, -1), 1)) * 180 / .pi,
                                  longitudeDeg: atan2(local.z, local.x) * 180 / .pi,
                                  heightAboveGroundM: orbit.altitude * spec.radiusKm * 1000,
                                  headingDeg: 0, pitchDeg: -90)
    }

    /// Camera on the path from `start` (usually `spikeSurfaceCamera(below:)`) to `end`
    /// at `t` in 0...1. Height is interpolated logarithmically, position along the
    /// great circle; the view stays on the ground below until the last part of the
    /// descent, then turns up towards `end`'s heading and pitch.
    @_spi(SurfaceSpike)
    public static func spikeTransition(from start: SurfaceSpikeCamera, to end: SurfaceSpikeCamera,
                                       t: Double) -> SurfaceSpikeCamera {
        let u = min(max(t, 0), 1)
        let ease = u * u * (3 - 2 * u)
        let a = start.localDirection, b = end.localDirection
        let angle = acos(min(max(simd_dot(a, b), -1), 1))
        // Ground track covered early, so the last part is a vertical descent.
        let k = min(ease * 1.5, 1)
        let dir = angle < 1e-9 ? b : simd_normalize(a * sin((1 - k) * angle) + b * sin(k * angle))
        let h = exp(log(max(start.heightAboveGroundM, 0.1)) * (1 - ease) + log(max(end.heightAboveGroundM, 0.1)) * ease)
        let turn = max(0, (u - 0.6) / 0.4)
        let look = turn * turn * (3 - 2 * turn)
        var dh = (end.headingDeg - start.headingDeg).truncatingRemainder(dividingBy: 360)
        if dh > 180 { dh -= 360 } else if dh < -180 { dh += 360 }
        return SurfaceSpikeCamera(latitudeDeg: asin(min(max(dir.y, -1), 1)) * 180 / .pi,
                                  longitudeDeg: atan2(dir.z, dir.x) * 180 / .pi,
                                  heightAboveGroundM: h,
                                  headingDeg: start.headingDeg + dh * min(ease * 1.5, 1),
                                  pitchDeg: start.pitchDeg + (end.pitchDeg - start.pitchDeg) * look)
    }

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

    /// Transmittance of sunlight from the top of the atmosphere to the eye, with the
    /// same coefficients as the sky pass (Rayleigh, Mie, ozone). 0 below the horizon.
    func spikeSunTransmittance(camPos: SIMD3<Double>) -> SIMD3<Float> {
        guard spec.atmosphereDensity > 0.01 else { return .one }
        let u = spikeSkyUniforms(invViewProj: .init(1), camRelCentre: .zero)
        let l = simd_normalize(sunDirection)
        let top = Double(u.top)
        // Distance to the top of the atmosphere along the sun direction.
        let b = simd_dot(camPos, l), c = simd_dot(camPos, camPos) - top * top
        let disc = b * b - c
        guard disc > 0 else { return .one }
        let tMax = -b + disc.squareRoot()
        // Ray into the smooth sphere: the sun is below the horizon.
        let cg = simd_dot(camPos, camPos) - 1
        if b < 0 && b * b - cg > 0 { return .zero }
        var odR = 0.0, odM = 0.0
        let n = 64
        for i in 0..<n {
            let s = (Double(i) + 0.5) / Double(n)
            let t = tMax * s * s, dt = tMax * 2 * s / Double(n)
            let h = max(simd_length(camPos + l * t) - 1, 0)
            odR += exp(-h / Double(u.hR)) * dt
            odM += exp(-h / Double(u.hM)) * dt
        }
        let betaO = SIMD3<Double>(0.65, 1.88, 0.085) * 1e-6 * Double(u.ozone) * 6
        let tau = SIMD3<Double>(u.betaR) * odR + Double(u.betaM) * 1.1 * odM + betaO * odR
        return SIMD3<Float>(Float(exp(-tau.x)), Float(exp(-tau.y)), Float(exp(-tau.z)))
    }

    /// Sun transmittance for the current spike observer (tests and tools).
    @_spi(SurfaceSpike)
    public var spikeSunTransmittance: SIMD3<Float> {
        spikeSunTransmittance(camPos: frameSetup(size: CGSize(width: 1, height: 1)).camPos)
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
