import Foundation
import CoreLocation
import WeatherCore
import WeatherLive

@MainActor
class WeatherService: ObservableObject {
    private let client: WeatherClient
    private let now: @Sendable () -> Date

    @Published var currentWeather: CurrentWeather? = nil
    @Published var dailyForecast: [DailyForecast]? = nil
    @Published var hourlyForecast: [HourlyForecast]? = nil
    @Published var isLoadingCurrentWeather: Bool = false
    @Published var isLoadingForecast: Bool = false
    @Published var weatherError: Error? = nil

    // Cache for location-specific weather data
    private var locationWeatherCache: [String: LocationWeatherData] = [:]

    struct LocationWeatherData {
        let currentWeather: CurrentWeather
        let dailyForecast: [DailyForecast]
        let hourlyForecast: [HourlyForecast]
        let lastUpdated: Date
    }

    init(client: WeatherClient = .weatherKit(), now: @escaping @Sendable () -> Date = { Date() }) {
        self.client = client
        self.now = now
    }

    // Method to fetch weather for a SavedLocation
    func fetchWeather(for savedLocation: SavedLocation) async {
        let location = CLLocation(latitude: savedLocation.latitude, longitude: savedLocation.longitude)
        await fetchWeather(for: location)
    }

    // Method to get cached weather data for a location
    func getCachedWeather(for savedLocation: SavedLocation) -> LocationWeatherData? {
        let key = locationCacheKey(for: savedLocation)
        guard let cachedData = locationWeatherCache[key] else { return nil }

        if Staleness.needsRefresh(fetchedAt: cachedData.lastUpdated, now: now()) {
            locationWeatherCache.removeValue(forKey: key)
            return nil
        }

        return cachedData
    }

    // Method to fetch weather for multiple locations concurrently
    func fetchWeatherForMultipleLocations(_ locations: [SavedLocation]) async -> [String: LocationWeatherData] {
        await withTaskGroup(of: (String, LocationWeatherData?).self) { group in
            var results: [String: LocationWeatherData] = [:]

            for location in locations {
                group.addTask {
                    let key = self.locationCacheKey(for: location)
                    do {
                        let weatherData = try await self.fetchWeatherData(for: location)
                        return (key, weatherData)
                    } catch {
                        print("[WeatherService] Failed to fetch weather for \(location.name): \(error)")
                        return (key, nil)
                    }
                }
            }

            for await (key, weatherData) in group {
                if let data = weatherData {
                    results[key] = data
                    self.locationWeatherCache[key] = data
                }
            }

            return results
        }
    }

    nonisolated private func locationCacheKey(for location: SavedLocation) -> String {
        return "\(location.latitude),\(location.longitude)"
    }

    private func fetchWeatherData(for savedLocation: SavedLocation) async throws -> LocationWeatherData {
        let location = CLLocation(latitude: savedLocation.latitude, longitude: savedLocation.longitude)
        return try await loadWeatherData(for: location)
    }

    /// One WeatherKit call per refresh, parsed and windowed by the core.
    private func loadWeatherData(for location: CLLocation) async throws -> LocationWeatherData {
        guard let coordinate = location.coreCoordinate else {
            throw WeatherFetchError.malformed("invalid coordinate")
        }
        let snapshot = try await client.fetch(coordinate)
        let fetchedAt = now()
        let forecast = try Forecast(snapshot: snapshot, fetchedAt: fetchedAt)
        return Self.makeWeatherData(from: forecast, now: fetchedAt, calendar: .current)
    }

