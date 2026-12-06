//
//  SimpleWeatherTests.swift
//  SimpleWeatherTests
//
//  Created by Farley Caesar on 2025-05-26.
//

import Testing
import CoreLocation
import SwiftData
import WeatherCore
@testable import SimpleWeather

// MARK: - PlaceRepository Tests
@Suite("PlaceRepository Tests")
struct PlaceRepositoryTests {
    private func makeRepository() throws -> PlaceRepository {
        let container = try ModelContainer(for: SavedLocation.self, CachedLocation.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        return PlaceRepository(modelContainer: container)
    }

    private func place(_ name: String, _ lat: Double, _ lon: Double) -> Place {
        Place(id: PlaceID(rawValue: UUID()), name: name, coordinate: Coordinate(latitude: lat, longitude: lon)!, kind: .saved)
    }

    @Test("saved places round-trip as values, keeping their ids")
    func roundTrip() async throws {
        let repo = try makeRepository()
        let sf = place("San Francisco", 37.7749, -122.4194)
        try await repo.add(sf)
        let loaded = try await repo.loadSaved()
        #expect(loaded == [sf])
    }

    @Test("remove deletes by id")
    func remove() async throws {
        let repo = try makeRepository()
        let a = place("A", 1, 1), b = place("B", 2, 2)
        try await repo.add(a); try await repo.add(b)
        try await repo.remove([a.id])
        #expect(try await repo.loadSaved() == [b])
    }

    @Test("loading discards a detected location persisted by older versions")
    func legacyCurrentIsDropped() async throws {
        let container = try ModelContainer(for: SavedLocation.self, CachedLocation.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        context.insert(SavedLocation(name: "Old current", coordinate: .init(latitude: 5, longitude: 5), isCurrentLocation: true))
        try context.save()
        let repo = PlaceRepository(modelContainer: container)
        #expect(try await repo.loadSaved().isEmpty)
    }

    @Test("the cached fix keeps only the latest and its timestamp")
    func cachedFix() async throws {
        let repo = try makeRepository()
        #expect(try await repo.loadFix() == nil)
        let first = CachedFix(coordinate: Coordinate(latitude: 1, longitude: 1)!, cachedAt: Date(timeIntervalSince1970: 1_000))
        let second = CachedFix(coordinate: Coordinate(latitude: 2, longitude: 2)!, cachedAt: Date(timeIntervalSince1970: 2_000))
        try await repo.saveFix(first)
        try await repo.saveFix(second)
        #expect(try await repo.loadFix() == second)
    }
}

// MARK: - SavedLocation Tests
@Suite("SavedLocation Tests")
struct SavedLocationTests {
    
    @Test("SavedLocation creation")
    func savedLocationCreation() {
        let coordinate = CLLocationCoordinate2D(latitude: 34.0522, longitude: -118.2437) // Los Angeles
        let location = SavedLocation(name: "Los Angeles", coordinate: coordinate, isCurrentLocation: false)
        
        #expect(location.name == "Los Angeles")
        #expect(location.latitude == coordinate.latitude)
        #expect(location.longitude == coordinate.longitude)
        #expect(location.isCurrentLocation == false)
        #expect(location.coordinate.latitude == coordinate.latitude)
        #expect(location.coordinate.longitude == coordinate.longitude)
    }
    
    @Test("SavedLocation current location flag")
    func savedLocationCurrentLocationFlag() {
        let coordinate = CLLocationCoordinate2D(latitude: 35.6762, longitude: 139.6503) // Tokyo
        let currentLocation = SavedLocation(name: "Current Location", coordinate: coordinate, isCurrentLocation: true)
        let savedLocation = SavedLocation(name: "Tokyo", coordinate: coordinate, isCurrentLocation: false)
        
        #expect(currentLocation.isCurrentLocation == true)
        #expect(savedLocation.isCurrentLocation == false)
    }
    
    @Test("SavedLocation equality")
    func savedLocationEquality() {
        let coordinate = CLLocationCoordinate2D(latitude: 48.8566, longitude: 2.3522) // Paris
        let location1 = SavedLocation(name: "Paris", coordinate: coordinate)
        let location2 = SavedLocation(name: "Paris", coordinate: coordinate)
        
        // Different instances should have different IDs and not be equal
        #expect(location1 != location2)
        #expect(location1.id != location2.id)
        
        // Same instance should be equal to itself
        #expect(location1 == location1)
    }
    
    @Test("SavedLocation SwiftData persistence")
    @MainActor
    func savedLocationSwiftDataPersistence() throws {
        let container = try ModelContainer(for: SavedLocation.self, CachedLocation.self, 
                                         configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        
        let coordinate = CLLocationCoordinate2D(latitude: 55.7558, longitude: 37.6176) // Moscow
        let originalLocation = SavedLocation(name: "Moscow", coordinate: coordinate, isCurrentLocation: true)
        
        // Save to SwiftData
        context.insert(originalLocation)
        try context.save()
        
        // Fetch from SwiftData
        let descriptor = FetchDescriptor<SavedLocation>()
        let savedLocations = try context.fetch(descriptor)
        
        #expect(savedLocations.count == 1)
        let retrievedLocation = savedLocations.first!
        #expect(retrievedLocation.name == "Moscow")
        #expect(retrievedLocation.latitude == 55.7558)
        #expect(retrievedLocation.longitude == 37.6176)
        #expect(retrievedLocation.isCurrentLocation == true)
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

// MARK: - Helper Classes for Testing
private struct MockCachedLocation {
    let timestamp: Date
    
    var isStale: Bool {
        // Same logic as CachedLocation
        let cacheExpiration: TimeInterval = 60 * 60 * 24 // 24 hours
        return abs(timestamp.timeIntervalSinceNow) > cacheExpiration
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
                       precipitationIntensity: nil, pressure: .init(value: 1010, unit: .hectopascals)),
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
