import Metal

/// The slow-to-make parts of drawing that never change, shared by every background.
@MainActor
struct BackgroundEngine {
    let device: any MTLDevice
    let queue: any MTLCommandQueue
    let pipelines: BackgroundPipelines
    let noise: any MTLTexture
    /// Stands in for missing scenery. The shader never shows it.
    let blankPlate: PlateTextures

    static func load() async throws -> BackgroundEngine {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue()
        else { throw BackgroundError.unavailable("Metal device") }
        let pipelines = try await BackgroundPipelines.load(device: device)
        let noise = try await makeNoise(device: device, queue: queue, pipeline: pipelines.noise)
        let blank = try device.texture(.rgba8Unorm, width: 1, height: 1, usage: .shaderRead)
        return BackgroundEngine(device: device, queue: queue, pipelines: pipelines, noise: noise,
                                blankPlate: PlateTextures(all: Array(repeating: blank, count: 5)))
    }

    private static func makeNoise(device: any MTLDevice, queue: any MTLCommandQueue,
                                  pipeline: any MTLComputePipelineState) async throws -> any MTLTexture {
        let size = 128
        let descriptor = MTLTextureDescriptor()
        descriptor.textureType = .type3D
        descriptor.pixelFormat = .rgba8Unorm
        (descriptor.width, descriptor.height, descriptor.depth) = (size, size, size)
        descriptor.usage = [.shaderRead, .shaderWrite]
        descriptor.storageMode = .private
        guard let noise = device.makeTexture(descriptor: descriptor), let commands = queue.makeCommandBuffer(),
              let encoder = commands.makeComputeCommandEncoder() else { throw BackgroundError.unavailable("noise") }
        encoder.setComputePipelineState(pipeline)
        encoder.setTexture(noise, index: 0)
        // Counted in whole groups: the simulator can't dispatch single threads.
        encoder.dispatchThreadgroups(MTLSize(width: size / 8, height: size / 8, depth: size / 4),
                                     threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 4))
        encoder.endEncoding()
        commands.commit()
        await queue.finish()
        try commands.checkCompleted()
        return noise
    }
}

/// The compiled shaders.
struct BackgroundPipelines: Sendable {
    let noise: any MTLComputePipelineState
    let sky, land, scene, mist, finish, firstCloud, cloud: any MTLRenderPipelineState

    /// Compiles away from the main thread, which would drop frames.
    @concurrent
    static func load(device: any MTLDevice) async throws -> BackgroundPipelines { try BackgroundPipelines(device: device) }

    private init(device: any MTLDevice) throws {
        guard let library = device.makeDefaultLibrary() else { throw BackgroundError.unavailable("shaders") }

        func function(_ name: String) throws -> any MTLFunction {
            guard let function = library.makeFunction(name: name) else { throw BackgroundError.unavailable(name) }
            return function
        }
        func pipeline(_ fragment: String, _ format: MTLPixelFormat, vertex: String = "fullScreen",
                      isBlended: Bool = false) throws -> any MTLRenderPipelineState {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = try function(vertex)
            descriptor.fragmentFunction = try function(fragment)
            let color = descriptor.colorAttachments[0]
            color?.pixelFormat = format
            // The blend color is how much of the new drawing to mix in.
            color?.isBlendingEnabled = isBlended
            color?.sourceRGBBlendFactor = .blendAlpha
            color?.sourceAlphaBlendFactor = .blendAlpha
            color?.destinationRGBBlendFactor = .oneMinusBlendAlpha
            color?.destinationAlphaBlendFactor = .oneMinusBlendAlpha
            return try device.makeRenderPipelineState(descriptor: descriptor)
        }
        noise = try device.makeComputePipelineState(function: function("makeNoise"))
        sky = try pipeline("drawSky", .rgba16Float)
        land = try pipeline("drawLand", .rgba16Float)
        scene = try pipeline("drawScene", .rgba16Float)
        mist = try pipeline("drawMist", .rgba16Float)
        finish = try pipeline("finish", BackgroundRenderer.pixelFormat)
        firstCloud = try pipeline("drawClouds", .rgba16Float, vertex: "cloudTiles")
        cloud = try pipeline("drawClouds", .rgba16Float, vertex: "cloudTiles", isBlended: true)
    }
}

/// One kind of scenery in GPU memory: about 69 MB for mountains and 29 MB for the others, or twice that on older devices.
@MainActor
struct PlateTextures {
    /// In the order the land shader takes them.
    let all: [any MTLTexture]

    static func load(_ plate: SceneryPlate, engine: BackgroundEngine) async throws -> PlateTextures {
        try await PlateTextures(all: upload(plate, device: engine.device, queue: engine.queue))
    }

    /// Copies the pixels away from the main thread, which would drop frames.
    @concurrent
    private nonisolated static func upload(_ plate: SceneryPlate, device: any MTLDevice,
                                           queue: any MTLCommandQueue) async throws -> sending [any MTLTexture] {
        let (width, height) = (plate.size.width, plate.size.height)
        // The GPU packs textures to half their size, with errors too small to see. Older devices can't.
        let compression = device.supportsFamily(.apple8) ? MTLTextureCompressionType.lossy : .lossless
        // Made before the encoder, which must not be dropped half way.
        let copies = try [plate.colour, plate.normal, plate.depth, plate.left, plate.right].map { pixels in
            let texture = try device.texture(.rgba8Unorm, width: width, height: height, usage: .shaderRead,
                                             isMipmapped: true, compression: compression)
            guard let buffer = device.makeBuffer(bytes: pixels, length: pixels.count) else { throw BackgroundError.unavailable("buffer") }
            return (buffer, texture)
        }
        guard let commands = queue.makeCommandBuffer(), let blit = commands.makeBlitCommandEncoder()
        else { throw BackgroundError.unavailable("blit encoder") }
        for (buffer, texture) in copies {
            blit.copy(from: buffer, sourceOffset: 0, sourceBytesPerRow: width * 4, sourceBytesPerImage: buffer.length,
                      sourceSize: MTLSize(width: width, height: height, depth: 1),
                      to: texture, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin())
            blit.generateMipmaps(for: texture)
        }
        blit.endEncoding()
        commands.commit()
        await queue.finish()
        try commands.checkCompleted()
        return copies.map(\.1)
    }
}

extension MTLCommandQueue {
    /// Waits until everything committed so far is finished.
    func finish() async {
        guard let commands = makeCommandBuffer() else { return }
        commands.commit()
        await commands.completed()
    }
}

extension MTLCommandBuffer {
    /// Throws if the GPU refused the work, as it does once the app is in the background: a half-made
    /// texture must not be kept.
    fileprivate func checkCompleted() throws {
        guard status == .completed else { throw error ?? BackgroundError.unavailable("GPU") }
    }
}

extension MTLDevice {
    func texture(_ format: MTLPixelFormat, width: Int, height: Int, usage: MTLTextureUsage, isMipmapped: Bool = false,
                 compression: MTLTextureCompressionType = .lossless) throws -> any MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: isMipmapped)
        descriptor.usage = usage
        descriptor.storageMode = .private
        descriptor.compressionType = compression
        guard let texture = makeTexture(descriptor: descriptor) else { throw BackgroundError.unavailable("texture") }
        return texture
    }
}
