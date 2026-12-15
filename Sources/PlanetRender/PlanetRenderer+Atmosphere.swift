import Foundation
import simd

/// Physical atmosphere for the surface sky pass and sun extinction (#4).
extension PlanetRenderer {
    /// Earth-like physical scattering scaled by the spec's density, in planet radii.
    /// Rayleigh 8 km / Mie 1.2 km scale heights; coefficients at sea level per metre.
    func skyUniforms(invViewProj: simd_float4x4, camRelCentre: SIMD3<Float>) -> GPUSkyUniforms {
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
        u.sunIntensity = StarLook.surfaceSkySunIntensity
        u.ozone = Float(rM * d)
        return u
    }

    /// Transmittance of sunlight from the top of the atmosphere to the eye, with the
    /// same coefficients as the sky pass (Rayleigh, Mie, ozone). 0 below the horizon.
    func sunTransmittance(camPos: SIMD3<Double>) -> SIMD3<Float> {
        guard spec.atmosphereDensity > 0.01 else { return .one }
        let u = skyUniforms(invViewProj: .init(1), camRelCentre: .zero)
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
}