    /// Pure: parsed forecast to the app's display models.
    nonisolated static func makeWeatherData(from forecast: Forecast, now: Date, calendar: Calendar) -> LocationWeatherData {
        let c = forecast.current
        let todaysChance = forecast.daily.first { ForecastWindows.isToday($0.date, now: now, calendar: calendar) }?.precipitationChance
        let restOfToday = ForecastWindows.maxPrecipitationRestOfToday(forecast.hourly, now: now, calendar: calendar)

        let current = CurrentWeather(
            date: c.date, temperature: c.temperature, conditionDescription: c.conditionDescription,
            conditionSymbolName: c.symbolName, feelsLikeTemperature: c.feelsLike, windSpeed: c.windSpeed,
            windDirection: c.windDirection, humidityFraction: c.humidity, uvIndexValue: c.uvIndex,
            uvIndexCategory: c.uvCategory.rawValue, precipitationIntensity: c.precipitationIntensity,
            precipitationChance: todaysChance, precipitationChanceToday: restOfToday, pressure: c.pressure
        )
        let daily = ForecastWindows.daily(forecast.daily, now: now, calendar: calendar).map { day in
            DailyForecast(
                date: day.date, highTemperature: day.high, lowTemperature: day.low,
                conditionSymbolName: day.symbolName, conditionDescription: day.conditionDescription,
                precipitationChance: day.precipitationChance,
                precipitationChanceToday: ForecastWindows.isToday(day.date, now: now, calendar: calendar) ? restOfToday : nil
            )
        }
        let hourly = ForecastWindows.hourly(forecast.hourly, now: now, calendar: calendar).map { hour in
            HourlyForecast(
                date: hour.date, temperature: hour.temperature, conditionSymbolName: hour.symbolName,
                conditionDescription: hour.conditionDescription, precipitationChance: hour.precipitationChance
            )
        }
        return LocationWeatherData(currentWeather: current, dailyForecast: daily, hourlyForecast: hourly, lastUpdated: now)
    }

    // Main method for views to call
    func fetchWeather(for location: CLLocation) async {
        print("[WeatherService] fetchWeather called for location: \(location.coordinate)")
        isLoadingCurrentWeather = true
        isLoadingForecast = true
        weatherError = nil
        currentWeather = nil
        dailyForecast = nil
        hourlyForecast = nil
        defer {
            isLoadingCurrentWeather = false
            isLoadingForecast = false
        }

        do {
            let data = try await loadWeatherData(for: location)
            currentWeather = data.currentWeather
            dailyForecast = data.dailyForecast
            hourlyForecast = data.hourlyForecast
        } catch {
            weatherError = error
            print("[WeatherService] fetchWeather: Failed to fetch weather. Error: \(error)")
        }
    }
}

// MARK: - Data Models

struct CurrentWeather: Identifiable, Hashable, Dated {
    var id: Date { date }
    let date: Date
    let temperature: Measurement<UnitTemperature>
    let conditionDescription: String
    let conditionSymbolName: String
    let feelsLikeTemperature: Measurement<UnitTemperature>
    let windSpeed: Measurement<UnitSpeed>
    let windDirection: Measurement<UnitAngle>?
    let humidityFraction: Double // 0.0 to 1.0
    let uvIndexValue: Int
    let uvIndexCategory: String // e.g., "Low", "Moderate", "High"
    let precipitationIntensity: Measurement<UnitSpeed>? // e.g., mm/hr
    let precipitationChance: Double? // 0.0 to 1.0, for the current hour/period
    let precipitationChanceToday: Double? // 0.0 to 1.0, for the rest of today
    let pressure: Measurement<UnitPressure> 
}

struct DailyForecast: Identifiable, Hashable, Dated {
    var id: Date { date }
    let date: Date
    let highTemperature: Measurement<UnitTemperature>
    let lowTemperature: Measurement<UnitTemperature>
    let conditionSymbolName: String
    let conditionDescription: String
    let precipitationChance: Double
    let precipitationChanceToday: Double? // For today's row, calculated from remaining hours
}

struct HourlyForecast: Identifiable, Hashable, Dated, HasPrecipitationChance {
    var id: Date { date }
    let date: Date
    let temperature: Measurement<UnitTemperature>
    let conditionSymbolName: String
    let conditionDescription: String
    let precipitationChance: Double
}
