//
//  SimpleWeatherTests.swift
//  SimpleWeatherTests
//
//  Created by Farley Caesar on 2025-05-26.
//

import Foundation
import Testing
import WeatherCore
@testable import SimpleWeather

// MARK: - PlaceStore Tests
@Suite("PlaceStore Tests")
struct PlaceStoreTests {
    /// A file in a fresh directory of its own, so tests share nothing.
    private func freshFile() -> URL {
        URL.temporaryDirectory.appending(path: UUID().uuidString).appending(path: "places.json")
    }

    private func place(_ name: String, _ lat: Double, _ lon: Double, zone: String? = nil) throws -> Place {
        Place(id: PlaceID(rawValue: UUID()), name: name,
              coordinate: try #require(Coordinate(latitude: lat, longitude: lon)), kind: .saved,
              timeZone: zone.flatMap(TimeZone.init(identifier:)))
    }

    private func fix(_ lat: Double, at seconds: TimeInterval) throws -> CachedFix {
        CachedFix(coordinate: try #require(Coordinate(latitude: lat, longitude: lat)),
                  cachedAt: Date(timeIntervalSince1970: seconds))
    }

    @Test("with no file yet there are no places and no cached fix")
    func emptyWhenMissing() async throws {
        let store = PlaceStore(fileURL: freshFile())
        #expect(try await store.loadSaved().isEmpty)
        #expect(try await store.loadFix() == nil)
    }

    @Test("saved places persist across store instances, keeping ids, order and time zones")
    func persistsAcrossInstances() async throws {
        let file = freshFile()
        let sf = try place("San Francisco", 37.7749, -122.4194, zone: "America/Los_Angeles")
        let paris = try place("Paris", 48.8566, 2.3522)
        let writer = PlaceStore(fileURL: file)
        try await writer.add(sf)
        try await writer.add(paris)
        #expect(try await PlaceStore(fileURL: file).loadSaved() == [sf, paris])
    }

    @Test("adding a place with an id already saved replaces it rather than duplicating")
    func addSameIDReplaces() async throws {
        let store = PlaceStore(fileURL: freshFile())
        let original = try place("Old", 1, 1)
        let renamed = original.with(name: "New", timeZone: nil)
        try await store.add(original)
        try await store.add(renamed)
        #expect(try await store.loadSaved() == [renamed])
    }

    @Test("remove deletes by id")
    func remove() async throws {
        let file = freshFile()
        let store = PlaceStore(fileURL: file)
        let a = try place("A", 1, 1), b = try place("B", 2, 2)
        try await store.add(a)
        try await store.add(b)
        try await store.remove([a.id])
        #expect(try await PlaceStore(fileURL: file).loadSaved() == [b])
    }

    @Test("setting a time zone updates only that place")
    func setTimeZone() async throws {
        let file = freshFile()
        let store = PlaceStore(fileURL: file)
        let a = try place("A", 1, 1), b = try place("B", 2, 2)
        try await store.add(a)
        try await store.add(b)
        let zone = try #require(TimeZone(identifier: "Asia/Kolkata"))
        try await store.setTimeZone(zone, for: a.id)
        #expect(try await PlaceStore(fileURL: file).loadSaved() == [a.with(timeZone: zone), b])
    }

    @Test("the cached fix keeps only the latest, with its timestamp, alongside saved places")
    func cachedFix() async throws {
        let file = freshFile()
        let store = PlaceStore(fileURL: file)
        let a = try place("A", 1, 1)
        try await store.add(a)
        try await store.saveFix(try fix(1, at: 1_000))
        try await store.saveFix(try fix(2, at: 2_000))
        let reopened = PlaceStore(fileURL: file)
        #expect(try await reopened.loadFix() == (try fix(2, at: 2_000)))
        #expect(try await reopened.loadSaved() == [a])
    }

