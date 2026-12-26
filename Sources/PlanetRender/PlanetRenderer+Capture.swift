import CoreGraphics
import Foundation
import ImageIO
import Metal
import UniformTypeIdentifiers

extension PlanetRenderer {
    /// Renders offscreen until patch generation has converged, so detail is
    /// complete (up to 240 frames), and returns the frame.
    public func capture(width: Int, height: Int) throws -> CGImage {
        try capture(width: width, height: height, maxFrames: 240)
    }

    /// Writes a converged frame as PNG, rendering at most `maxFrames` frames.
    public func capturePNG(to url: URL, width: Int, height: Int, maxFrames: Int) throws {
        try writePNG(try capture(width: width, height: height, maxFrames: maxFrames), to: url)
    }

    /// Renders until patch generation settles or `maxFrames` frames have
    /// been drawn, and returns the frame (screenshots, Quick Look).
    public func capture(width: Int, height: Int, maxFrames: Int) throws -> CGImage {
        let (pass, rt) = try displayTarget(width: width, height: height)
        var stable = 0
        for _ in 0..<maxFrames {
            let before = cache.entryCount
            guard let cmd = queue.makeCommandBuffer() else { break }
            try encodeHDR(cmd: cmd, destination: pass, format: .bgra8Unorm_srgb, samples: 1,
                          size: CGSize(width: width, height: height), using: try offscreenPipelines(), tonemap: true)
            cmd.commit(); cmd.waitUntilCompleted()
            while !cache.isIdle { usleep(1000) }
            stable = cache.entryCount == before ? stable + 1 : 0
            if stable >= 3 { break }
        }
        return try readImage(rt)
    }

    func displayTarget(width: Int, height: Int) throws -> (MTLRenderPassDescriptor, MTLTexture) {
        try captureTarget(device: device, width: width, height: height)
    }

    /// Average GPU frame time in ms for a converged view (no generation),
    /// including bloom and tone mapping with the current `presentation`.
    public func benchmark(width: Int, height: Int, frames: Int) throws -> Double {
        let (pass, _) = try displayTarget(width: width, height: height)
        var total = 0.0
        for _ in 0..<frames {
            guard let cmd = queue.makeCommandBuffer() else { break }
            try encodeHDR(cmd: cmd, destination: pass, format: .bgra8Unorm_srgb, samples: 1,
                          size: CGSize(width: width, height: height), using: try offscreenPipelines(), tonemap: true)
            cmd.commit(); cmd.waitUntilCompleted()
            total += (cmd.gpuEndTime - cmd.gpuStartTime) * 1000
        }
        return total / Double(frames)
    }

    /// Simulates a camera move in real time: `step` is applied before each
    /// frame and frames are not held back for patch generation, as in the app.
    /// Returns per-frame (fallback patches, summed missing depth levels, screen-weighted stand-ins).
    @_spi(Diagnostics) public func simulateMove(width: Int, height: Int, frames: Int,
                             step: (inout OrbitCamera, Int) -> Void) throws -> [(Int, Int, Double)] {
        let (pass, _) = try displayTarget(width: width, height: height)
        var out: [(Int, Int, Double)] = []
        lastMoveFrameMs = []
        for i in 0..<frames {
            step(&camera, i)
            guard let cmd = queue.makeCommandBuffer() else { break }
            try encodeHDR(cmd: cmd, destination: pass, format: .bgra8Unorm_srgb, samples: 1,
                          size: CGSize(width: width, height: height), using: try offscreenPipelines(), tonemap: true)
            cmd.commit(); cmd.waitUntilCompleted()
            out.append((fallbackCount, fallbackDepthDeficit, fallbackScreenWeight))
            lastMoveFrameMs.append((cmd.gpuEndTime - cmd.gpuStartTime) * 1000)
            // Pace like a 60 Hz display so generation gets real time between frames.
            usleep(16_000)
        }
        return out
    }

    /// Creates pipelines for offscreen use without an MTKView. The scene is
    /// always rendered with `sceneSamples` MSAA into the HDR target (#24);
    /// `sampleCount` is kept for source compatibility.
    /// Offscreen pipelines, created on first use so a capture without
    /// `prepareOffscreen` throws on failure instead of crashing (#133).
    func offscreenPipelines() throws -> Pipelines {
        if let offscreen { return offscreen }
        try prepareOffscreen()
        return offscreen!
    }

    /// Builds the offscreen pipelines now, so the first capture does not pay for them.
    public func prepareOffscreen(sampleCount: Int = 4) throws {
        offscreen = try Pipelines(device: device, library: library, colorFormat: hdrSceneFormat, depthFormat: .depth32Float,
                                  sampleCount: Self.sceneSamples)
    }
}
