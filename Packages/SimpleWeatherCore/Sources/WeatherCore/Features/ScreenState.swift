import Foundation

/// What the shell currently knows about the place to show.
public enum LocationStatus: Equatable, Sendable {
    case none
    case locating
    case unavailable(String)
    case ready(Coordinate)
}

/// The forecast windowed for display. Built by `ScreenState.render`, never in a view.
public struct ForecastViewData: Equatable, Sendable {
    public let current: CurrentConditions
    public let hourly: [HourSlot]
    public let daily: [DaySummary]
    /// Highest chance over the remaining hours of today.
    public let precipitationChanceToday: Double?
    /// Today's whole-day chance from the daily series.
    public let todaysDailyChance: Double?
    public let fetchedAt: Date

    public init(_ forecast: Forecast, now: Date, calendar: Calendar) {
        current = forecast.current
        hourly = ForecastWindows.hourly(forecast.hourly, now: now, calendar: calendar)
        daily = ForecastWindows.daily(forecast.daily, now: now, calendar: calendar)
        precipitationChanceToday = ForecastWindows.maxPrecipitationRestOfToday(forecast.hourly, now: now, calendar: calendar)
        todaysDailyChance = forecast.daily.first { ForecastWindows.isToday($0.date, now: now, calendar: calendar) }?.precipitationChance
        fetchedAt = forecast.fetchedAt
    }
}

/// The one thing a screen can be. The view switches over this; it holds no ladder of its own.
public enum ScreenState: Equatable, Sendable {
    case empty
    case locating
    case locationUnavailable(message: String)
    case loading
    case noData(WeatherFetchError)
    /// `isRefreshing`: showing the last forecast while a newer one loads.
    case showing(ForecastViewData, isRefreshing: Bool)

    /// Renders one window: its place decides, and location trouble only shows when there is
    /// nothing else to show.
    public static func render(app: AppFeature.State, window: WindowID, now: Date, calendar: Calendar) -> ScreenState {
        guard app.windows[window] != nil else { return .empty }
        let status: LocationStatus
        if let place = app.place(in: window) {
            status = .ready(place.coordinate)
        } else if let failure = app.location.failure {
            status = .unavailable(failure.message)
        } else if app.location.isLocating {
            status = .locating
        } else {
            status = .none
        }
        return render(location: status, weather: app.weather, now: now, calendar: calendar)
    }

    public static func render(location: LocationStatus, weather: WeatherFeature.State, now: Date, calendar: Calendar) -> ScreenState {
        switch location {
        case .none: return .empty
        case .locating: return .locating
        case let .unavailable(message): return .locationUnavailable(message: message)
        case let .ready(coordinate):
            func view(_ f: Forecast) -> ForecastViewData { ForecastViewData(f, now: now, calendar: calendar) }
            switch weather.forecasts[coordinate] ?? .idle {
            case .idle: return .loading
            case let .loading(previous): return previous.map { .showing(view($0), isRefreshing: true) } ?? .loading
            case let .loaded(forecast): return .showing(view(forecast), isRefreshing: false)
            case let .failed(error, previous): return previous.map { .showing(view($0), isRefreshing: false) } ?? .noData(error)
            }
        }
    }
}
