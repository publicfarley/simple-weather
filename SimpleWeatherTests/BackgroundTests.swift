import CoreGraphics
import Foundation
import ImageIO
import Metal
@testable import SimpleWeather
import SwiftUI
import Testing
import WeatherCore

private final class BundleToken {}

/// Average colors of an image in a coarse grid, top row first.
struct ColorGrid: Equatable {
    /// How far any one channel (0...255) may be from the reference's.
    static let tolerance = 5.0

    let columns: Int
    let rows: Int
    /// RGB, row by row.
    var values: [Double]

    /// Mountain references are this renderer's own approved stills, averaged by the initializer below.
    /// The others are prototype stills shrunk to one pixel a cell. To capture one again, restore the
    /// prototype (see docs/decisions.md), open
    /// `index.html#still=1&bare=1&cards=0&wide=1&place=banff&hour=15&condition=partly` at 402 x 874 points
    /// and 2x, save the canvas, and scale it to 8 x 16 by area averaging. Rain and snow
    /// need 67 x 92, or their drops and flakes average away.
    init(reference name: String) throws {
        let url = try #require(Bundle(for: BundleToken.self).url(forResource: "reference-\(name)", withExtension: "png"))
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let space = try #require(image.colorSpace)
        try pixels.withUnsafeMutableBytes { bytes in
            let context = try #require(CGContext(data: bytes.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                                 bytesPerRow: image.width * 4, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        (columns, rows) = (image.width, image.height)
        values = pixels.enumerated().filter { $0.offset % 4 != 3 }.map { Double($0.element) }
    }

    init(_ picture: Picture, columns: Int, rows: Int) {
        var sums = [Double](repeating: 0, count: columns * rows * 3), counts = [Double](repeating: 0, count: columns * rows)
        // Every other pixel is plenty for the average of a large cell.
        let step = picture.width / columns < 50 ? 1 : 2
        for row in stride(from: 0, to: picture.height, by: step) {
            for column in stride(from: 0, to: picture.width, by: step) {
                let cell = row * rows / picture.height * columns + column * columns / picture.width
                let start = (row * picture.width + column) * 4
                for channel in 0 ..< 3 { sums[cell * 3 + channel] += Double(picture.bgra[start + 2 - channel]) }
                counts[cell] += 1
            }
        }
        (self.columns, self.rows) = (columns, rows)
        values = sums.enumerated().map { $0.element / counts[$0.offset / 3] }
    }

    func largestDifference(from other: ColorGrid) -> Double { zip(values, other.values).map { abs($0 - $1) }.max() ?? .infinity }

    /// The same grid with each cell taken from another place, or its channels reordered.
    func rearranged(_ source: (_ column: Int, _ row: Int, _ channel: Int) -> (Int, Int, Int)) -> ColorGrid {
        var copy = self
        for row in 0 ..< rows {
            for column in 0 ..< columns {
                for channel in 0 ..< 3 {
                    let (from, fromRow, fromChannel) = source(column, row, channel)
                    copy.values[(row * columns + column) * 3 + channel] = values[(fromRow * columns + from) * 3 + fromChannel]
                }
            }
        }
        return copy
    }
}

struct Picture: Equatable {
    let width: Int
    let height: Int
    let bgra: [UInt8]
}

struct StillCase: Sendable, CustomTestStringConvertible {
    let name: String
    let biome: Biome
    let latitude: Double
    var hour = 15.0
    var weather = SceneWeather.partlyCloudy
    var isDark = true
    var width = 804
    var height = 1748
    var testDescription: String { name }

    var values: SceneValues { SceneValues(weather: weather, latitude: latitude, time: SolarTime(dayOfYear: 172, hour: hour), biome: biome) }

