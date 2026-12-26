import CoreGraphics
import Foundation
import ImageIO
import Metal
import UniformTypeIdentifiers

extension SystemRenderer {
    /// Renders one frame offscreen.
    public func capture(width: Int, height: Int) throws -> CGImage {
        try captureTimed(width: width, height: height).image
    }

    /// Renders `frames` frames offscreen and returns the last with the
    /// average GPU time per frame in ms (performance tests, self-test).
    @_spi(Diagnostics) public func captureTimed(width: Int, height: Int, frames: Int = 1) throws -> (image: CGImage, gpuMs: Double) {
        // Offscreen frames are deterministic: no waiting for the background curve.
        if binaryCurve == nil, let cb = system.closeBinary {
            binaryCurve = cb.lightCurve(samples: Self.binaryCurveSamples, grid: Self.binaryCurveGrid)
        }
        if offscreenPSO == nil {
            offscreenPSO = try SystemPipelines(device: device, library: library, color: hdrSceneFormat, depth: .depth32Float,
                                               samples: Self.sceneSamples)
        }
        guard let pso = offscreenPSO else { throw HostModeError.notPrepared }
        return try captureFrames(device: device, queue: queue, width: width, height: height, frames: frames) { cmd, pass in
            try encodeHDR(cmd: cmd, destination: pass, format: .bgra8Unorm_srgb, samples: 1,
                          size: CGSize(width: width, height: height), pso: pso, tonemap: true)
        }
    }

    /// Moves the simulation on without a view (scripted shots).
    public func step(seconds: Double) { advance(dt: seconds) }
}
