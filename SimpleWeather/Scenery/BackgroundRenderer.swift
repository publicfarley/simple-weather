import Metal
import WeatherCore

/// How the background is presented, apart from the weather itself.
struct BackgroundStyle: Equatable {
    /// How far the scenery recedes behind the cards.
    static let calm = 0.30

    var isDark: Bool
}

enum BackgroundError: Error {
    case unavailable(String)
}

/// Draws the live background with Metal. A class because it owns GPU memory that lasts between
/// frames: the sky, land and cloud pictures are redrawn only when something they show has changed.
@MainActor
final class BackgroundRenderer {
    static let pixelFormat = MTLPixelFormat.bgra8Unorm
    /// How large cloud pictures are beside the screen. Clouds are soft, and they are most of the GPU's
    /// work, which grows with the square of this. Everything else is drawn at full size.
    nonisolated static let cloudScale = 0.5

    let device: any MTLDevice
    private let queue: any MTLCommandQueue
    private let skyPipeline: any MTLRenderPipelineState
    private let landPipeline: any MTLRenderPipelineState
    private let scenePipeline: any MTLRenderPipelineState
    private let mistPipeline: any MTLRenderPipelineState
    private let finishPipeline: any MTLRenderPipelineState
    private let firstCloudPipeline: any MTLRenderPipelineState
    private let cloudPipeline: any MTLRenderPipelineState
    private let noise: any MTLTexture
    private let sky: any MTLTexture
    private let blankPlate: PlateTextures

    private var plate: PlateTextures?
    private var pictures: Pictures?
    private var schedule = CloudSchedule()
    /// What the cached pictures show. Nil when they must be redrawn.
    private var drawnSky: SkyKey?
    private var drawnLand: SceneValues?

    init(device: (any MTLDevice)? = MTLCreateSystemDefaultDevice(), library: (any MTLLibrary)? = nil) throws {
        guard let device, let queue = device.makeCommandQueue() else { throw BackgroundError.unavailable("Metal device") }
        guard let library = library ?? device.makeDefaultLibrary() else { throw BackgroundError.unavailable("shaders") }
        self.device = device
        self.queue = queue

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
        skyPipeline = try pipeline("drawSky", .rgba16Float)
        landPipeline = try pipeline("drawLand", .rgba16Float)
        scenePipeline = try pipeline("drawScene", .rgba16Float)
        mistPipeline = try pipeline("drawMist", .rgba16Float)
        finishPipeline = try pipeline("finish", Self.pixelFormat)
        firstCloudPipeline = try pipeline("drawClouds", .rgba16Float, vertex: "cloudTiles")
        cloudPipeline = try pipeline("drawClouds", .rgba16Float, vertex: "cloudTiles", isBlended: true)
        sky = try device.texture(.rgba16Float, width: 96, height: 192, usage: [.renderTarget, .shaderRead])
        blankPlate = try PlateTextures(blankOn: device)
        noise = try Self.makeNoise(device: device, queue: queue, pipeline: device.makeComputePipelineState(function: function("makeNoise")))
    }

    /// Uploads scenery, or removes it. The land is redrawn in the next frame.
    func setPlate(_ plate: SceneryPlate?) throws {
        self.plate = try plate.map { try PlateTextures($0, device: device, queue: queue) }
        drawnLand = nil
    }

    /// Starts the clouds again. Call when the weather changes; the drifting light of an ordinary day
    /// reaches the clouds with the next picture.
    func restartClouds() { schedule.restart() }

    /// Draws one frame. Commits its work without waiting.
    func draw(_ values: SceneValues, clock: SceneClock, style: BackgroundStyle, into target: any MTLTexture,
              present drawable: (any MTLDrawable)? = nil) throws {
        try draw(values, clock: clock, style: style, into: target, present: drawable, isStill: false)
    }