    static let mountains = StillCase(name: "mountains", biome: .mountains, latitude: 51.18)
    static let prairie = StillCase(name: "prairie", biome: .prairie, latitude: 52.13, hour: 23)
    static let all: [StillCase] = [
        mountains, prairie,
        StillCase(name: "light", biome: .mountains, latitude: 51.18, isDark: false),
        StillCase(name: "wide", biome: .mountains, latitude: 51.18, width: 1194, height: 834),
        StillCase(name: "overcast", biome: .mountains, latitude: 51.18, weather: .overcast),
        StillCase(name: "desert", biome: .desert, latitude: 25.20, hour: 17.8),
        StillCase(name: "clear", biome: .desert, latitude: 25.20, weather: .clear),
        StillCase(name: "fog", biome: .prairie, latitude: 52.13, weather: .fog),
        StillCase(name: "rain", biome: .mountains, latitude: 51.18, weather: .rain),
        StillCase(name: "heavyRain", biome: .prairie, latitude: 52.13, weather: .heavyRain),
        StillCase(name: "thunderstorm", biome: .prairie, latitude: 52.13, hour: 23, weather: .thunderstorm),
        StillCase(name: "snow", biome: .mountains, latitude: 51.18, weather: .snow),
        StillCase(name: "blizzard", biome: .prairie, latitude: 52.13, weather: .blizzard),
        StillCase(name: "coast", biome: .coast, latitude: 44.65),
        StillCase(name: "coastSunset", biome: .coast, latitude: 44.65, hour: 19.2, weather: .clear),
        StillCase(name: "coastSnow", biome: .coast, latitude: 44.65, weather: .snow),
        StillCase(name: "city", biome: .city, latitude: 43.65),
        StillCase(name: "cityNight", biome: .city, latitude: 43.65, hour: 22, weather: .clear)
    ]
}

@Suite("Background renderer")
@MainActor
struct BackgroundRendererTests {
    private func still(_ scene: StillCase, with renderer: BackgroundRenderer) async throws -> Picture {
        try await picture(scene, with: renderer) {
            try renderer.drawStill(scene.values, clock: SceneClock(), style: BackgroundStyle(isDark: scene.isDark), into: $0)
        }
    }

