import CoreGraphics
import Foundation
import ImageIO
@testable import SimpleWeather
import Testing
import UniformTypeIdentifiers
import WeatherCore

/// One plate, with pixels captured by decoding the same files in Chrome, or in ffmpeg for mountains. The points were chosen so
/// that swapped layers, a flipped picture or a color conversion would all miss the tolerance.
/// The tolerance covers Chrome's dithering and one extra round of compression.
struct PlateCase: Sendable, CustomTestStringConvertible {
    struct Sample: Sendable {
        let x: Int
        let y: Int
        /// RGBA of each texture, in the order color, normal, depth, left, right.
        let pixels: [[UInt8]]

        init(_ x: Int, _ y: Int, _ pixels: [[UInt8]]) {
            self.x = x
            self.y = y
            self.pixels = pixels
        }
    }

    let biome: Biome
    let samples: [Sample]
    var testDescription: String { "\(biome)" }

    static let all: [PlateCase] = [
        PlateCase(biome: .coast, samples: [
            Sample(1969, 312, [[90, 82, 40, 0], [98, 248, 122, 0], [194, 0, 227, 0], [53, 153, 181, 0], [0, 7, 112, 0]]),
            Sample(854, 399, [[67, 73, 49, 0], [162, 244, 91, 0], [177, 0, 225, 0], [5, 10, 142, 0], [0, 137, 198, 0]]),
            Sample(1668, 192, [[80, 77, 44, 0], [103, 221, 70, 0], [200, 0, 209, 0], [18, 98, 184, 0], [13, 48, 147, 0]])
        ]),
        PlateCase(biome: .mountains, samples: [
            Sample(970, 921, [[113, 129, 71, 255], [203, 138, 25, 0], [148, 0, 92, 0], [0, 71, 81, 0], [0, 54, 83, 0]]),
            Sample(426, 1111, [[109, 121, 71, 255], [160, 182, 16, 0], [131, 0, 101, 0], [0, 33, 60, 0], [0, 49, 116, 0]]),
            Sample(85, 1122, [[85, 100, 60, 255], [179, 214, 46, 0], [135, 0, 101, 0], [0, 42, 19, 0], [0, 68, 100, 0]])
        ]),
        PlateCase(biome: .desert, samples: [
            Sample(675, 511, [[108, 90, 66, 253], [191, 150, 47, 0], [101, 0, 162, 0], [8, 26, 57, 0], [0, 131, 210, 0]]),
            Sample(2179, 398, [[119, 79, 56, 0], [21, 178, 146, 0], [220, 0, 190, 0], [127, 210, 184, 0], [91, 15, 0, 0]]),
            Sample(1703, 509, [[90, 81, 49, 253], [96, 154, 25, 0], [115, 0, 161, 0], [0, 43, 171, 0], [14, 60, 126, 0]])
        ]),
        PlateCase(biome: .city, samples: [
            Sample(2289, 400, [[117, 119, 121, 0], [85, 132, 41, 36], [174, 50, 160, 0], [20, 105, 177, 0], [15, 25, 129, 0]]),
            Sample(1901, 383, [[117, 121, 123, 0], [112, 133, 36, 17], [168, 41, 161, 0], [7, 88, 165, 0], [4, 56, 154, 0]]),
            Sample(148, 522, [[94, 100, 102, 253], [200, 158, 43, 9], [167, 45, 172, 0], [23, 59, 114, 0], [0, 26, 190, 0]]),
            Sample(1275, 278, [[107, 98, 82, 0], [207, 129, 37, 41], [169, 86, 163, 0], [0, 0, 74, 0], [0, 100, 210, 0]])
        ]),
        PlateCase(biome: .prairie, samples: [
            Sample(1336, 724, [[130, 108, 63, 253], [143, 235, 82, 0], [38, 0, 186, 0], [3, 51, 121, 0], [20, 97, 172, 0]]),
            Sample(829, 826, [[206, 196, 130, 253], [117, 224, 63, 0], [32, 0, 186, 0], [2, 84, 162, 0], [22, 70, 148, 0]]),
            Sample(2132, 685, [[151, 136, 63, 253], [79, 222, 85, 0], [48, 0, 188, 0], [42, 143, 179, 0], [31, 93, 125, 0]])
        ])
    ]
}

/// A temporary resource bundle, removed when the test body ends.
private func withBundle(_ fill: (URL) throws -> Void, _ body: (Bundle) async throws -> Void) async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try fill(folder)
    try await body(#require(Bundle(url: folder)))
}

/// Copies one biome's shipped layers.
private func copyLayers(of biome: Biome, to folder: URL) throws {
    let files = try #require(Bundle.main.urls(forResourcesWithExtension: "avif", subdirectory: nil))
        .filter { $0.lastPathComponent.hasPrefix("\(biome)-") }
    try #require(!files.isEmpty)
    for file in files { try FileManager.default.copyItem(at: file, to: folder.appending(path: file.lastPathComponent)) }
}

private func writeGreyPNG(_ values: [UInt8], width: Int, height: Int, to url: URL) throws {
    let space = try #require(CGColorSpace(name: CGColorSpace.genericGrayGamma2_2))
    let provider = try #require(CGDataProvider(data: Data(values) as CFData))
    let image = try #require(CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
                                     space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                                     provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, nil)
    try #require(CGImageDestinationFinalize(destination))
}

