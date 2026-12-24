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

/// Draws one live background with Metal. A class because it owns GPU memory that lasts between
/// frames: the sky, land and cloud pictures are redrawn only when something they show has changed.
@MainActor
final class BackgroundRenderer {
    nonisolated static let pixelFormat = MTLPixelFormat.bgra8Unorm
    /// How large cloud pictures are beside the screen. Clouds are soft, and they are most of the GPU's
    /// work, which grows with the square of this. Everything else is drawn at full size.
    nonisolated static let cloudScale = 0.75

    private let engine: BackgroundEngine
    private let plate: PlateTextures?
    private var pictures: Pictures?
    private var schedule = CloudSchedule()
    /// What the cached pictures show. Nil when they must be redrawn.
    private var drawnSky: SkyKey?
    private var drawnLand: SceneValues?

    var device: any MTLDevice { engine.device }
    private var queue: any MTLCommandQueue { engine.queue }
    private var pipelines: BackgroundPipelines { engine.pipelines }

    /// Without a plate, only the sky is drawn.
    init(engine: BackgroundEngine, plate: PlateTextures? = nil) {
        self.engine = engine
        self.plate = plate
    }

    /// Draws one frame. Commits its work without waiting.
    func draw(_ values: SceneValues, clock: SceneClock, style: BackgroundStyle, into target: any MTLTexture,
              present drawable: (any MTLDrawable)? = nil) throws {
        try draw(values, clock: clock, style: style, into: target, present: drawable, isStill: false)
    }

    /// Draws a finished picture for when nothing should move.
    func drawStill(_ values: SceneValues, clock: SceneClock, style: BackgroundStyle, into target: any MTLTexture,
                   present drawable: (any MTLDrawable)? = nil) throws {
        schedule.restart()
        try draw(values, clock: clock, style: style, into: target, present: drawable, isStill: true)
    }

    /// Waits until everything drawn so far is finished.
    func finish() async { await queue.finish() }

    private func draw(_ values: SceneValues, clock: SceneClock, style: BackgroundStyle, into target: any MTLTexture,
                      present drawable: (any MTLDrawable)?, isStill: Bool) throws {
        let pictures = try pictures(width: target.width, height: target.height)
        let plateTextures = plate ?? engine.blankPlate
        var uniforms = SceneUniforms(values, clock: clock, style: style, width: target.width, height: target.height, hasPlate: plate != nil)
        // A still could otherwise freeze in mid-flash.
        if !isStill { uniforms.show(Lightning(time: clock.time, strength: values.weather.storm)) }

        let skyKey = SkyKey(sun: values.sunDirection, night: values.night, fog: values.weather.fog, aspect: uniforms.aspect)
        if skyKey != drawnSky {
            try commit { try render(pipelines.sky, into: pictures.sky, uniforms: uniforms, textures: [], commands: $0) }
            drawnSky = skyKey
            drawnLand = nil
        }
        if values != drawnLand {
            try commit { try render(pipelines.land, into: pictures.land, uniforms: uniforms, textures: [pictures.sky] + plateTextures.all, commands: $0) }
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
            try render(pipelines.scene, into: pictures.scene, uniforms: uniforms,
                       textures: [pictures.sky, pictures.clouds[clouds.from], pictures.clouds[clouds.to], pictures.land, engine.noise], commands: commands)
            guard let blit = commands.makeBlitCommandEncoder() else { throw BackgroundError.unavailable("blit encoder") }
            blit.generateMipmaps(for: pictures.scene)
            blit.endEncoding()
            if values.glass > 0 {
                try render(pipelines.mist, into: pictures.mist, uniforms: uniforms, textures: [pictures.scene], commands: commands)
            }
            try render(pipelines.finish, into: target, uniforms: uniforms, textures: [pictures.scene, pictures.mist], commands: commands)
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
        let encoder = try encoder(into: picture, keepingContents: true, uniforms: uniforms, textures: [engine.noise, pictures.sky], commands: commands)
        // A pass draws every eighth 16-pixel tile of each row.
        let tiles = (picture.width + 127) / 128 * ((picture.height + 15) / 16)
        for pass in frame.passes {
            // The first round replaces. Blending would keep any NaN already there, even at full weight,
            // and on a device new textures hold whatever the memory held before.
            encoder.setRenderPipelineState(pass.weight < 1 ? pipelines.cloud : pipelines.firstCloud)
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
        schedule.restart()
        return made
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
    let sky: any MTLTexture
    let clouds: [any MTLTexture]
    let land: any MTLTexture
    let scene: any MTLTexture
    /// The scene as seen through misted glass.
    let mist: any MTLTexture

    init(width: Int, height: Int, device: any MTLDevice) throws {
        sky = try device.texture(.rgba16Float, width: 96, height: 192, usage: [.renderTarget, .shaderRead])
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