    @Test("an unreadable file counts as empty, and the next write replaces it")
    func corruptFileIsReplaced() async throws {
        let file = freshFile()
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: file)
        let store = PlaceStore(fileURL: file)
        #expect(try await store.loadSaved().isEmpty)
        let a = try place("A", 1, 1)
        try await store.add(a)
        #expect(try await PlaceStore(fileURL: file).loadSaved() == [a])
    }
}

@Suite("PlacesDocument parsing")
struct PlacesDocumentTests {
    @Test("rows with invalid coordinates are dropped at the boundary")
    func invalidRowsDropped() throws {
        let good = PlacesDocument.StoredPlace(id: UUID(), name: "Good", latitude: 10, longitude: 10,
                                              timeZoneIdentifier: "Nowhere/Unknown")
        let bad = PlacesDocument.StoredPlace(id: UUID(), name: "Bad", latitude: 200, longitude: 0,
                                             timeZoneIdentifier: nil)
        let document = PlacesDocument(places: [good, bad], cachedFix: .init(latitude: -100, longitude: 0, cachedAt: .now))
        let places = document.savedPlaces
        #expect(places.map(\.name) == ["Good"])
        #expect(places.first?.timeZone == nil)
        #expect(document.fix == nil)
    }
}

// MARK: - Data Model Tests
@Suite("Weather Data Models Tests")
struct WeatherDataModelTests {
    
    @Test("CurrentWeather model")
    func currentWeatherModel() {
        let currentWeather = createMockCurrentWeather()
        
        #expect(currentWeather.id == currentWeather.date)
        #expect(currentWeather.temperature.value > 0)
        #expect(currentWeather.conditionDescription.isEmpty == false)
        #expect(currentWeather.conditionSymbolName.isEmpty == false)
        #expect(currentWeather.humidityFraction >= 0 && currentWeather.humidityFraction <= 1)
        #expect(currentWeather.uvIndexValue >= 0)
    }
    
    @Test("DailyForecast model")
    func dailyForecastModel() {
        let forecast = createMockDailyForecast()
        
        #expect(forecast.id == forecast.date)
        #expect(forecast.highTemperature.value >= forecast.lowTemperature.value)
        #expect(forecast.conditionSymbolName.isEmpty == false)
        #expect(forecast.conditionDescription.isEmpty == false)
        #expect(forecast.precipitationChance >= 0 && forecast.precipitationChance <= 1)
    }
    
    @Test("HourlyForecast model")
    func hourlyForecastModel() {
        let forecast = createMockHourlyForecast()
        
        #expect(forecast.id == forecast.date)
        #expect(forecast.temperature.value != 0)
        #expect(forecast.conditionSymbolName.isEmpty == false)
        #expect(forecast.conditionDescription.isEmpty == false)
        #expect(forecast.precipitationChance >= 0 && forecast.precipitationChance <= 1)
    }
    
    @Test("Weather models Hashable conformance")
    func weatherModelsHashableConformance() {
        let currentWeather1 = createMockCurrentWeather()
        let currentWeather2 = currentWeather1
        
        // Equality is by value now (no random UUID): same values hash and compare equal
        #expect(currentWeather1 == currentWeather2)
        #expect(currentWeather1.hashValue == currentWeather2.hashValue)
        
        let dailyForecast1 = createMockDailyForecast()
        let dailyForecast2 = dailyForecast1
        
        #expect(dailyForecast1 == dailyForecast2)
        #expect(dailyForecast1.hashValue == dailyForecast2.hashValue)
        
        let hourlyForecast1 = createMockHourlyForecast()
        let hourlyForecast2 = hourlyForecast1
        
        #expect(hourlyForecast1 == hourlyForecast2)
        #expect(hourlyForecast1.hashValue == hourlyForecast2.hashValue)
    }
}

