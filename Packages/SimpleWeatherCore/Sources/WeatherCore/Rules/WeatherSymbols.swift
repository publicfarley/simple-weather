import Foundation

public enum WeatherSymbols {
    private static let filled: [String: String] = [
        "sun.max": "sun.max.fill", "sun.min": "sun.min.fill",
        "cloud": "cloud.fill", "cloud.sun": "cloud.sun.fill", "cloud.moon": "cloud.moon.fill",
        "cloud.rain": "cloud.rain.fill", "cloud.drizzle": "cloud.drizzle.fill",
        "cloud.heavyrain": "cloud.heavyrain.fill", "cloud.snow": "cloud.snow.fill",
        "cloud.sleet": "cloud.sleet.fill", "cloud.hail": "cloud.hail.fill",
        "cloud.bolt": "cloud.bolt.fill", "cloud.bolt.rain": "cloud.bolt.rain.fill",
        "smoke": "smoke.fill", "moon": "moon.fill", "moon.stars": "moon.stars.fill",
    ]

    /// Filled SF Symbol variant; unknown or already-filled names pass through unchanged.
    public static func filledSymbol(for name: String) -> String { filled[name] ?? name }

    public enum Tint: Equatable, Sendable { case sun, rain, snow, cloud, neutral }

    /// Icon tint category. Order matters: "sun" wins over "cloud" ("cloud.sun").
    public static func tint(for symbolName: String) -> Tint {
        let s = symbolName.lowercased()
        if s.contains("sun") { return .sun }
        if ["rain", "drizzle", "shower"].contains(where: s.contains) { return .rain }
        if ["snow", "sleet", "ice"].contains(where: s.contains) { return .snow }
        if ["cloud", "fog", "mist"].contains(where: s.contains) { return .cloud }
        return .neutral
    }
}
