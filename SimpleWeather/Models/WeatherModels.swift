import Foundation
import WeatherCore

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

// MARK: - Mapping from the core's view data

extension CurrentWeather {
    init(_ data: ForecastViewData) {
        let c = data.current
        self.init(
            date: c.date, temperature: c.temperature, conditionDescription: c.conditionDescription,
            conditionSymbolName: c.symbolName, feelsLikeTemperature: c.feelsLike, windSpeed: c.windSpeed,
            windDirection: c.windDirection, humidityFraction: c.humidity, uvIndexValue: c.uvIndex,
            uvIndexCategory: c.uvCategory.rawValue, precipitationIntensity: c.precipitationIntensity,
            precipitationChance: data.todaysDailyChance, precipitationChanceToday: data.precipitationChanceToday,
            pressure: c.pressure
        )
    }
}

extension DailyForecast {
    init(_ day: DaySummary, restOfToday: Double?, isToday: Bool) {
        self.init(
            date: day.date, highTemperature: day.high, lowTemperature: day.low,
            conditionSymbolName: day.symbolName, conditionDescription: day.conditionDescription,
            precipitationChance: day.precipitationChance, precipitationChanceToday: isToday ? restOfToday : nil
        )
    }
}

extension HourlyForecast {
    init(_ hour: HourSlot) {
        self.init(
            date: hour.date, temperature: hour.temperature, conditionSymbolName: hour.symbolName,
            conditionDescription: hour.conditionDescription, precipitationChance: hour.precipitationChance
        )
    }
}

extension ForecastViewData {
    func dailyForecasts(now: Date, calendar: Calendar) -> [DailyForecast] {
        daily.map {
            DailyForecast($0, restOfToday: precipitationChanceToday,
                          isToday: ForecastWindows.isToday($0.date, now: now, calendar: calendar))
        }
    }
    var hourlyForecasts: [HourlyForecast] { hourly.map(HourlyForecast.init) }
}