// MARK: - Helper Functions
private func createMockCurrentWeather() -> CurrentWeather {
    CurrentWeather(
        date: Date(),
        temperature: Measurement(value: 22.0, unit: UnitTemperature.celsius),
        conditionDescription: "Partly Cloudy",
        conditionSymbolName: "cloud.sun",
        feelsLikeTemperature: Measurement(value: 24.0, unit: UnitTemperature.celsius),
        windSpeed: Measurement(value: 5.0, unit: UnitSpeed.kilometersPerHour),
        windDirection: Measurement(value: 180.0, unit: UnitAngle.degrees),
        humidityFraction: 0.65,
        uvIndexValue: 3,
        uvIndexCategory: "Moderate",
        precipitationIntensity: Measurement(value: 0.0, unit: UnitSpeed.metersPerSecond),
        precipitationChance: 0.2,
        precipitationChanceToday: 0.3,
        pressure: Measurement(value: 1013.25, unit: UnitPressure.hectopascals)
    )
}

private func createMockDailyForecast() -> DailyForecast {
    DailyForecast(
        date: Date(),
        highTemperature: Measurement(value: 25.0, unit: UnitTemperature.celsius),
        lowTemperature: Measurement(value: 15.0, unit: UnitTemperature.celsius),
        conditionSymbolName: "sun.max",
        conditionDescription: "Sunny",
        precipitationChance: 0.1,
        precipitationChanceToday: nil
    )
}

private func createMockHourlyForecast() -> HourlyForecast {
    HourlyForecast(
        date: Date(),
        temperature: Measurement(value: 20.0, unit: UnitTemperature.celsius),
        conditionSymbolName: "cloud",
        conditionDescription: "Cloudy",
        precipitationChance: 0.4
    )
}

// MARK: - WeatherService boundary tests
import WeatherCore

private let stubCalendar: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = .gmt; return c }()

private func stubSnapshot(now: Date) -> WeatherSnapshot {
    let c = { (v: Double) in Measurement(value: v, unit: UnitTemperature.celsius) }
    return WeatherSnapshot(
        current: .init(date: now, temperature: c(20), apparentTemperature: c(19),
                       windSpeed: .init(value: 2, unit: .metersPerSecond), windDirection: nil, humidity: 0.4,
                       uvIndex: 7, conditionRaw: "clear", conditionDescription: "Clear", symbolName: "sun.max",
                       precipitationIntensity: nil, pressure: .init(value: 1010, unit: .hectopascals), cloudCover: 0.5,
                       visibility: .init(value: 20, unit: .kilometers), isDaylight: true),
        hourly: (1...30).map {
            .init(date: now.addingTimeInterval(Double($0) * 3600), temperature: c(18), conditionRaw: "clear",
                  conditionDescription: "Clear", symbolName: "sun.max", precipitationChance: 0.2)
        },
        daily: (0..<10).map {
            .init(date: stubCalendar.startOfDay(for: now).addingTimeInterval(Double($0) * 86_400),
                  high: c(25), low: c(12), conditionRaw: "clear", conditionDescription: "Clear",
                  symbolName: "sun.max", precipitationChance: 0.1)
        }
    )
}

@Suite("Display mapping from ForecastViewData")
struct DisplayMappingTests {
    private let gmt = stubCalendar
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func viewData() throws -> ForecastViewData {
        let forecast = try Forecast(snapshot: stubSnapshot(now: now), fetchedAt: now)
        return ForecastViewData(forecast, now: now, calendar: gmt)
    }

    @Test("current weather carries the filled symbol, UV category and chances")
    func current() throws {
        let data = try viewData()
        let current = CurrentWeather(data)
        #expect(current.conditionSymbolName == "sun.max.fill")
        #expect(current.uvIndexCategory == "High")
        #expect(current.precipitationChanceToday == data.precipitationChanceToday)
        #expect(current.id == current.date)
    }

    @Test("windows are applied: at most 7 days and 12 hours")
    func windows() throws {
        let data = try viewData()
        #expect(data.dailyForecasts(now: now, calendar: gmt).count == 7)
        #expect(data.hourlyForecasts.count <= 12)
    }

