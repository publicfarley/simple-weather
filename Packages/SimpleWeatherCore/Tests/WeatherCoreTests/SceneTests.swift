import Foundation
import Testing
@testable import WeatherCore

// Expected values marked "prototype" were captured by running the original browser
// prototype's JavaScript (see docs/decisions.md), not computed from the Swift code.

private let tolerance = 1e-5
private let torontoLatitude = 43.65

private func isClose(_ actual: Double, _ expected: Double, within limit: Double = tolerance) -> Bool {
    abs(actual - expected) <= limit
}

private func isClose(_ actual: SIMD3<Double>, _ expected: SIMD3<Double>) -> Bool {
    isClose(actual.x, expected.x) && isClose(actual.y, expected.y) && isClose(actual.z, expected.z)
}

private func date(_ iso: String) throws -> Date { try Date(iso, strategy: .iso8601) }

@Suite("Sun elevation")
struct SunElevationTests {
    @Test("matches the prototype", arguments: [
        (43.65, 172, 12.0, 69.789132), (43.65, 172, 15, 48.072121), (43.65, 355, 12, 22.91),
        (-33.87, 355, 12, 79.57), (0, 80, 12, 89.495663), (43.65, 172, 0, -22.910868), (25.2, 172, 6, 9.750854),
    ])
    func matchesPrototype(latitude: Double, day: Int, hour: Double, expected: Double) {
        #expect(isClose(Sun.elevation(latitude: latitude, at: SolarTime(dayOfYear: day, hour: hour)), expected))
    }

    @Test("is just below the horizon at Toronto's published sunset")
    func sunset() throws {
        let time = SolarTime(date: try date("2026-06-22T01:03:00Z"), longitude: -79.38)
        #expect((-2...0.5).contains(Sun.elevation(latitude: torontoLatitude, at: time)))
    }
}

@Suite("Solar time")
struct SolarTimeTests {
    @Test("the sun is highest at hour 12, early in November and late in February",
          arguments: ["2026-11-03T11:43:36Z", "2026-02-11T12:14:12Z"])
    func greenwichNoon(iso: String) throws {
        #expect(isClose(SolarTime(date: try date(iso), longitude: 0).hour, 12, within: 0.05))
    }

    @Test("day and hour follow the longitude across midnight and new year", arguments: [
        ("2026-06-21T02:00:00Z", -79.38, 171, 20.68), ("2026-06-20T20:00:00Z", 151.21, 172, 6.06),
        ("2026-01-01T02:00:00Z", -79.38, 365, 20.65), ("2029-01-01T02:00:00Z", -79.38, 366, 20.65),
        ("2026-12-31T20:00:00Z", 151.21, 1, 6.02),
        ("2026-06-20T12:00:00Z", -180, 170, 23.98), ("2026-06-20T12:00:00Z", 180, 171, 23.98),
        ("2026-06-20T00:00:00Z", 0, 170, 23.98),
    ])
    func dayAndHour(iso: String, longitude: Double, day: Int, hour: Double) throws {
        let time = SolarTime(date: try date(iso), longitude: longitude)
        #expect(time.dayOfYear == day)
        #expect(isClose(time.hour, hour, within: 0.05))
        #expect((0..<24).contains(time.hour))
    }
}

@Suite("Scene weather")
struct SceneWeatherTests {
    @Test("presets keep the prototype's values", arguments: [
        ("clear", SceneWeather.clear, [0.10, 0, 0.04, 0, 0, 0, 2]),
        ("partly cloudy", .partlyCloudy, [0.46, 0.10, 0.06, 0, 0, 0, 4]),
        ("overcast", .overcast, [0.88, 0.40, 0.16, 0, 0, 0, 5]),
        ("fog", .fog, [0.70, 0.20, 0.90, 0, 0, 0, 1]),
        ("rain", .rain, [0.92, 0.55, 0.32, 0.45, 0, 0, 5]),
        ("heavy rain", .heavyRain, [1, 0.75, 0.45, 1, 0, 0, 9]),
        ("thunderstorm", .thunderstorm, [0.96, 0.95, 0.30, 0.8, 0, 1, 11]),
        ("snow", .snow, [0.90, 0.30, 0.42, 0, 0.5, 0, 3]),
        ("blizzard", .blizzard, [1, 0.45, 0.80, 0, 1, 0, 16]),
    ])
    func presets(name: String, look: SceneWeather, expected: [Double]) {
        #expect([look.cloudCover, look.darkness, look.fog, look.rain, look.snow, look.storm, look.windSpeed] == expected)
    }
}

@Suite("Weather looks")
struct WeatherLookTests {
    @Test("each look is what WeatherKit's condition of that name shows", arguments: WeatherLook.allCases)
    func matchesLive(look: WeatherLook) {
        let live = SceneWeather(conditionRaw: look.rawValue, cloudCover: .nan, visibility: .init(value: 20, unit: .kilometers),
                                windSpeed: .init(value: .nan, unit: .metersPerSecond))
        #expect(look.weather == live)
    }

