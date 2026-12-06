import SwiftUI
import Combine
import WeatherCore

struct CurrentWeatherView: View {
    let currentWeather: CurrentWeather
    /// Resolved by `PlacesFeature`; this view never geocodes.
    let locationName: String

    private func formatPrecipitation(_ precipitation: Measurement<UnitSpeed>) -> String {
        WeatherFormatting.precipitation(precipitation)
    }

    // Maps the core's tint category to a Color
    private func iconColor(for symbolName: String) -> Color {
        switch WeatherSymbols.tint(for: symbolName) {
        case .sun: Color.orange.opacity(0.7)
        case .rain: Color.blue.opacity(0.6)
        case .snow: Color.cyan.opacity(0.5)
        case .cloud: Color.teal.opacity(0.6)
        case .neutral: Color.indigo.opacity(0.7)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Image(systemName: "location.fill")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .accessibilityHidden(true)
                
                Text(locationName)
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }

            HStack(alignment: .center, spacing: 8) {
                Text(currentWeather.temperature.roundedUp().formatted(.measurement(width: .abbreviated, usage: .weather, numberFormatStyle: .number.precision(.fractionLength(0)))))
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                
                Spacer()
                
                AnimatedWeatherIconView(symbolName: currentWeather.conditionSymbolName)
                    .font(.system(size: 50))
                    .foregroundColor(iconColor(for: currentWeather.conditionSymbolName))
                    .shadow(color: Color.black.opacity(0.18), radius: 4, x: 0, y: 2)
                    .minimumScaleFactor(0.5)
                    .accessibilityLabel(Text(currentWeather.conditionDescription))
            }
            
            Text(currentWeather.conditionDescription)
                .font(.title3)
                .minimumScaleFactor(0.8)
                .lineLimit(2)

            Text("Feels like: \(currentWeather.feelsLikeTemperature.roundedUp().formatted(.measurement(width: .abbreviated, usage: .weather, numberFormatStyle: .number.precision(.fractionLength(0)))))")
                .font(.callout)
                .foregroundColor(.secondary)
                .minimumScaleFactor(0.8)

            // Wind Speed and Direction
            HStack {
                Image(systemName: "wind").accessibilityHidden(true)
                Text("Wind: \(currentWeather.windSpeed.formatted(.measurement(width: .abbreviated, usage: .general)))")
                if let windDirection = currentWeather.windDirection {
                    Text("from \(windDirection.formatted(.measurement(width: .abbreviated, usage: .general)))")
                }
            }
            .font(.callout)
            .foregroundColor(.secondary)

            // Humidity
            HStack {
                Image(systemName: "humidity.fill").accessibilityHidden(true)
                Text("Humidity: \(currentWeather.humidityFraction, format: .percent.precision(.fractionLength(0)))")
            }
            .font(.callout)
            .foregroundColor(.secondary)

            // UV Index
            HStack {
                Image(systemName: "sun.max.trianglebadge.exclamationmark.fill").accessibilityHidden(true)
                Text("UV Index: \(currentWeather.uvIndexValue) (\(currentWeather.uvIndexCategory))")
            }
            .font(.callout)
            .foregroundColor(.secondary)

            // Precipitation
            HStack {
                Image(systemName: "drop.fill").accessibilityHidden(true)
                if let precipitationIntensity = currentWeather.precipitationIntensity, precipitationIntensity.value > 0 {
                    Text("Precipitation: \(formatPrecipitation(precipitationIntensity))")
                } else if let precipitationChanceToday = currentWeather.precipitationChanceToday, precipitationChanceToday > 0 {
                    Text("Precipitation: \(precipitationChanceToday, format: .percent.precision(.fractionLength(0))) chance today")
                } else {
                    Text("Precipitation: None expected")
                }
            }
            .font(.callout)
            .foregroundColor(.secondary)

            // More details will be added here for other sub-tasks
            
        }
        .padding()
        .background(.regularMaterial)
        .cornerRadius(15)
    }
}

// MARK: - Previews

private extension CurrentWeather {
    static var previewData: CurrentWeather {
        CurrentWeather(
            date: Date(),
            temperature: Measurement(value: 22, unit: .celsius),
            conditionDescription: "Mostly Sunny",
            conditionSymbolName: "sun.max.fill",
            feelsLikeTemperature: Measurement(value: 24, unit: .celsius),
            windSpeed: Measurement(value: 10, unit: .kilometersPerHour),
            windDirection: Measurement(value: 90, unit: .degrees),
            humidityFraction: 0.65,
            uvIndexValue: 5,
            uvIndexCategory: "Low",
            precipitationIntensity: Measurement<UnitSpeed>(value: 0.5, unit: .metersPerSecond),
            precipitationChance: 0.1,
            precipitationChanceToday: 0.25,
            pressure: Measurement(value: 1012, unit: UnitPressure.hectopascals)
        )
    }
}

#Preview("Sunny Weather") {
    CurrentWeatherView(currentWeather: .previewData, locationName: "San Francisco, CA, United States")
        .padding()
}

#Preview("Rainy Weather") {
    let rainyWeather = CurrentWeather(
        date: Date(),
        temperature: Measurement(value: 18, unit: .celsius),
        conditionDescription: "Heavy Rain",
        conditionSymbolName: "cloud.rain.fill",
        feelsLikeTemperature: Measurement(value: 16, unit: .celsius),
        windSpeed: Measurement(value: 25, unit: .kilometersPerHour),
        windDirection: Measurement(value: 180, unit: .degrees),
        humidityFraction: 0.85,
        uvIndexValue: 2,
        uvIndexCategory: "Low",
        precipitationIntensity: Measurement<UnitSpeed>(value: 0.0014, unit: .metersPerSecond), // ~5mm/hr
        precipitationChance: 0.9,
        precipitationChanceToday: 0.75,
        pressure: Measurement(value: 1005, unit: UnitPressure.hectopascals)
    )
    
    CurrentWeatherView(currentWeather: rainyWeather, locationName: "New York, NY, United States")
        .padding()
}

