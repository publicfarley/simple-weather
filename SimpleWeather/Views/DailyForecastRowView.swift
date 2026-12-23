import SwiftUI

struct DailyForecastRowView: View {
    let forecast: DailyForecast

    /// Two lines, for text too large to fit on one.
    var isStacked = false

    private var isToday: Bool { Calendar.current.isDateInToday(forecast.date) }
    private var precipitationChance: Double { forecast.precipitationChanceToday ?? forecast.precipitationChance }

    var body: some View {
        Group {
            if isStacked {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 12) { day; icon }
                    HStack(spacing: 12) { temperatures; Spacer(minLength: 0); precipitation }
                }
            } else {
                HStack(spacing: 12) {
                    day.frame(minWidth: 65, alignment: .leading)
                    icon.frame(minWidth: 30)
                    temperatures
                    Spacer(minLength: 0)
                    precipitation
                }
            }
        }
        .padding(.trailing, 8)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("""
            \(isToday ? "Today" : forecast.date.formatted(.dateTime.weekday(.wide))),
            \(forecast.conditionDescription), 
            high of \(Int(forecast.highTemperature.value.rounded())) degrees, 
            low of \(Int(forecast.lowTemperature.value.rounded())) degrees\(spokenPrecipitation)
        """.replacingOccurrences(of: "  ", with: " ")))
    }

    private var spokenPrecipitation: String {
        precipitationChance > 0 ? ", \(Int(precipitationChance * 100))% chance of precipitation" : ""
    }

    private var day: some View {
        Text(isToday ? "Today" : forecast.date.formatted(.dateTime.weekday(.abbreviated)))
            .font(.subheadline)
            .lineLimit(1)
            .fixedSize()
    }

    private var icon: some View {
        Image(systemName: forecast.conditionSymbolName)
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(.cardSecondary)
            .font(.title3)
    }

    /// Never shrunk to fit, so every row uses the same text size.
    private var temperatures: some View {
        HStack(spacing: 2) {
            Text("\(Int(forecast.highTemperature.value.rounded()))")
                .font(.subheadline)
                .fontWeight(.medium)
            Text("•")
                .foregroundStyle(.cardSecondary)
            Text("\(Int(forecast.lowTemperature.value.rounded()))")
                .font(.subheadline)
                .foregroundStyle(.cardSecondary)
            Text(forecast.highTemperature.unit.symbol)
                .font(.caption2)
                .foregroundStyle(.cardSecondary)
        }
        .lineLimit(1)
        .fixedSize()
    }

    private var precipitation: some View {
        HStack(spacing: 2) {
            Image(systemName: "drop.fill")
                .imageScale(.small)
                .frame(minWidth: 15)
            Text("\(Int(precipitationChance * 100))%")
                .font(.caption2)
                .lineLimit(1)
                .fixedSize()
                .frame(minWidth: 38, alignment: .trailing)
        }
        .foregroundStyle(precipitationChance > 0 ? .rainChance : .cardSecondary)
    }
}

// MARK: - Previews

#Preview("Sunny Day", traits: .sizeThatFitsLayout) {
    DailyForecastRowView(forecast: DailyForecast(
        date: Date(),
        highTemperature: Measurement(value: 25, unit: .celsius),
        lowTemperature: Measurement(value: 15, unit: .celsius),
        conditionSymbolName: "sun.max.fill",
        conditionDescription: "Sunny",
        precipitationChance: 0.1,
        precipitationChanceToday: 0.05
    ))
    .padding()
}

#Preview("Rainy Day", traits: .sizeThatFitsLayout) {
    DailyForecastRowView(forecast: DailyForecast(
        date: Date().addingTimeInterval(86400), // Tomorrow
        highTemperature: Measurement(value: 18, unit: .celsius),
        lowTemperature: Measurement(value: 12, unit: .celsius),
        conditionSymbolName: "cloud.rain.fill",
        conditionDescription: "Rainy",
        precipitationChance: 0.8,
        precipitationChanceToday: nil
    ))
    .padding()
}
