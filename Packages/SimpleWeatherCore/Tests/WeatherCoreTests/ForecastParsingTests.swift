import Foundation
import Testing
@testable import WeatherCore

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private func c(_ v: Double) -> Measurement<UnitTemperature> { .init(value: v, unit: .celsius) }

private func current(humidity: Double = 0.5, uv: Int = 4, symbol: String = "cloud.sun", temp: Double = 20,
                     raw: String = "partlyCloudy", wind: Double = 3, cloudCover: Double = 0.5, visibility: Double = 20,
                     isDaylight: Bool = true) -> WeatherSnapshot.Current {
    .init(date: t0, temperature: c(temp), apparentTemperature: c(19), windSpeed: .init(value: wind, unit: .metersPerSecond),
          windDirection: .init(value: 90, unit: .degrees), humidity: humidity, uvIndex: uv, conditionRaw: raw,
          conditionDescription: "Partly Cloudy", symbolName: symbol, precipitationIntensity: nil,
          pressure: .init(value: 1013, unit: .hectopascals), cloudCover: cloudCover,
          visibility: .init(value: visibility, unit: .kilometers), isDaylight: isDaylight)
}
private func hour(_ offset: Double, p: Double = 0.1, raw: String = "clear") -> WeatherSnapshot.Hour {
    .init(date: t0.addingTimeInterval(offset * 3600), temperature: c(18), conditionRaw: raw, conditionDescription: "x", symbolName: "sun.max", precipitationChance: p)
}
private func day(_ offset: Double) -> WeatherSnapshot.Day {
    .init(date: t0.addingTimeInterval(offset * 86_400), high: c(25), low: c(12), conditionRaw: "rain",
          conditionDescription: "Rain", symbolName: "cloud.rain", precipitationChance: 0.7)
}

@Suite("Forecast(snapshot:)")
struct ForecastParsingTests {
    @Test("normal snapshot parses and fills symbol")
    func normal() throws {
        let f = try Forecast(snapshot: .init(current: current(), hourly: [hour(0), hour(1)], daily: [day(0)]), fetchedAt: t0)
        #expect(f.current.symbolName == "cloud.sun.fill")
        #expect(f.current.condition == .partlyCloudy)
        #expect(f.current.uvCategory == .moderate)
        #expect(f.hourly.count == 2 && f.daily.count == 1)
        #expect(f.fetchedAt == t0)
        #expect(f.daily[0].condition == .rain)
    }

    @Test("empty hourly and daily are fine")
    func empty() throws {
        let f = try Forecast(snapshot: .init(current: current(), hourly: [], daily: []), fetchedAt: t0)
        #expect(f.hourly.isEmpty && f.daily.isEmpty)
    }

    @Test("past-only days are kept; windowing is a separate rule")
    func pastOnly() throws {
        let f = try Forecast(snapshot: .init(current: current(), hourly: [], daily: [day(-3), day(-2)]), fetchedAt: t0)
        #expect(f.daily.count == 2)
        #expect(ForecastWindows.daily(f.daily, now: t0, calendar: .init(identifier: .gregorian)).isEmpty)
    }

    @Test("unknown condition is preserved")
    func unknownCondition() throws {
        let f = try Forecast(snapshot: .init(current: current(), hourly: [hour(0, raw: "meteorShower")], daily: []), fetchedAt: t0)
        #expect(f.hourly[0].condition == .other("meteorShower"))
    }

    @Test("series are sorted and duplicate dates dropped")
    func sortedUnique() throws {
        let f = try Forecast(snapshot: .init(current: current(), hourly: [hour(2), hour(0), hour(2), hour(1)], daily: []), fetchedAt: t0)
        #expect(f.hourly.map(\.date) == [0, 1, 2].map { t0.addingTimeInterval(Double($0) * 3600) })
    }

    @Test("fractions are clamped", arguments: [(-0.2, 0.0), (1.4, 1.0), (0.3, 0.3)])
    func clamped(input: Double, expected: Double) throws {
        let f = try Forecast(snapshot: .init(current: current(humidity: input), hourly: [hour(0, p: input)], daily: []), fetchedAt: t0)
        #expect(f.current.humidity == expected)
        #expect(f.hourly[0].precipitationChance == expected)
    }

    @Test("non-finite values throw malformed")
    func malformed() {
        #expect(throws: WeatherFetchError.self) {
            try Forecast(snapshot: .init(current: current(temp: .nan), hourly: [], daily: []), fetchedAt: t0)
        }
        #expect(throws: WeatherFetchError.self) {
            try Forecast(snapshot: .init(current: current(), hourly: [hour(0, p: .infinity)], daily: []), fetchedAt: t0)
        }
    }

    @Test("carries the background scene, with snow strength the condition alone loses")
    func scene() throws {
        let blizzard = current(raw: "blizzard", wind: 12, cloudCover: 0.95, visibility: 0.4)
        let parsed = try Forecast(snapshot: .init(current: blizzard, hourly: [], daily: []), fetchedAt: t0).current
        #expect(parsed.condition == .snow)
        #expect(parsed.scene == SceneWeather(cloudCover: 0.95, darkness: 0.45, fog: 1, snow: 1, windSpeed: 12))
    }

    @Test("carries daylight", arguments: [true, false])
    func daylight(isDaylight: Bool) throws {
        let parsed = try Forecast(snapshot: .init(current: current(isDaylight: isDaylight), hourly: [], daily: []), fetchedAt: t0)
        #expect(parsed.current.isDaylight == isDaylight)
    }

    @Test("unusable cloud cover and visibility fall back to the usual look instead of failing the forecast")
    func sceneFallback() throws {
        let rain = current(raw: "rain", wind: 3, cloudCover: .nan, visibility: .nan)
        let parsed = try Forecast(snapshot: .init(current: rain, hourly: [], daily: []), fetchedAt: t0)
        #expect(parsed.current.scene == SceneWeather(cloudCover: 0.92, darkness: 0.55, fog: 0.32, rain: 0.45, windSpeed: 3))
    }

    @Test("UV categories", arguments: [(-1, UVCategory.low), (0, .low), (2, .low), (3, .moderate), (5, .moderate),
                                       (6, .high), (7, .high), (8, .veryHigh), (10, .veryHigh), (11, .extreme), (15, .extreme)])
    func uv(index: Int, expected: UVCategory) { #expect(UVCategory(index: index) == expected) }

    @Test("condition parsing", arguments: [
        ("mostlyClear", Condition.clear), ("heavyRain", .heavyRain), ("blizzard", .snow), ("wintryMix", .sleet),
        ("isolatedThunderstorms", .thunderstorm), ("sunShowers", .showers), ("windy", .wind), ("foggy", .fog),
        ("freezingDrizzle", .freezingRain), ("zzz", .other("zzz")),
    ])
    func condition(raw: String, expected: Condition) { #expect(Condition(rawValue: raw) == expected) }

    @Test("error mapping", arguments: [
        (URLError(.notConnectedToInternet) as Error, WeatherFetchError.offline),
        (URLError(.timedOut) as Error, .timedOut),
        (WeatherFetchError.throttled as Error, .throttled),
        (URLError(.badURL) as Error, .malformed("URLError \(URLError.badURL.rawValue)")),
    ])
    func mapping(error: Error, expected: WeatherFetchError) { #expect(WeatherFetchError(mapping: error) == expected) }

    @Test("unknown error maps to malformed")
    func unknown() {
        struct Boom: Error {}
        if case .malformed = WeatherFetchError(mapping: Boom()) {} else { Issue.record("expected malformed") }
    }
}