    private func picture(_ scene: StillCase, with renderer: BackgroundRenderer, draw: (any MTLTexture) throws -> Void) async throws -> Picture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: BackgroundRenderer.pixelFormat, width: scene.width,
                                                                  height: scene.height, mipmapped: false)
        descriptor.usage = .renderTarget
        descriptor.storageMode = .shared
        let target = try #require(renderer.device.makeTexture(descriptor: descriptor))
        try draw(target)
        await renderer.finish()
        var pixels = [UInt8](repeating: 0, count: scene.width * scene.height * 4)
        pixels.withUnsafeMutableBytes { bytes in
            if let start = bytes.baseAddress {
                target.getBytes(start, bytesPerRow: scene.width * 4, from: MTLRegionMake2D(0, 0, scene.width, scene.height), mipmapLevel: 0)
            }
        }
        return Picture(width: scene.width, height: scene.height, bgra: pixels)
    }

    private func renderer(for biome: Biome?) async throws -> BackgroundRenderer {
        let engine = try await BackgroundEngine.load()
        guard let biome else { return BackgroundRenderer(engine: engine) }
        return try await BackgroundRenderer(engine: engine, plate: PlateTextures.load(SceneryPlate.load(biome), engine: engine))
    }

    @Test("a still matches its reference", arguments: StillCase.all)
    func matchesReference(scene: StillCase) async throws {
        let reference = try ColorGrid(reference: scene.name)
        let picture = try await still(scene, with: renderer(for: scene.biome))
        let grid = ColorGrid(picture, columns: reference.columns, rows: reference.rows)
        let difference = grid.largestDifference(from: reference)
        #expect(difference <= ColorGrid.tolerance)
    }

    @Test("the comparison would notice a wrong picture")
    func sensitivity() async throws {
        let reference = try ColorGrid(reference: "mountains"), renderer = try await renderer(for: .mountains)
        func grid(_ scene: StillCase, _ renderer: BackgroundRenderer) async throws -> ColorGrid {
            try await ColorGrid(still(scene, with: renderer), columns: 8, rows: 16)
        }
        let right = try await grid(.mountains, renderer)
        #expect(right.largestDifference(from: reference) <= ColorGrid.tolerance)

        var cloudless = StillCase.mountains
        cloudless.weather = SceneWeather(cloudCover: 0, darkness: 0.10, fog: 0.06, windSpeed: 4)
        let wrong = try await [
            "upside down": right.rearranged { ($0, 15 - $1, $2) },
            "mirrored": right.rearranged { (7 - $0, $1, $2) },
            "red and blue swapped": right.rearranged { ($0, $1, 2 - $2) },
            "no clouds": grid(cloudless, renderer),
            "no land": grid(.mountains, self.renderer(for: nil))
        ]
        for (name, grid) in wrong { #expect(grid.largestDifference(from: reference) > ColorGrid.tolerance * 2, "\(name)") }
    }

    @Test("the comparison would notice missing rain or snow", arguments: ["rain", "heavyRain", "snow", "blizzard"])
    func wetSensitivity(name: String) async throws {
        var scene = try #require(StillCase.all.first { $0.name == name })
        let reference = try ColorGrid(reference: name), weather = scene.weather
        scene.weather = SceneWeather(cloudCover: weather.cloudCover, darkness: weather.darkness, fog: weather.fog, windSpeed: weather.windSpeed)
        let dry = try await ColorGrid(still(scene, with: renderer(for: scene.biome)), columns: reference.columns, rows: reference.rows)
        #expect(dry.largestDifference(from: reference) > ColorGrid.tolerance * 2)
    }

    @Test("lightning lights the moving view but never a still")
    func lightning() async throws {
        let storm = try #require(StillCase.all.first { $0.name == "thunderstorm" }), renderer = try await renderer(for: .prairie)
        var clock = SceneClock()
        while Lightning(time: clock.time, strength: 1).brightness < 0.5 { clock.advance(by: 0.05, windSpeed: 0) }
        let style = BackgroundStyle(isDark: true)
        func brightness(_ draw: (any MTLTexture) throws -> Void) async throws -> Double {
            let grid = try await ColorGrid(picture(storm, with: renderer, draw: draw), columns: 1, rows: 1)
            return grid.values.reduce(0, +) / 3
        }
        let still = try await brightness { try renderer.drawStill(storm.values, clock: clock, style: style, into: $0) }
        let flash = try await brightness { try renderer.draw(storm.values, clock: clock, style: style, into: $0) }
        let dark = try await brightness { try renderer.draw(storm.values, clock: SceneClock(), style: style, into: $0) }
        #expect(flash > dark + 10)
        #expect(abs(still - dark) < 2)
    }

    @Test("nothing is left over from the scene before")
    func noStaleCaches() async throws {
        var small = StillCase.mountains
        (small.width, small.height) = (400, 300)
        let night = try await still(.prairie, with: renderer(for: .prairie))

        let used = try await renderer(for: .prairie)
        _ = try await still(small, with: used)
        #expect(try await still(.prairie, with: used) == night, "after another scene and size")

        var light = StillCase.prairie
        light.isDark = false
        #expect(try await still(light, with: used) == still(light, with: renderer(for: .prairie)), "after a change of appearance")
    }

    @Test("without scenery the sky is still drawn")
    func noPlate() async throws {
        let with = try await ColorGrid(still(.mountains, with: renderer(for: .mountains)), columns: 8, rows: 16)
        let without = try await ColorGrid(still(.mountains, with: renderer(for: nil)), columns: 8, rows: 16)
        let differences = zip(with.values, without.values).map { abs($0 - $1) }
        #expect(differences.prefix(4 * 8 * 3).allSatisfy { $0 <= 3 }, "top quarter")
        #expect(differences.suffix(4 * 8 * 3).contains { $0 > 20 }, "bottom quarter")
    }
}

/// Counts what was loaded, and fails when told to.
private actor PlateSource {
    private(set) var loaded: [Biome] = []
    private var failures: Int

    init(failures: Int = 0) { self.failures = failures }

    func load(_ biome: Biome) throws -> SceneryPlate {
        loaded.append(biome)
        if failures > 0 {
            failures -= 1
            throw SceneryError.missing("\(biome)")
        }
        let size = ScenerySize(for: biome), blank = [UInt8](repeating: 0, count: size.width * size.height * 4)
        return SceneryPlate(size: size, colour: blank, normal: blank, depth: blank, left: blank, right: blank)
    }
}

@MainActor
@Suite("Scenery library", .serialized)
struct SceneryLibraryTests {
    private func library(_ source: PlateSource) -> SceneryLibrary { SceneryLibrary { try await source.load($0) } }

