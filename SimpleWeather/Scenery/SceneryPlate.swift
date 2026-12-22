import CoreGraphics
import Foundation
import ImageIO
import WeatherCore

enum SceneryError: Error, Equatable {
    /// The app bundle has no such file.
    case missing(String)
    /// The file is damaged, or doesn't hold what its name says.
    case unreadable(String)
}

/// Decodes scenery one image at a time, on a queue of its own. ImageIO's AVIF decoder blocks its thread
/// until other work finishes; on Swift's shared threads, a few loads at once used them all up and hung.
@globalActor
actor SceneryActor {
    static let shared = SceneryActor()

    private let queue = DispatchSerialQueue(label: "scenery", qos: .userInitiated)

    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }
}

/// One kind of scenery as layers, not a finished picture: the land shader relights them for the
/// current sun and weather. Each texture is RGBA, 8 bits a channel, top row first. The files come from
/// `prototypes/weather-backgrounds/tools/export_app_images.mjs`.
struct SceneryPlate: Equatable, Sendable {
    static let width = 2400
    static let height = 896

    /// Color, and coverage in alpha.
    let colour: [UInt8]
    /// Surface direction, and window glow in alpha.
    let normal: [UInt8]
    /// Distance, gloss and sky light.
    let depth: [UInt8]
    /// Sunlight from the left, from three heights.
    let left: [UInt8]
    /// Sunlight from the right, from three heights.
    let right: [UInt8]

    @SceneryActor
    static func load(_ biome: Biome, from bundle: Bundle = .main) async throws -> SceneryPlate {
        /// Puts one grey layer in each channel of a texture. A channel without a layer stays 0.
        func gather(_ names: String?...) throws -> [UInt8] {
            var texture = [UInt8](repeating: 0, count: width * height * 4)
            for (channel, name) in names.enumerated() {
                guard let name else { continue }
                let layer = try SceneryImage(file: "\(biome)-\(name).avif", in: bundle).rgba(width: width, height: height)
                for pixel in stride(from: 0, to: texture.count, by: 4) { texture[pixel + channel] = layer[pixel] }
            }
            return texture
        }
        // Only the city has windows.
        let isCity = biome == .city
        return try SceneryPlate(
            colour: gather("colour-r", "colour-g", "colour-b", "cover"),
            normal: gather("normal-r", "normal-g", "normal-b", isCity ? "glow" : nil),
            depth: gather("depth", isCity ? "gloss" : nil, "sky"),
            left: gather("sun0", "sun1", "sun2"),
            right: gather("sun3", "sun4", "sun5")
        )
    }
}

extension BiomeGrid {
    /// Decodes the shipped world map. Each code n is stored as the grey n * 17.
    @SceneryActor
    static func load(from bundle: Bundle = .main) async throws -> BiomeGrid {
        let image = try SceneryImage(file: "biome-map.png", in: bundle)
        let greys = try image.grey(width: columns, height: rows)
        guard greys.allSatisfy({ $0.isMultiple(of: 17) }), let grid = BiomeGrid(cells: greys.map { $0 / 17 })
        else { throw SceneryError.unreadable(image.file) }
        return grid
    }
}

/// An image file whose pixels are data. It is always drawn in its own color space, so no color
/// conversion changes the stored values.
private struct SceneryImage {
    let file: String
    private let image: CGImage
    private let space: CGColorSpace

    init(file: String, in bundle: Bundle) throws {
        guard let url = bundle.url(forResource: file, withExtension: nil) else { throw SceneryError.missing(file) }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil), let space = image.colorSpace
        else { throw SceneryError.unreadable(file) }
        self.file = file
        self.image = image
        self.space = space
    }

    func rgba(width: Int, height: Int) throws -> [UInt8] {
        let pixels = try draw(width: width, height: height, model: .rgb, alpha: .premultipliedLast, blank: 0)
        // Drawing makes alpha opaque. ImageIO reports a cut-off file as complete but draws nothing.
        guard pixels.last == 255 else { throw SceneryError.unreadable(file) }
        return pixels
    }

    /// Pixels that weren't drawn stay 255.
    func grey(width: Int, height: Int) throws -> [UInt8] {
        try draw(width: width, height: height, model: .monochrome, alpha: .none, blank: 255)
    }

    private func draw(width: Int, height: Int, model: CGColorSpaceModel, alpha: CGImageAlphaInfo, blank: UInt8) throws -> [UInt8] {
        guard image.width == width, image.height == height, space.model == model else { throw SceneryError.unreadable(file) }
        let channels = model == .rgb ? 4 : 1
        var pixels = [UInt8](repeating: blank, count: width * height * channels)
        let isDrawn = pixels.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * channels, space: space, bitmapInfo: alpha.rawValue)
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard isDrawn else { throw SceneryError.unreadable(file) }
        return pixels
    }
}
