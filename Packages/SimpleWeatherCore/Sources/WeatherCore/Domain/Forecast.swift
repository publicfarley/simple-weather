import Foundation

public struct CurrentConditions: Equatable, Sendable, Dated {
    public let date: Date
    public let temperature: Measurement<UnitTemperature>
    public let feelsLike: Measurement<UnitTemperature>
    public let windSpeed: Measurement<UnitSpeed>
    public let windDirection: Measurement<UnitAngle>?
    public let humidity: Double
    public let uvIndex: Int
    public let uvCategory: UVCategory
    public let condition: Condition
    public let conditionDescription: String
    public let symbolName: String          // already filled-variant mapped
    public let precipitationIntensity: Measurement<UnitSpeed>?
    public let pressure: Measurement<UnitPressure>
    public let isDaylight: Bool
    /// How the live background shows this weather.
    public let scene: SceneWeather
}

/// `id` is the slot's date, never a random UUID.
public struct HourSlot: Equatable, Sendable, Identifiable, Dated, HasPrecipitationChance {
    public var id: Date { date }
    public let date: Date
    public let temperature: Measurement<UnitTemperature>
    public let condition: Condition
    public let conditionDescription: String
    public let symbolName: String
    public let precipitationChance: Double
}

public struct DaySummary: Equatable, Sendable, Identifiable, Dated, HasPrecipitationChance {
    public var id: Date { date }
    public let date: Date
    public let high: Measurement<UnitTemperature>
    public let low: Measurement<UnitTemperature>
    public let condition: Condition
    public let conditionDescription: String
    public let symbolName: String
    public let precipitationChance: Double
}

/// The parsed, validated forecast for one place: the full series from the API, unwindowed.
public struct Forecast: Equatable, Sendable {
    public let current: CurrentConditions
    public let hourly: [HourSlot]
    public let daily: [DaySummary]
    public let fetchedAt: Date           // supplied by the shell

    /// Parses a snapshot. Fractions are clamped to 0...1, series are sorted by date with duplicate
    /// dates dropped, and non-finite measurements throw `.malformed`.
    public init(snapshot: WeatherSnapshot, fetchedAt: Date) throws {
        let c = snapshot.current
        let values = [c.temperature.value, c.apparentTemperature.value, c.windSpeed.value, c.pressure.value, c.humidity]
        guard values.allSatisfy(\.isFinite) else { throw WeatherFetchError.malformed("non-finite current value") }
        for h in snapshot.hourly where !h.temperature.value.isFinite || !h.precipitationChance.isFinite {
            throw WeatherFetchError.malformed("non-finite hourly value at \(h.date)")
        }
        for d in snapshot.daily where !d.high.value.isFinite || !d.low.value.isFinite || !d.precipitationChance.isFinite {
            throw WeatherFetchError.malformed("non-finite daily value at \(d.date)")
        }

        current = CurrentConditions(
            date: c.date, temperature: c.temperature, feelsLike: c.apparentTemperature,
            windSpeed: c.windSpeed, windDirection: c.windDirection, humidity: Self.clamp01(c.humidity),
            uvIndex: max(0, c.uvIndex), uvCategory: UVCategory(index: c.uvIndex),
            condition: Condition(rawValue: c.conditionRaw), conditionDescription: c.conditionDescription,
            symbolName: WeatherSymbols.filledSymbol(for: c.symbolName),
            precipitationIntensity: c.precipitationIntensity, pressure: c.pressure,
            isDaylight: c.isDaylight,
            scene: SceneWeather(conditionRaw: c.conditionRaw, cloudCover: c.cloudCover, visibility: c.visibility, windSpeed: c.windSpeed)
        )
        hourly = Self.sortedUnique(snapshot.hourly, by: \.date).map {
            HourSlot(date: $0.date, temperature: $0.temperature, condition: Condition(rawValue: $0.conditionRaw),
                     conditionDescription: $0.conditionDescription, symbolName: $0.symbolName,
                     precipitationChance: Self.clamp01($0.precipitationChance))
        }
        daily = Self.sortedUnique(snapshot.daily, by: \.date).map {
            DaySummary(date: $0.date, high: $0.high, low: $0.low, condition: Condition(rawValue: $0.conditionRaw),
                       conditionDescription: $0.conditionDescription, symbolName: $0.symbolName,
                       precipitationChance: Self.clamp01($0.precipitationChance))
        }
        self.fetchedAt = fetchedAt
    }

    private static func clamp01(_ v: Double) -> Double { min(1, max(0, v)) }

    private static func sortedUnique<T>(_ items: [T], by key: KeyPath<T, Date>) -> [T] {
        var seen = Set<Date>()
        return items.sorted { $0[keyPath: key] < $1[keyPath: key] }.filter { seen.insert($0[keyPath: key]).inserted }
    }
}
