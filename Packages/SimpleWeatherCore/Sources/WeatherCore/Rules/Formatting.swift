import Foundation

public enum WeatherFormatting {
    /// Precipitation intensity as text: "Trace" under 0.1 mm/h, one decimal under 1, else whole mm/h.
    public static func precipitation(_ intensity: Measurement<UnitSpeed>) -> String {
        // 1 m/s = 3_600_000 mm/h (the pre-extraction code used 3600, overstating intensity 1000x)
        let mmPerHour = intensity.converted(to: .metersPerSecond).value * 3_600_000
        if mmPerHour < 0.1 { return "Trace" }
        if mmPerHour < 1.0 { return String(format: "%.1f mm/h", mmPerHour) }
        return String(format: "%.0f mm/h", mmPerHour)
    }
}
