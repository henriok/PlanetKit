import Metal

/// Errors from PlanetKit's renderers. Every Metal object a renderer needs is
/// created through the helpers below, so a failed allocation or a missing
/// shader function surfaces here instead of crashing the host (#133).
public enum RenderError: Error, Equatable, CustomStringConvertible {
    /// The shader sources are missing from the package bundle.
    case missingShaders
    /// No Metal device, or the device could not produce a texture, command
    /// buffer or image for an offscreen capture.
    case noDevice
    /// Metal could not allocate a resource (buffer, command queue, depth state);
    /// `what` names it. Usually memory pressure or a lost device.
    case allocationFailed(_ what: String)
    /// A shader function is missing from a compiled library (a build or
    /// packaging error).
    case missingFunction(_ name: String)
    /// Shaders in `folder` failed to compile; `message` is the compiler output.
    case shaderCompilation(folder: String, message: String)

    public var description: String {
        switch self {
        case .missingShaders: "PlanetKit shader sources are missing from the bundle"
        case .noDevice: "Metal device unavailable or could not create the render target"
        case .allocationFailed(let what): "Metal could not allocate \(what)"
        case .missingFunction(let name): "Shader function \(name) is missing"
        case .shaderCompilation(let folder, let message): "Shaders in \(folder) failed to compile: \(message)"
        }
    }
}

extension MTLDevice {
    func makeQueue() throws -> MTLCommandQueue {
        guard let q = makeCommandQueue() else { throw RenderError.allocationFailed("command queue") }
        return q
    }

    func makeBuffer(length: Int, options: MTLResourceOptions = [], label: String) throws -> MTLBuffer {
        guard let b = makeBuffer(length: max(length, 1), options: options) else {
            throw RenderError.allocationFailed("\(label) (\(length) bytes)")
        }
        b.label = label
        return b
    }

    func makeBuffer<T>(array: [T], options: MTLResourceOptions = [], label: String) throws -> MTLBuffer {
        let length = array.count * MemoryLayout<T>.stride
        guard let b = array.withUnsafeBytes({ raw in
            raw.baseAddress.flatMap { makeBuffer(bytes: $0, length: length, options: options) }
        }) else { throw RenderError.allocationFailed("\(label) (\(length) bytes)") }
        b.label = label
        return b
    }

    func makeDepthState(_ d: MTLDepthStencilDescriptor) throws -> MTLDepthStencilState {
        guard let s = makeDepthStencilState(descriptor: d) else { throw RenderError.allocationFailed("depth state") }
        return s
    }

    func makeComputePipeline(_ library: MTLLibrary, _ name: String) throws -> MTLComputePipelineState {
        try makeComputePipelineState(function: library.function(name))
    }
}

extension MTLLibrary {
    func function(_ name: String) throws -> MTLFunction {
        guard let f = makeFunction(name: name) else { throw RenderError.missingFunction(name) }
        return f
    }
}