    /// Draws a finished picture for when nothing should move.
    func drawStill(_ values: SceneValues, clock: SceneClock, style: BackgroundStyle, into target: any MTLTexture,
                   present drawable: (any MTLDrawable)? = nil) throws {
        restartClouds()
        try draw(values, clock: clock, style: style, into: target, present: drawable, isStill: true)
    }

    /// Waits until everything drawn so far is finished.
    func finish() async {
        guard let commands = queue.makeCommandBuffer() else { return }
        commands.commit()
        await commands.completed()
    }

    private func draw(_ values: SceneValues, clock: SceneClock, style: BackgroundStyle, into target: any MTLTexture,
                      present drawable: (any MTLDrawable)?, isStill: Bool) throws {
        let pictures = try pictures(width: target.width, height: target.height)
        let plateTextures = plate ?? blankPlate
        var uniforms = SceneUniforms(values, clock: clock, style: style, width: target.width, height: target.height, hasPlate: plate != nil)
        // A still could otherwise freeze in mid-flash.
        if !isStill { uniforms.show(Lightning(time: clock.time, strength: values.weather.storm)) }

        let skyKey = SkyKey(sun: values.sunDirection, night: values.night, fog: values.weather.fog, aspect: uniforms.aspect)
        if skyKey != drawnSky {
            try commit { try render(skyPipeline, into: sky, uniforms: uniforms, textures: [], commands: $0) }
            drawnSky = skyKey
            drawnLand = nil
        }
        if values != drawnLand {
            try commit { try render(landPipeline, into: pictures.land, uniforms: uniforms, textures: [sky] + plateTextures.all, commands: $0) }
            drawnLand = values
        }

        // A still needs many cloud passes. Each frame's worth is its own piece of work, so the GPU
        // can still draw the rest of the interface in between.
        var clouds = schedule.frame(drift: clock.drift, windSpeed: values.weather.windSpeed)
        for index in 0 ..< (isStill ? CloudSchedule.firstPictureFrames : 1) {
            if index > 0 { clouds = schedule.frame(drift: clock.drift, windSpeed: values.weather.windSpeed) }
            let frame = clouds
            try commit { try drawClouds(frame, pictures: pictures, uniforms: uniforms, commands: $0) }
        }

        uniforms.show(clouds)
        try commit { commands in
            try render(scenePipeline, into: pictures.scene, uniforms: uniforms,
                       textures: [sky, pictures.clouds[clouds.from], pictures.clouds[clouds.to], pictures.land, noise], commands: commands)
            guard let blit = commands.makeBlitCommandEncoder() else { throw BackgroundError.unavailable("blit encoder") }
            blit.generateMipmaps(for: pictures.scene)
            blit.endEncoding()
            if values.glass > 0 {
                try render(mistPipeline, into: pictures.mist, uniforms: uniforms, textures: [pictures.scene], commands: commands)
            }
            try render(finishPipeline, into: target, uniforms: uniforms, textures: [pictures.scene, pictures.mist], commands: commands)
            if let drawable { commands.present(drawable) }
        }
    }

    private func commit(_ encode: (any MTLCommandBuffer) throws -> Void) throws {
        guard let commands = queue.makeCommandBuffer() else { throw BackgroundError.unavailable("command buffer") }
        try encode(commands)
        commands.commit()
    }

