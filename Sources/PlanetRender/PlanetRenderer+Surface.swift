import Foundation
import PlanetCore
import simd

extension PlanetRenderer {
    /// Frame setup for `surface`: camera at eye height over the local ground,
    /// near plane scaled to that height.
    func surfaceFrameSetup(_ s: SurfaceCamera, size: CGSize, rot: simd_float4x4,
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
        let fov = Float(min(max(s.fovYDeg, 5), 120) * .pi / 180)
        let proj = reversedInfinitePerspective(fovY: fov, aspect: aspect, near: near)
        let view = lookAt(eye: .zero, target: SIMD3<Float>(forward), up: SIMD3<Float>(upV))
        return FrameSetup(rot: rot, rotD: rotD, camPos: camPos, camLocal: rotD.transpose * camPos,
                          altitude: simd_length(camPos) - 1, near: near, aspect: aspect,
                          proj: proj, view: view, forward: forward)
    }

    /// Sea level in the same units as `terrainHeights(at:octaves:)`.
    public var seaLevel: Float { waterLevel }

    /// Surface observer straight below an orbit camera, at the camera's
    /// altitude, looking down (the orbit view). Start of a landing transition.
    public func surfaceCamera(below orbit: OrbitCamera) -> SurfaceCamera {
        SurfaceCamera(coordinate: geoCoordinate(below: orbit),
                      heightAboveGroundM: orbit.altitude * spec.radiusKm * 1000, headingDeg: 0, pitchDeg: -90)
    }

    /// Observer frame (east/north/up in world space) for the current surface camera.
    func surfaceObserverFrame() -> (frame: SurfaceFrame, camPos: SIMD3<Double>)? {
        guard surface != nil else { return nil }
        let f = frameSetup(size: CGSize(width: 1, height: 1))
        let up = simd_normalize(f.camPos)
        return (SurfaceFrame(up: up, axis: f.rotD * SIMD3(0, 1, 0)), f.camPos)
    }

    /// World direction for a sun at the given altitude and azimuth (degrees)
    /// seen from the surface camera, for `sunDirection`. Nil in orbit.
    public func sunDirection(altitudeDeg: Double, azimuthDeg: Double) -> SIMD3<Double>? {
        surfaceObserverFrame()?.frame.direction(headingDeg: azimuthDeg, pitchDeg: altitudeDeg)
    }

    /// Sky seen by the surface camera this frame. Nil in orbit.
    /// `hostToOrbitFrame` rotates host directions (e.g. ICRS) into the world frame.
    public func skyState(hostToOrbitFrame: simd_quatd = simd_quatd(ix: 0, iy: 0, iz: 0, r: 1)) -> SkyState? {
        guard let (frame, camPos) = surfaceObserverFrame() else { return nil }
        let sun = frame.horizontal(sunDirection)
        let k = Self.skyBrightness(atmosphereDensity: Double(spec.atmosphereDensity))
        return SkyState(celestialToLocal: frame.worldToLocal * hostToOrbitFrame,
                        sunAltitudeDeg: sun.altitudeDeg, sunAzimuthDeg: sun.azimuthDeg,
                        sunTransmittance: sunTransmittance(camPos: camPos),
                        limitingMagnitude: SkyState.limitingMagnitude(sunAltitudeDeg: sun.altitudeDeg, skyBrightness: k),
                        extinctionZenithMag: 0.28 * Double(spec.atmosphereDensity))
    }

    /// How bright the day sky is relative to Earth (0 airless, 1 at Earth density and above).
    static func skyBrightness(atmosphereDensity d: Double) -> Double { min(max(d, 0), 1) }
}
