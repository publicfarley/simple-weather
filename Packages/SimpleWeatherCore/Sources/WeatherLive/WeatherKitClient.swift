import CoreLocation
import Foundation
import WeatherCore
import WeatherKit

extension WeatherClient {
    /// WeatherKit-backed client. One combined request per refresh (current + hourly + daily).
    /// This file only copies fields into `WeatherSnapshot`; parsing and rules live in `WeatherCore`.
    public static func weatherKit(service: WeatherKit.WeatherService = .shared) -> WeatherClient {
        WeatherClient(fetch: { coordinate in
            let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
            do {
                let (current, hourly, daily) = try await service.weather(
                    for: location, including: .current, .hourly, .daily
                )
                return WeatherSnapshot(
                    snapshot: current, hourly: hourly.forecast, daily: daily.forecast
                )
            } catch {
                throw WeatherFetchError(mapping: error)
            }
        }, fetchSummary: { coordinate in
            // Current and daily only: a location card needs no hourly series.
            let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
            do {
                let (current, daily) = try await service.weather(for: location, including: .current, .daily)
                let snapshot = WeatherSnapshot(snapshot: current, hourly: [], daily: daily.forecast)
                return WeatherSummarySnapshot(current: snapshot.current, daily: snapshot.daily)
            } catch {
                throw WeatherFetchError(mapping: error)
            }
        })
    }
}

extension WeatherSnapshot {
    init(snapshot current: WeatherKit.CurrentWeather, hourly: [HourWeather], daily: [DayWeather]) {
        self.init(
            current: .init(
                date: current.date, temperature: current.temperature,
                apparentTemperature: current.apparentTemperature,
                windSpeed: current.wind.speed, windDirection: current.wind.direction,
                humidity: current.humidity, uvIndex: current.uvIndex.value,
                conditionRaw: current.condition.rawValue, conditionDescription: current.condition.description,
                symbolName: current.symbolName, precipitationIntensity: current.precipitationIntensity,
                pressure: current.pressure, cloudCover: current.cloudCover,
                visibility: current.visibility, isDaylight: current.isDaylight
            ),
            hourly: hourly.map {
                .init(date: $0.date, temperature: $0.temperature, conditionRaw: $0.condition.rawValue,
                      conditionDescription: $0.condition.description, symbolName: $0.symbolName,
                      precipitationChance: $0.precipitationChance)
            },
            daily: daily.map {
                .init(date: $0.date, high: $0.highTemperature, low: $0.lowTemperature,
                      conditionRaw: $0.condition.rawValue, conditionDescription: $0.condition.description,
                      symbolName: $0.symbolName, precipitationChance: $0.precipitationChance)
            }
        )
    }
}