    private func encoder(into target: any MTLTexture, keepingContents: Bool = false, uniforms: SceneUniforms,
                         textures: [any MTLTexture], commands: any MTLCommandBuffer) throws -> any MTLRenderCommandEncoder {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = keepingContents ? .load : .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { throw BackgroundError.unavailable("render encoder") }
        var uniforms = uniforms
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<SceneUniforms>.stride, index: 0)
        for (index, texture) in textures.enumerated() { encoder.setFragmentTexture(texture, index: index) }
        return encoder
    }

    private func render(_ pipeline: any MTLRenderPipelineState, into target: any MTLTexture, uniforms: SceneUniforms,
                        textures: [any MTLTexture], commands: any MTLCommandBuffer) throws {
        let encoder = try encoder(into: target, uniforms: uniforms, textures: textures, commands: commands)
        encoder.setRenderPipelineState(pipeline)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }

    private func drawClouds(_ frame: CloudSchedule.Frame, pictures: Pictures, uniforms: SceneUniforms, commands: any MTLCommandBuffer) throws {
        let picture = pictures.clouds[frame.target]
        let encoder = try encoder(into: picture, keepingContents: true, uniforms: uniforms, textures: [noise, sky], commands: commands)
        // A pass draws every eighth 16-pixel tile of each row.
        let tiles = (picture.width + 127) / 128 * ((picture.height + 15) / 16)
        for pass in frame.passes {
            // The first round replaces. Blending would keep any NaN already there, even at full weight,
            // and on a device new textures hold whatever the memory held before.
            encoder.setRenderPipelineState(pass.weight < 1 ? cloudPipeline : firstCloudPipeline)
            var cloud = CloudUniforms(drift: SIMD2(frame.targetDrift), size: SIMD2(Float(picture.width), Float(picture.height)),
                                      tile: UInt32(pass.tile), round: UInt32(pass.round))
            encoder.setVertexBytes(&cloud, length: MemoryLayout<CloudUniforms>.stride, index: 0)
            encoder.setFragmentBytes(&cloud, length: MemoryLayout<CloudUniforms>.stride, index: 1)
            encoder.setBlendColor(red: 0, green: 0, blue: 0, alpha: Float(pass.weight))
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: tiles)
        }
        encoder.endEncoding()
    }

    /// The screen-sized pictures, made again when the size changes.
    private func pictures(width: Int, height: Int) throws -> Pictures {
        if let pictures, pictures.scene.width == width, pictures.scene.height == height { return pictures }
        pictures = nil      // frees the old ones first
        let made = try Pictures(width: width, height: height, device: device)
        pictures = made
        drawnSky = nil
        drawnLand = nil
        restartClouds()
        return made
    }

    private static func makeNoise(device: any MTLDevice, queue: any MTLCommandQueue, pipeline: any MTLComputePipelineState) throws -> any MTLTexture {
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
        encoder.dispatchThreads(MTLSize(width: size, height: size, depth: size), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 4))
        encoder.endEncoding()
        commands.commit()
        return noise
    }
}

// MARK: - Textures

private struct SkyKey: Equatable {
    let sun: SIMD3<Double>
    let night: Double
    let fog: Double
    let aspect: Float
}

private struct Pictures {
    let clouds: [any MTLTexture]
    let land: any MTLTexture
    let scene: any MTLTexture
    /// The scene as seen through misted glass.
    let mist: any MTLTexture

    init(width: Int, height: Int, device: any MTLDevice) throws {
        // A little wider than the screen, so a finished picture can slide.
        let scale = 1.1 * BackgroundRenderer.cloudScale
        let cloudWidth = Int((Double(width) * scale).rounded()), cloudHeight = Int((Double(height) * scale).rounded())
        clouds = try (0 ..< CloudSchedule.textureCount).map { _ in
            try device.texture(.rgba16Float, width: cloudWidth, height: cloudHeight, usage: [.renderTarget, .shaderRead])
        }
        land = try device.texture(.rgba16Float, width: width, height: height, usage: [.renderTarget, .shaderRead])
        scene = try device.texture(.rgba16Float, width: width, height: height, usage: [.renderTarget, .shaderRead], isMipmapped: true)
        mist = try device.texture(.rgba16Float, width: max(1, width / 4), height: max(1, height / 4), usage: [.renderTarget, .shaderRead])
    }
}

private struct PlateTextures {
    /// In the order the land shader takes them.
    let all: [any MTLTexture]