    @Test("only today's row carries the rest-of-day chance")
    func todayOnly() throws {
        let rows = try viewData().dailyForecasts(now: now, calendar: gmt)
        #expect(rows.filter { $0.precipitationChanceToday != nil }.count == 1)
        #expect(rows.first?.precipitationChanceToday != nil)
    }
}

// MARK: - Icon and starfield animation
@Suite("Animation as a function of time")
struct AnimationTests {
    private let times = stride(from: 0.0, through: 30.0, by: 0.05).map { 800_000_000 + $0 }

    @Test("symbols map to their motion", arguments: [
        ("sun.max.fill", IconMotion.spin), ("cloud.rain.fill", .rain), ("cloud.drizzle.fill", .rain),
        ("cloud.heavyrain.fill", .rain), ("snow", .snow), ("wind.snow", .snow), ("cloud.fill", .pulse),
    ])
    func motion(symbol: String, expected: IconMotion) {
        #expect(IconMotion(symbolName: symbol) == expected)
    }

    @Test("the same moment always gives the same frame")
    func deterministic() {
        let t = 812_345_678.9
        #expect(IconAnimation.rainDrop(3, at: t, iconSize: 70, fallHeight: 60)
            == IconAnimation.rainDrop(3, at: t, iconSize: 70, fallHeight: 60))
        #expect(IconAnimation.snowFlake(3, at: t, iconSize: 70, fallHeight: 60)
            == IconAnimation.snowFlake(3, at: t, iconSize: 70, fallHeight: 60))
        #expect(Starfield.star(3, at: t, in: CGSize(width: 300, height: 500))
            == Starfield.star(3, at: t, in: CGSize(width: 300, height: 500)))
    }

    @Test("rain drops stay in the fall area, fade within 0...1, and keep falling over time")
    func rainBounds() {
        for index in 0..<7 {
            let frames = times.map { IconAnimation.rainDrop(index, at: $0, iconSize: 70, fallHeight: 60) }
            #expect(frames.allSatisfy { (-5...60).contains($0.y) && (0...1).contains($0.opacity) })
            #expect(frames.contains { $0.opacity > 0.5 })
            #expect(frames.contains { $0.opacity == 0 })
        }
    }

    @Test("snowflakes stay in the fall area with opacity within 0...1")
    func snowBounds() {
        for index in 0..<10 {
            let frames = times.map { IconAnimation.snowFlake(index, at: $0, iconSize: 70, fallHeight: 60) }
            #expect(frames.allSatisfy { (-15...60).contains($0.y) && (0...1).contains($0.opacity) })
            #expect(frames.contains { $0.opacity > 0.5 })
        }
    }

    @Test("the pulse and spin stay in range")
    func pulseAndSpin() {
        #expect(times.allSatisfy { (0...1).contains(IconAnimation.pulse(at: $0)) })
        #expect(times.allSatisfy { (0..<360).contains(IconAnimation.spinAngle(at: $0).degrees) })
    }

    @Test("stars stay visible-or-faded, never negative, as they fly out")
    func stars() {
        let size = CGSize(width: 300, height: 500)
        for index in 0..<Starfield.starCount {
            #expect(times.prefix(50).allSatisfy {
                let star = Starfield.star(index, at: $0, in: size)
                return (0...1).contains(star.opacity) && star.diameter > 0
            })
        }
    }
}

// MARK: - Dashboard Columns Tests
@Suite("Dashboard columns")
struct DashboardColumnsTests {
    @Test("narrow panes use one column", arguments: [0, 320, 402, 507, 699.5])
    func oneColumn(width: Double) {
        #expect(DashboardColumns(width: width) == .one)
    }

    @Test("wide panes use two columns", arguments: [700, 834, 1032, 1366])
    func twoColumns(width: Double) {
        #expect(DashboardColumns(width: width) == .two)
    }
}