@Suite("Scenery plates")
struct SceneryPlateTests {
    @Test("pixels match another decoder's", arguments: PlateCase.all)
    func pixels(_ expected: PlateCase) async throws {
        let plate = try await SceneryPlate.load(expected.biome)

        let textures = [plate.colour, plate.normal, plate.depth, plate.left, plate.right]
        let size = plate.size
        #expect(size.width * 28 == size.height * 75, "shape")
        try #require(textures.allSatisfy { $0.count == size.width * size.height * 4 })
        for sample in expected.samples {
            let start = (sample.y * size.width + sample.x) * 4
            for (texture, pixel) in zip(textures, sample.pixels) {
                let actual = Array(texture[start ..< start + 4])
                #expect(zip(actual, pixel).allSatisfy { abs(Int($0) - Int($1)) <= 5 },
                        "\(actual) is not \(pixel) at \(sample.x), \(sample.y)")
            }
        }
        if expected.biome != .city {
            #expect(stride(from: 3, to: plate.normal.count, by: 4).allSatisfy { plate.normal[$0] == 0 }, "glow")
            #expect(stride(from: 1, to: plate.depth.count, by: 4).allSatisfy { plate.depth[$0] == 0 }, "gloss")
        }
    }

    @Test("a missing layer is named", arguments: [
        (Biome.city, "city-glow.avif"), (.city, "city-gloss.avif"), (.coast, "coast-sun3.avif")
    ])
    func missingLayer(biome: Biome, file: String) async throws {
        try await withBundle({ folder in
            try copyLayers(of: biome, to: folder)
            try FileManager.default.removeItem(at: folder.appending(path: file))
        }, { bundle in
            await #expect(throws: SceneryError.missing(file)) { _ = try await SceneryPlate.load(biome, from: bundle) }
        })
    }

    @Test("a file that isn't an image is rejected")
    func notAnImage() async throws {
        try await expectUnreadable { try Data("not an image".utf8).write(to: $0) }
    }

    /// ImageIO reports a cut-off AVIF as complete and returns an image, but draws nothing.
    @Test("a cut-off file is rejected")
    func cutOff() async throws {
        try await expectUnreadable { file in
            let whole = try Data(contentsOf: file)
            try #require(whole.count > 30000)
            try whole.prefix(20000).write(to: file)
        }
    }

    @Test("a layer of the wrong size is rejected")
    func wrongSize() async throws {
        try await expectUnreadable { try writeGreyPNG([UInt8](repeating: 0, count: 16), width: 4, height: 4, to: $0) }
    }

    /// Damages one later layer of an otherwise good plate.
    private func expectUnreadable(after damage: (URL) throws -> Void) async throws {
        let file = "coast-sun4.avif"
        try await withBundle({ folder in
            try copyLayers(of: .coast, to: folder)
            try damage(folder.appending(path: file))
        }, { bundle in
            await #expect(throws: SceneryError.unreadable(file)) { _ = try await SceneryPlate.load(.coast, from: bundle) }
        })
    }
}

@Suite("Biome map")
struct BiomeMapTests {
    private static let file = "biome-map.png"
    private static let count = 3600 * 1800

    private func coordinate(_ latitude: Double, _ longitude: Double) throws -> Coordinate {
        try #require(Coordinate(latitude: latitude, longitude: longitude))
    }

    @Test("the shipped map picks the scenery the prototype picks")
    func places() async throws {
        let grid = try await BiomeGrid.load()

        #expect(try grid.biome(at: coordinate(43.65, -79.38)) == .city, "Toronto")
        #expect(try grid.biome(at: coordinate(44.65, -63.57)) == .coast, "Halifax")
        #expect(try grid.biome(at: coordinate(51.18, -115.57)) == .mountains, "Banff")
        #expect(try grid.biome(at: coordinate(52.13, -106.67)) == .prairie, "Saskatoon")
        #expect(try grid.biome(at: coordinate(25.20, 55.27)) == .desert, "Dubai")
        #expect(try grid.biome(at: coordinate(-33.87, 151.21)) == .coast, "Sydney")
    }

    @Test("a missing map is named")
    func missing() async throws {
        try await withBundle({ _ in }, { bundle in
            await #expect(throws: SceneryError.missing(Self.file)) { _ = try await BiomeGrid.load(from: bundle) }
        })
    }

    @Test("a map of the wrong size is rejected")
    func wrongSize() async throws {
        try await withBundle({ folder in
            try writeGreyPNG([0, 17, 34, 51], width: 2, height: 2, to: folder.appending(path: Self.file))
        }, { bundle in
            await #expect(throws: SceneryError.unreadable(Self.file)) { _ = try await BiomeGrid.load(from: bundle) }
        })
    }

    /// Codes 0...4 in the first five cells, and `last` in the last one.
    private func writeMap(last: UInt8, to folder: URL) throws {
        var values = [UInt8](repeating: 0, count: Self.count)
        for code in 0 ..< 5 { values[code] = UInt8(code * 17) }
        values[Self.count - 1] = last
        try writeGreyPNG(values, width: 3600, height: 1800, to: folder.appending(path: Self.file))
    }

    @Test("every code is understood")
    func codes() async throws {
        try await withBundle({ try writeMap(last: 68, to: $0) }, { bundle in
            let grid = try await BiomeGrid.load(from: bundle)
            let found = try (0 ..< 5).map { try grid.biome(at: coordinate(89.95, -179.95 + Double($0) / 10)) }
            #expect(found == [.prairie, .coast, .mountains, .desert, .city])
            #expect(try grid.biome(at: coordinate(-89.95, 179.95)) == .city)
        })
    }

    @Test("a grey that is no code is rejected, even in the last cell", arguments: [UInt8(18), 85])
    func badValue(value: UInt8) async throws {
        try await withBundle({ try writeMap(last: value, to: $0) }, { bundle in
            await #expect(throws: SceneryError.unreadable(Self.file)) { _ = try await BiomeGrid.load(from: bundle) }
        })
    }
}
