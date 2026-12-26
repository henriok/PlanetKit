import Foundation
import Metal
@_spi(Diagnostics) @testable import PlanetRender
import PlanetCore
import Testing

/// Failures surface as `RenderError` instead of crashing the host (#133).
@MainActor struct RenderErrorTests {
    @Test func missingShaderFunctionThrows() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let library = try ShaderLibrary.make(device: device)
        #expect(throws: RenderError.missingFunction("noSuchKernel")) {
            _ = try library.function("noSuchKernel")
        }
    }

    @Test func missingShaderFolderThrows() {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        #expect(throws: RenderError.missingShaders) {
            _ = try ShaderLibrary.make(device: device, folder: "NoSuchShaders")
        }
    }

    @Test func impossibleAllocationThrows() {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        // Larger than any device's maximum buffer length.
        let length = device.maxBufferLength + 1
        #expect(throws: RenderError.allocationFailed("test (\(length) bytes)")) {
            _ = try device.makeBuffer(length: length, label: "test")
        }
    }

    @Test func errorsDescribeThemselves() {
        #expect(RenderError.allocationFailed("plates").description == "Metal could not allocate plates")
        #expect(RenderError.missingFunction("cbFragment").description.contains("cbFragment"))
    }

    /// A capture without `prepareOffscreen()` used to crash on a nil pipeline.
    @Test func captureWithoutPrepareWorks() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let r = try PlanetRenderer(device: device, spec: .preset(FABCode("DAA")!, seed: 1), globalFieldResolution: 32)
        let image = try r.captureImage(width: 32, height: 32, sampleCount: 1, maxFrames: 2)
        #expect(image.width == 32)
    }
}