    init(_ plate: SceneryPlate, device: any MTLDevice, queue: any MTLCommandQueue) throws {
        let width = SceneryPlate.width, height = SceneryPlate.height
        all = try [plate.colour, plate.normal, plate.depth, plate.left, plate.right].map { pixels in
            let texture = try device.texture(.rgba8Unorm, width: width, height: height, usage: .shaderRead, isMipmapped: true, storage: .shared)
            pixels.withUnsafeBytes { bytes in
                if let start = bytes.baseAddress {
                    texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: start, bytesPerRow: width * 4)
                }
            }
            return texture
        }
        guard let commands = queue.makeCommandBuffer(), let blit = commands.makeBlitCommandEncoder()
        else { throw BackgroundError.unavailable("blit encoder") }
        for texture in all { blit.generateMipmaps(for: texture) }
        blit.endEncoding()
        commands.commit()
    }

    /// Stands in until scenery has loaded. The shader never shows it.
    init(blankOn device: any MTLDevice) throws {
        let blank = try device.texture(.rgba8Unorm, width: 1, height: 1, usage: .shaderRead)
        all = Array(repeating: blank, count: 5)
    }
}

extension MTLDevice {
    fileprivate func texture(_ format: MTLPixelFormat, width: Int, height: Int, usage: MTLTextureUsage, isMipmapped: Bool = false,
                             storage: MTLStorageMode = .private) throws -> any MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: isMipmapped)
        descriptor.usage = usage
        descriptor.storageMode = storage
        guard let texture = makeTexture(descriptor: descriptor) else { throw BackgroundError.unavailable("texture") }
        return texture
    }
}

// MARK: - Uniforms

/// Must match `Scene` in Background.metal, field for field.
private struct SceneUniforms {
    let sunDirection, moonDirection, lightDirection, lightColor, plateWeights: SIMD3<Float>
    var slideFrom = SIMD2<Float>.zero, slideTo = SIMD2<Float>.zero
    let drift, size: SIMD2<Float>
    var flashPosition = SIMD2<Float>.zero
    var cloudMix: Float = 0, flash: Float = 0
    let night, exposure, aspect, plateSide, hasPlate, cover, dark, fog, rain, snow, windSpeed, glass, time, calm, dimming, water: Float

    init(_ values: SceneValues, clock: SceneClock, style: BackgroundStyle, width: Int, height: Int, hasPlate: Bool) {
        sunDirection = SIMD3(values.sunDirection)
        moonDirection = SIMD3(values.moonDirection)
        lightDirection = SIMD3(values.lightDirection)
        lightColor = SIMD3(values.lightColor)
        plateWeights = SIMD3(values.plateWeights)
        drift = SIMD2(clock.drift)
        size = SIMD2(Float(width), Float(height))
        night = Float(values.night)
        exposure = Float(values.exposure)
        aspect = Float(width) / Float(height)
        plateSide = values.plateSide == .left ? 0 : 1
        self.hasPlate = hasPlate ? 1 : 0
        cover = Float(values.weather.cloudCover)
        dark = Float(values.weather.darkness)
        fog = Float(values.weather.fog)
        rain = Float(values.weather.rain)
        snow = Float(values.weather.snow)
        windSpeed = Float(values.weather.windSpeed)
        glass = Float(values.glass)
        time = Float(clock.time)
        calm = Float(BackgroundStyle.calm)
        dimming = style.isDark ? 0.72 : 1
        water = switch values.biome {
        case .coast: 1
        case .city: 2
        case .mountains, .desert, .prairie: 0
        }
    }

    mutating func show(_ lightning: Lightning) {
        flash = Float(lightning.brightness)
        flashPosition = SIMD2(lightning.position)
    }

    mutating func show(_ clouds: CloudSchedule.Frame) {
        cloudMix = Float(clouds.mix)
        slideFrom = SIMD2(clouds.slideFrom)
        slideTo = SIMD2(clouds.slideTo)
    }
}

/// Must match `CloudPass` in Background.metal.
private struct CloudUniforms {
    let drift, size: SIMD2<Float>
    let tile, round: UInt32
}
