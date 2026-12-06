/// Weather condition parsed from WeatherKit's `WeatherCondition` raw value at the boundary.
public enum Condition: Equatable, Sendable {
    case clear, partlyCloudy, cloudy, fog, drizzle, rain, heavyRain, freezingRain
    case snow, sleet, showers, thunderstorm, wind, other(String)

    public init(rawValue: String) {
        switch rawValue {
        case "clear", "mostlyClear", "hot": self = .clear
        case "partlyCloudy": self = .partlyCloudy
        case "cloudy", "mostlyCloudy": self = .cloudy
        case "foggy", "haze", "smoky", "blowingDust": self = .fog
        case "drizzle": self = .drizzle
        case "rain": self = .rain
        case "heavyRain": self = .heavyRain
        case "freezingRain", "freezingDrizzle": self = .freezingRain
        case "snow", "heavySnow", "flurries", "blowingSnow", "blizzard", "frigid": self = .snow
        case "sleet", "wintryMix": self = .sleet
        case "isolatedThunderstorms", "scatteredThunderstorms", "strongStorms", "thunderstorms",
             "hurricane", "tropicalStorm": self = .thunderstorm
        case "sunShowers", "sunFlurries": self = .showers
        case "breezy", "windy": self = .wind
        default: self = .other(rawValue)
        }
    }
}
