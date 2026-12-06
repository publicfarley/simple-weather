import Foundation
import WeatherCore

/// What one card in the Locations sheet shows. Built from store state; holds no behaviour.
struct LocationCardModel: Equatable {
    enum Weather: Equatable {
        /// Nothing to show yet: the card shows "—°".
        case pending
        case unavailable
        case shown(temperature: String, highLow: String?, condition: String, symbolName: String)
    }

    let title: String
    /// Region or address line; may be empty.
    let detail: String
    let timeZone: TimeZone?
    let isCurrent: Bool
    let isSelected: Bool
    let weather: Weather

    init(place: Place, summary: LoadState<WeatherSummary>, isSelected: Bool) {
        isCurrent = place.kind == .current
        title = isCurrent ? "My Location" : place.shortName
        detail = isCurrent ? place.name : PlaceName.detail(fromDisplay: place.name)
        timeZone = place.timeZone
        self.isSelected = isSelected
        weather = Self.weather(from: summary)
    }

    /// The place's local time, e.g. "4:02 AM"; nil when its time zone is not known yet.
    func localTime(at now: Date) -> String? {
        timeZone.map { now.formatted(Date.FormatStyle(date: .omitted, time: .shortened, timeZone: $0)) }
    }

    /// What VoiceOver reads for the card, e.g. "My Location, Toronto, Canada, 6:40 PM, Rain, 10°, H:12° L:5°".
    func accessibilityLabel(at now: Date) -> String {
        let weatherParts: [String] = switch weather {
        case .pending: ["Loading weather"]
        case .unavailable: ["Weather unavailable"]
        case let .shown(temperature, highLow, condition, _): [condition, temperature, highLow].compactMap { $0 }
        }
        return ([title, detail.isEmpty ? nil : detail, localTime(at: now)].compactMap { $0 } + weatherParts)
            .joined(separator: ", ")
    }

    private static func weather(from summary: LoadState<WeatherSummary>) -> Weather {
        if let value = summary.value {
            let highLow = value.high.flatMap { high in
                value.low.map { "H:\(degrees(high)) L:\(degrees($0))" }
            }
            return .shown(temperature: degrees(value.temperature), highLow: highLow,
                          condition: value.conditionDescription, symbolName: value.symbolName)
        }
        if case .failed = summary { return .unavailable }
        return .pending
    }

    private static func degrees(_ t: Measurement<UnitTemperature>) -> String {
        t.roundedUp().formatted(.measurement(width: .narrow, usage: .weather,
                                             numberFormatStyle: .number.precision(.fractionLength(0))))
    }
}
