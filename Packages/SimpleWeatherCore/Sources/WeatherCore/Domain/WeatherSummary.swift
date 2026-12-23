import Foundation

/// The small WeatherKit response a location card needs: current conditions and the daily series.
public struct WeatherSummarySnapshot: Equatable, Sendable {
    public var current: WeatherSnapshot.Current
    public var daily: [WeatherSnapshot.Day]

    public init(current: WeatherSnapshot.Current, daily: [WeatherSnapshot.Day]) {
        self.current = current
        self.daily = daily
    }
}

/// What a location card shows: the temperature and conditions now, and today's high and low.
public struct WeatherSummary: Equatable, Sendable {
    public let temperature: Measurement<UnitTemperature>
    /// Nil when the response had no entry for today.
    public let high: Measurement<UnitTemperature>?
    public let low: Measurement<UnitTemperature>?
    public let condition: Condition
    public let conditionDescription: String
    public let symbolName: String
    public let fetchedAt: Date
    /// How the live background shows this weather.
    public let scene: SceneWeather

    /// Taken from a full forecast; today is the day that contains `now`.
    public init(forecast: Forecast, now: Date) {
        let today = Self.day(containing: now, in: forecast.daily, start: \.date)
        temperature = forecast.current.temperature
        high = today?.high
        low = today?.low
        condition = forecast.current.condition
        conditionDescription = forecast.current.conditionDescription
        symbolName = forecast.current.symbolName
        fetchedAt = forecast.fetchedAt
        scene = forecast.current.scene
    }

    /// Parses the summary response; today is the day that contains `fetchedAt`.
    /// Non-finite values throw `.malformed`.
    public init(snapshot: WeatherSummarySnapshot, fetchedAt: Date) throws {
        let c = snapshot.current
        guard c.temperature.value.isFinite else { throw WeatherFetchError.malformed("non-finite current temperature") }
        let today = Self.day(containing: fetchedAt, in: snapshot.daily, start: \.date)
        if let today, !today.high.value.isFinite || !today.low.value.isFinite {
            throw WeatherFetchError.malformed("non-finite daily value at \(today.date)")
        }
        temperature = c.temperature
        high = today?.high
        low = today?.low
        condition = Condition(rawValue: c.conditionRaw)
        conditionDescription = c.conditionDescription
        symbolName = WeatherSymbols.filledSymbol(for: c.symbolName)
        self.fetchedAt = fetchedAt
        scene = SceneWeather(conditionRaw: c.conditionRaw, cloudCover: c.cloudCover, visibility: c.visibility, windSpeed: c.windSpeed)
    }

    /// The latest day that starts at or before `now` and less than 25 hours before it (25 allows for
    /// a day lengthened by a daylight-saving change).
    static func day<D>(containing now: Date, in days: [D], start: KeyPath<D, Date>) -> D? {
        days.filter { $0[keyPath: start] <= now && now.timeIntervalSince($0[keyPath: start]) < 25 * 3600 }
            .max { $0[keyPath: start] < $1[keyPath: start] }
    }
}