    @Test("every look is different")
    func distinct() {
        for (index, look) in WeatherLook.allCases.enumerated() {
            #expect(!WeatherLook.allCases.dropFirst(index + 1).contains { $0.weather == look.weather }, "\(look)")
        }
    }

    @Test("the mixes the prototype never had can be shown", arguments: [
        (WeatherLook.drizzle, 0.25, 0.0), (.sleet, 0.25, 0.25), (.haze, 0, 0), (.sunShowers, 0.45, 0), (.sunFlurries, 0, 0.25)
    ])
    func mixes(look: WeatherLook, rain: Double, snow: Double) {
        #expect(look.weather.rain == rain && look.weather.snow == snow)
    }
}

@Suite("Scene weather from live conditions")
struct LiveSceneWeatherTests {
    private func look(_ raw: String, cloudCover: Double = 0.5, kilometers: Double = 20, wind: Double = 3) -> SceneWeather {
        SceneWeather(conditionRaw: raw, cloudCover: cloudCover, visibility: .init(value: kilometers, unit: .kilometers),
                     windSpeed: .init(value: wind, unit: .metersPerSecond))
    }

    /// Expected values: darkness, fog, rain, snow, storm.
    private static let looks: [([String], [Double])] = [
        (["clear", "mostlyClear", "hot", "frigid"], [0, 0.04, 0, 0, 0]),
        (["partlyCloudy", "breezy", "windy", "zzz"], [0.10, 0.06, 0, 0, 0]),
        (["cloudy", "mostlyCloudy"], [0.40, 0.16, 0, 0, 0]),
        (["foggy"], [0.20, 0.90, 0, 0, 0]),
        (["haze", "smoky", "blowingDust"], [0.10, 0.50, 0, 0, 0]),
        (["drizzle", "freezingDrizzle"], [0.55, 0.32, 0.25, 0, 0]),
        (["rain", "freezingRain"], [0.55, 0.32, 0.45, 0, 0]),
        (["heavyRain", "hail", "hurricane", "tropicalStorm"], [0.75, 0.45, 1, 0, 0]),
        (["isolatedThunderstorms", "scatteredThunderstorms", "strongStorms", "thunderstorms"], [0.95, 0.30, 0.8, 0, 1]),
        (["sunShowers"], [0.10, 0.06, 0.45, 0, 0]),
        (["sunFlurries"], [0.10, 0.06, 0, 0.25, 0]),
        (["flurries"], [0.30, 0.42, 0, 0.25, 0]),
        (["snow"], [0.30, 0.42, 0, 0.5, 0]),
        (["heavySnow", "blowingSnow"], [0.30, 0.42, 0, 0.8, 0]),
        (["blizzard"], [0.45, 0.80, 0, 1, 0]),
        (["sleet", "wintryMix"], [0.30, 0.42, 0.25, 0.25, 0])
    ]

    @Test("each WeatherKit condition has a look", arguments: looks)
    func conditions(raws: [String], expected: [Double]) {
        for raw in raws {
            let look = look(raw)
            #expect([look.darkness, look.fog, look.rain, look.snow, look.storm] == expected, "\(raw)")
        }
    }

    @Test("live cloud cover replaces the preset unless it is unusable", arguments: [
        (0, 0), (0.3, 0.3), (1, 1), (-0.2, 0), (1.4, 1), (.nan, 0.46), (.infinity, 0.46)
    ])
    func cloudCover(live: Double, expected: Double) { #expect(look("partlyCloudy", cloudCover: live).cloudCover == expected) }

    @Test("fog thickens once visibility drops below 10 km", arguments: [
        ("partlyCloudy", 20.0, 0.06), ("partlyCloudy", 10, 0.06), ("partlyCloudy", 9, 0.1599), ("partlyCloudy", 5, 0.4797),
        ("partlyCloudy", 2, 0.9594), ("partlyCloudy", 0.5, 1), ("partlyCloudy", 0, 1), ("partlyCloudy", -0.0, 1),
        ("foggy", 5, 0.90), ("partlyCloudy", -1, 0.06), ("partlyCloudy", .nan, 0.06), ("partlyCloudy", .infinity, 0.06)
    ])
    func fog(raw: String, kilometers: Double, expected: Double) {
        #expect(isClose(look(raw, kilometers: kilometers).fog, expected, within: 1e-4))
    }

    @Test("wind stays within the range the look was tuned for", arguments: [
        ("partlyCloudy", 3, 3), ("partlyCloudy", 0, 1), ("partlyCloudy", 40, 16), ("blizzard", .nan, 16), ("partlyCloudy", .nan, 4)
    ])
    func wind(raw: String, live: Double, expected: Double) {
        #expect(isClose(look(raw, wind: live).windSpeed, expected, within: 1e-4))
    }

    @Test("units are converted")
    func units() {
        let look = SceneWeather(conditionRaw: "partlyCloudy", cloudCover: 0.5, visibility: .init(value: 5000, unit: .meters),
                                windSpeed: .init(value: 18, unit: .kilometersPerHour))
        #expect(isClose(look.fog, 0.4797, within: 1e-4))
        #expect(isClose(look.windSpeed, 5, within: 1e-4))
    }
}

@Suite("Biome grid")
struct BiomeGridTests {
    private static let count = 3600 * 1800

