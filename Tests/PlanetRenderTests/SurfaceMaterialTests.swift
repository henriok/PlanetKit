import Metal
import Testing
@testable import PlanetRender

@Suite @MainActor struct SurfaceMaterialTests {
    @Test func climateMixtureIsContinuousAndBounded() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let library = try ShaderLibrary.make(device: device)
        let fn = try #require(library.makeFunction(name: "surfaceMaterialProbe"))
        let pipeline = try device.makeComputePipelineState(function: fn)
        let output = try #require(device.makeBuffer(length: 771 * 16, options: .storageModeShared))
        let queue = try #require(device.makeCommandQueue())
        let command = try #require(queue.makeCommandBuffer())
        let encoder = try #require(command.makeComputeCommandEncoder())
        encoder.setComputePipelineState(pipeline)
        encoder.setBuffer(output, offset: 0, index: 0)
        encoder.dispatchThreads(MTLSize(width: 257, height: 1, depth: 1),
                                threadsPerThreadgroup: MTLSize(width: 32, height: 1, depth: 1))
        encoder.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        #expect(command.error == nil)
        let values = output.contents().assumingMemoryBound(to: SIMD4<Float>.self)
        for sweep in 0..<3 {
            for i in 0..<257 {
                let value = values[sweep * 257 + i]
                for component in 0..<4 {
                    #expect(value[component].isFinite && value[component] >= 0 && value[component] <= 1)
                    if i > 0 {
                        let previous = values[sweep * 257 + i - 1]
                        #expect(abs(value[component] - previous[component]) < 0.035,
                                "Material discontinuity in sweep \(sweep), sample \(i)")
                    }
                }
            }
        }
        #expect(values[256].w > 0.9, "Wet temperate land supports canopy")
        #expect(values[514 + 256].w == 0, "Airless dry terrain has no vegetation or snow")
    }
}
