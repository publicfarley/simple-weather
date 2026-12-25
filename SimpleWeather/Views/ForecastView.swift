import SwiftUI

struct ForecastView: View {
    let dailyForecasts: [DailyForecast]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if dailyForecasts.isEmpty {
                Text("Forecast data is not available.")
                    .foregroundStyle(.cardSecondary)
                    .padding()
            } else {
                // Chosen for all rows together, so they always match.
                ViewThatFits(in: .horizontal) {
                    rows(isStacked: false)
                    rows(isStacked: true)
                }
            }
        }
        .padding(.vertical, 8)
        .weatherCard()
    }

    private func rows(isStacked: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(dailyForecasts) { forecast in
                DailyForecastRowView(forecast: forecast, isStacked: isStacked)

                // Add a divider between rows, except after the last one
                if forecast.id != dailyForecasts.last?.id {
                    Divider()
                        .padding(.leading)
                }
            }
        }
    }
}

// MARK: - Previews

#Preview {
    ForecastView(dailyForecasts: ForecastView.previewForecastData)
        .padding()
}

private extension ForecastView {
    static var previewForecastData: [DailyForecast] {
        (0..<7).map { i in
            DailyForecast(
                date: Date().addingTimeInterval(Double(i) * 86400),
                highTemperature: Measurement(value: Double.random(in: 15...25), unit: .celsius),
                lowTemperature: Measurement(value: Double.random(in: 5...15), unit: .celsius),
                conditionSymbolName: ["sun.max.fill", "cloud.fill", "cloud.rain.fill", "cloud.snow.fill"][i % 4],
                conditionDescription: ["Sunny", "Cloudy", "Rainy", "Snowy"][i % 4],
                precipitationChance: Double.random(in: 0...1),
                precipitationChanceToday: i == 0 ? Double.random(in: 0...0.5) : nil
            )
        }
    }
}
