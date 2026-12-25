import Foundation

/// Physics and display helpers for neutron stars (#75).
public extension NeutronStarSystem {
    /// Schwarzschild radius in km (2GM/c², 2.953 km per M☉).
    var schwarzschildRadiusKm: Double { 2.953 * massSolar }

    /// Radius in Schwarzschild radii (≈ 2.9 for 1.4 M☉, 12 km). Always
    /// above 1.5 (the photon sphere), clamped for exotic inputs.
    var radiusRs: Double { max(radiusKm / schwarzschildRadiusKm, 1.6) }

    /// Fraction of the surface visible at once thanks to light bending
    /// (Beloborodov 2002: 1 − cos α ≈ (1 − cos ψ)(1 − Rs/R), so the visible
    /// cap reaches ψ_max with cos ψ_max = −Rs / (R − Rs)). 0.5 without gravity.
    var visibleSurfaceFraction: Double {
        let u = 1 / radiusRs
        let cosPsi = max(-1, -u / (1 - u))
        return (1 - cosPsi) / 2
    }

    /// Gravitational redshift factor 1 + z = 1 / √(1 − Rs/R) (≈ 1.2).
    var redshift: Double { 1 / (1 - 1 / radiusRs).squareRoot() }

    /// Spin period shown on screen: real periods are far too fast to watch,
    /// so they are slowed to between ~0.6 s (millisecond pulsars) and ~8 s
    /// (magnetars), keeping the order between kinds.
    var displaySpinPeriodSeconds: Double {
        let p = min(max(spinPeriodSeconds, 0.001), 12)
        return 0.6 + 7.4 * (log10(p) + 3) / (log10(12) + 3)
    }

    /// Spin phase 0 … 1 at display time `seconds`.
    func spinPhase(seconds: Double) -> Double {
        let x = seconds / displaySpinPeriodSeconds
        return x - x.rounded(.down)
    }

    /// Received beam intensity 0 … 1 at spin `phase` (0 … 1): two Gaussian
    /// pulses per turn when both poles sweep past the viewer, one when only
    /// the near pole does, none when the beams miss.
    func pulseIntensity(phase: Double) -> Double {
        let t = Double(magneticTiltDeg) * .pi / 180, v = Double(viewAngleDeg) * .pi / 180
        let w = Double(beamWidthDeg) * .pi / 180
        let a = 2 * .pi * phase
        // Angle between the line of sight and each magnetic pole.
        let c = cos(t) * cos(v) + sin(t) * sin(v) * cos(a)
        let north = acos(max(-1, min(1, c))), south = acos(max(-1, min(1, -c)))
        func beam(_ d: Double) -> Double { exp(-(d * d) / (2 * w * w)) }
        return min(1, beam(north) + beam(south))
    }

    /// Share of a turn with the beam above half intensity (duty cycle).
    var dutyCycle: Double {
        let n = 360
        return Double((0..<n).filter { pulseIntensity(phase: Double($0) / Double(n)) > 0.5 }.count) / Double(n)
    }

    /// Whether the viewer ever sees a pulse at the current geometry.
    var beamsSweepViewer: Bool { dutyCycle > 0 }

    /// Magnetar giant-flare brightness 0 … 1 at display time `seconds`: one
    /// short flare every ~40 s with a fast rise and slow decay; 0 for other kinds.
    func flareIntensity(seconds: Double) -> Double {
        guard kind == .magnetar else { return 0 }
        let period = 40.0
        let t = seconds - (seconds / period).rounded(.down) * period
        let start = 12.0
        let dt = t - start
        guard dt > 0, dt < 6 else { return 0 }
        return dt < 0.2 ? dt / 0.2 : exp(-(dt - 0.2) / 1.2)
    }
}