    private func coordinate(_ latitude: Double, _ longitude: Double) throws -> Coordinate {
        try #require(Coordinate(latitude: latitude, longitude: longitude))
    }

    /// A prairie world with a few cells changed, keyed by [column, row].
    private func grid(_ codes: [[Int]: UInt8]) throws -> BiomeGrid {
        var cells = [UInt8](repeating: 0, count: Self.count)
        for (cell, code) in codes { cells[cell[1] * 3600 + cell[0]] = code }
        return try #require(BiomeGrid(cells: cells))
    }

    @Test("finds the cell for a coordinate, including the poles and the antimeridian")
    func corners() throws {
        let grid = try grid([[0, 0]: 1, [0, 1799]: 2, [1800, 900]: 3])
        #expect(try grid.biome(at: coordinate(90, -180)) == .coast)
        #expect(try grid.biome(at: coordinate(-90, 180)) == .mountains)
        #expect(try grid.biome(at: coordinate(0, 0)) == .desert)
        #expect(try grid.biome(at: coordinate(10, 10)) == .prairie)
    }

    @Test("finds the cell for a city")
    func cities() throws {
        let grid = try grid([[1006, 463]: 4, [3312, 1238]: 1, [2352, 648]: 3])
        #expect(try grid.biome(at: coordinate(43.65, -79.38)) == .city)
        #expect(try grid.biome(at: coordinate(-33.87, 151.21)) == .coast)
        #expect(try grid.biome(at: coordinate(25.2, 55.27)) == .desert)
    }

    @Test("rejects the wrong number of cells", arguments: [0, count - 1, count + 1])
    func wrongSize(size: Int) { #expect(BiomeGrid(cells: [UInt8](repeating: 0, count: size)) == nil) }

    @Test("rejects an unknown code, even in the last cell")
    func unknownCode() {
        var cells = [UInt8](repeating: 0, count: Self.count)
        cells[Self.count - 1] = 5
        #expect(BiomeGrid(cells: cells) == nil)
    }
}

struct SceneCase: Sendable, CustomTestStringConvertible {
    let name: String
    let weather: SceneWeather
    let day: Int
    let hour: Double
    let elevation: Double
    let night: Double
    let sun: SIMD3<Double>
    let moon: SIMD3<Double>
    let light: SIMD3<Double>
    let color: SIMD3<Double>
    let side: SceneValues.PlateSide
    let weights: SIMD3<Double>
    let exposure: Double
    var testDescription: String { name }