    private func coordinate(_ latitude: Double, _ longitude: Double) throws -> Coordinate {
        try #require(Coordinate(latitude: latitude, longitude: longitude))
    }

    @Test("scenery is loaded once, however often it is asked for")
    func once() async throws {
        let source = PlateSource(), library = library(source)
        async let first = library.renderer(for: .desert)
        async let second = library.renderer(for: .desert)
        let isShared = try await first === second
        #expect(!isShared, "each background needs its own renderer")
        _ = try await library.renderer(for: .desert)
        #expect(await source.loaded == [.desert])
    }

    @Test("a failed load is tried again next time")
    func retry() async throws {
        let source = PlateSource(failures: 1), library = library(source)
        await #expect(throws: SceneryError.self) { try await library.renderer(for: .desert) }
        _ = try await library.renderer(for: .desert)
        #expect(await source.loaded == [.desert, .desert])
    }

    @Test("every place's scenery is ready in advance, in order, and scenery no longer needed is released")
    func prepare() async throws {
        let source = PlateSource(), library = library(source)
        let banff = try coordinate(51.18, -115.57), dubai = try coordinate(24.0, 54.5), jasper = try coordinate(52.87, -118.08)
        let biomes = try await [library.biome(at: banff), library.biome(at: dubai)]
        #expect(biomes == [.mountains, .desert])

        await library.prepare(for: [banff, dubai, jasper])
        #expect(await source.loaded == [.mountains, .desert])
        _ = try await library.renderer(for: .desert)
        #expect(await source.loaded == [.mountains, .desert], "already there")

        await library.prepare(for: [banff])
        _ = try await library.renderer(for: .mountains)
        #expect(await source.loaded == [.mountains, .desert], "still there")
        _ = try await library.renderer(for: .desert)
        #expect(await source.loaded == [.mountains, .desert, .desert], "released, so loaded again")
    }

    @Test("one failure doesn't stop the rest from being prepared")
    func prepareAfterFailure() async throws {
        let source = PlateSource(failures: 1), library = library(source)
        await library.prepare(for: [try coordinate(51.18, -115.57), try coordinate(24.0, 54.5)])
        #expect(await source.loaded == [.mountains, .desert])
    }

    @Test("all scenery can be prepared, then only what places need is kept")
    func prepareAll() async throws {
        let source = PlateSource(), library = library(source)
        await library.prepare(for: [try coordinate(51.18, -115.57)])
        await library.prepareAll()
        #expect(await Set(source.loaded) == Set(Biome.allCases))
        #expect(await source.loaded.count == Biome.allCases.count)
        library.releaseUnneeded()
        _ = try await library.renderer(for: .mountains)
        #expect(await source.loaded.count == Biome.allCases.count)
    }
}

@Suite("Background playback")
struct BackgroundPlaybackTests {
    @Test("moves only when the app is active and nothing asks for calm", arguments: [
        (true, false, false, BackgroundPlayback.animated),
        (true, true, false, .still), (true, false, true, .still), (true, true, true, .still),
        (false, false, false, .paused), (false, true, false, .paused), (false, false, true, .paused), (false, true, true, .paused)
    ])
    func playback(isActive: Bool, reduceMotion: Bool, isLowPower: Bool, expected: BackgroundPlayback) {
        #expect(BackgroundPlayback(isActive: isActive, reduceMotion: reduceMotion, isLowPower: isLowPower) == expected)
    }

    /// If each redraw brought a new time, the background would redraw forever.
    @Test("redrawing within an interval keeps the same time", arguments: [
        (BackgroundPlayback.animated, 60.0), (.still, 600.0), (.paused, 600.0)
    ])
    func sunSchedule(playback: BackgroundPlayback, interval: Double) {
        let tick = Date(timeIntervalSinceReferenceDate: 1_200_000 * interval)
        func current(_ date: Date) -> Date? { playback.sunSchedule.entries(from: date, mode: .normal).first { _ in true } }
        #expect(current(tick.addingTimeInterval(1)) == tick)
        #expect(current(tick.addingTimeInterval(interval - 1)) == tick)
        #expect(current(tick.addingTimeInterval(interval + 1)) == tick.addingTimeInterval(interval))
    }
}