    /// Prototype values, all for Toronto.
    static let all: [SceneCase] = [
        SceneCase(name: "afternoon", weather: .partlyCloudy, day: 172, hour: 15, elevation: 48.0721214, night: 0,
                  sun: SIMD3(0.0524259, 0.7439865, 0.6661348), moon: SIMD3(-0.1564345, 0.0, 0.9876883),
                  light: SIMD3(0.0524259, 0.7439865, 0.6661348), color: SIMD3(18.4104593, 16.5449407, 13.8903252),
                  side: .right, weights: SIMD3(0.0, 0.0, 1.0), exposure: 0.16),
        SceneCase(name: "low morning sun", weather: .partlyCloudy, day: 172, hour: 5, elevation: 5.8972044, night: 0,
                  sun: SIMD3(-0.1556066, 0.102744, 0.9824613), moon: SIMD3(0.1305262, 0.0, 0.9914449),
                  light: SIMD3(-0.1556066, 0.102744, 0.9824613), color: SIMD3(11.4919928, 5.6227574, 1.7448959),
                  side: .left, weights: SIMD3(0.7366178, 0.2633822, 0.0), exposure: 0.3744755),
        SceneCase(name: "stormy dusk", weather: .thunderstorm, day: 172, hour: 20.3, elevation: -5.8227767, night: 0.2208003,
                  sun: SIMD3(0.1556273, -0.1014518, 0.9825923), moon: SIMD3(-0.0962154, 0.1014518, 0.9901768),
                  light: SIMD3(0.1564106, 0.0174524, 0.9875379), color: SIMD3(0.0, 0.0, 0.0),
                  side: .right, weights: SIMD3(1.0, 0.0, 0.0), exposure: 3.4134884),
        SceneCase(name: "midnight", weather: .clear, day: 172, hour: 0, elevation: -22.9108682, night: 1,
                  sun: SIMD3(-0.1440936, -0.3892987, 0.9097712), moon: SIMD3(0.0, 0.3892987, 0.9211116),
                  light: SIMD3(0.0, 0.3892987, 0.9211116), color: SIMD3(0.06, 0.074, 0.1),
                  side: .right, weights: SIMD3(0.0, 0.2574276, 0.7425724), exposure: 5),
        SceneCase(name: "late evening moon", weather: .clear, day: 172, hour: 23, elevation: -21.510892, night: 1,
                  sun: SIMD3(0.1455385, -0.3666781, 0.9188938), moon: SIMD3(-0.0243537, 0.3666781, 0.9300291),
                  light: SIMD3(-0.0243537, 0.3666781, 0.9300291), color: SIMD3(0.06, 0.074, 0.1),
                  side: .left, weights: SIMD3(0.0, 0.3740923, 0.6259077), exposure: 5),
        SceneCase(name: "solar noon", weather: .clear, day: 172, hour: 12, elevation: 69.7891318, night: 0,
                  sun: SIMD3(0.0, 0.9384275, 0.3454762), moon: SIMD3(-0.1564345, 0.0, 0.9876883),
                  light: SIMD3(0.0, 0.9384275, 0.3454762), color: SIMD3(18.7282301, 17.2062249, 14.977115),
                  side: .right, weights: SIMD3(0.0, 0.0, 1.0), exposure: 0.16),
        SceneCase(name: "nightfall, low moon", weather: .clear, day: 172, hour: 20.7, elevation: -9.0084528, night: 0.927096,
                  sun: SIMD3(0.1545049, -0.1565802, 0.9755055), moon: SIMD3(-0.085222, 0.1565802, 0.9839816),
                  light: SIMD3(-0.085222, 0.1565802, 0.9839816), color: SIMD3(0.0556258, 0.0686051, 0.0927096),
                  side: .left, weights: SIMD3(0.1818182, 0.8181818, 0.0), exposure: 4.6991832),
        SceneCase(name: "winter midnight, highest moon", weather: .clear, day: 355, hour: 0, elevation: -69.79, night: 1,
                  sun: SIMD3(-0.0540422, -0.9384327, 0.3412088), moon: SIMD3(0.0, 0.6156615, 0.7880108),
                  light: SIMD3(0.0, 0.6156615, 0.7880108), color: SIMD3(0.06, 0.074, 0.1),
                  side: .right, weights: SIMD3(0.0, 0.0, 1.0), exposure: 5),
        SceneCase(name: "sun on the horizon", weather: .clear, day: 172, hour: 19.6, elevation: 0.260523, night: 0,
                  sun: SIMD3(0.1564328, 0.004547, 0.9876781), moon: SIMD3(-0.1149372, 0.0, 0.9933728),
                  light: SIMD3(0.1564106, 0.0174524, 0.9875379), color: SIMD3(2.0534184, 0.1420052, 0.0017913),
                  side: .right, weights: SIMD3(1.0, 0.0, 0.0), exposure: 1.1543847),
    ]
}

@Suite("Scene values")
struct SceneValuesTests {
    @Test("plate weights blend the two nearest baked sun heights", arguments: [
        (-20.0, SIMD3(1.0, 0, 0)), (3, SIMD3(1, 0, 0)), (8.5, SIMD3(0.5, 0.5, 0)), (14, SIMD3(0, 1, 0)),
        (20, SIMD3(0, 0.5, 0.5)), (26, SIMD3(0, 0, 1)), (60, SIMD3(0, 0, 1)),
    ])
    func plateWeights(elevation: Double, expected: SIMD3<Double>) {
        let weights = SceneValues.plateWeights(elevation: elevation)
        #expect(isClose(weights, expected))
        #expect(isClose(weights.sum(), 1))
    }

    @Test("match the prototype", arguments: SceneCase.all)
    func matchPrototype(_ expected: SceneCase) {
        let values = SceneValues(weather: expected.weather, latitude: torontoLatitude,
                                 time: SolarTime(dayOfYear: expected.day, hour: expected.hour), biome: .city)
        #expect(isClose(values.sunElevation, expected.elevation))
        #expect(isClose(values.night, expected.night))
        #expect(isClose(values.sunDirection, expected.sun))
        #expect(isClose(values.moonDirection, expected.moon))
        #expect(isClose(values.lightDirection, expected.light))
        #expect(isClose(values.lightColor, expected.color))
        #expect(values.plateSide == expected.side)
        #expect(isClose(values.plateWeights, expected.weights))
        #expect(isClose(values.exposure, expected.exposure))
        #expect(values.weather == expected.weather)
        #expect(values.biome == .city)
    }
}
