import Foundation

/// How the weather looks in the live background. Every value is 0...1 except `windSpeed`.
public struct SceneWeather: Equatable, Sendable {
    public let cloudCover: Double
    /// How dark and heavy the clouds are.
    public let darkness: Double
    public let fog: Double
    public let rain: Double
    public let snow: Double
    /// How strongly lightning shows.
    public let storm: Double
    /// Meters per second.
    public let windSpeed: Double

    public init(cloudCover: Double, darkness: Double, fog: Double, rain: Double = 0, snow: Double = 0,
                storm: Double = 0, windSpeed: Double) {
        self.cloudCover = cloudCover
        self.darkness = darkness
        self.fog = fog
        self.rain = rain
        self.snow = snow
        self.storm = storm
        self.windSpeed = windSpeed
    }
}

/// Looks tuned by eye in the browser prototype.
extension SceneWeather {
    public static let clear = SceneWeather(cloudCover: 0.10, darkness: 0, fog: 0.04, windSpeed: 2)
    public static let partlyCloudy = SceneWeather(cloudCover: 0.46, darkness: 0.10, fog: 0.06, windSpeed: 4)
    public static let overcast = SceneWeather(cloudCover: 0.88, darkness: 0.40, fog: 0.16, windSpeed: 5)
    public static let fog = SceneWeather(cloudCover: 0.70, darkness: 0.20, fog: 0.90, windSpeed: 1)
    public static let rain = SceneWeather(cloudCover: 0.92, darkness: 0.55, fog: 0.32, rain: 0.45, windSpeed: 5)
    public static let heavyRain = SceneWeather(cloudCover: 1, darkness: 0.75, fog: 0.45, rain: 1, windSpeed: 9)
    public static let thunderstorm = SceneWeather(cloudCover: 0.96, darkness: 0.95, fog: 0.30, rain: 0.8, storm: 1, windSpeed: 11)
    public static let snow = SceneWeather(cloudCover: 0.90, darkness: 0.30, fog: 0.42, snow: 0.5, windSpeed: 3)
    public static let blizzard = SceneWeather(cloudCover: 1, darkness: 0.45, fog: 0.80, snow: 1, windSpeed: 16)
}

/// Live weather. The approved looks above set the character; live values adjust it.
extension SceneWeather {
    /// The raw condition is used because `Condition` merges flurries, snow and blizzard.
    /// Unusable values fall back to the condition's usual look: a background never fails a forecast.
    public init(conditionRaw: String, cloudCover: Double, visibility: Measurement<UnitLength>, windSpeed: Measurement<UnitSpeed>) {
        let look = Self.look(forConditionRaw: conditionRaw)
        let wind = windSpeed.converted(to: .metersPerSecond).value
        self.init(
            cloudCover: cloudCover.isFinite ? min(1, max(0, cloudCover)) : look.cloudCover,
            darkness: look.darkness,
            fog: max(look.fog, Self.fog(visibilityKilometers: visibility.converted(to: .kilometers).value)),
            rain: look.rain, snow: look.snow, storm: look.storm,
            // The range the looks were tuned for: clouds always drift, but never race.
            windSpeed: wind.isFinite ? min(16, max(1, wind)) : look.windSpeed
        )
    }

    fileprivate static func look(forConditionRaw raw: String) -> SceneWeather {
        switch raw {
        case "clear", "mostlyClear", "hot", "frigid": .clear
        case "cloudy", "mostlyCloudy": .overcast
        case "foggy": .fog
        case "haze", "smoky", "blowingDust": partlyCloudy.with(fog: 0.5)
        case "drizzle", "freezingDrizzle": rain.with(rain: 0.25)
        case "rain", "freezingRain": .rain
        case "heavyRain", "hail", "hurricane", "tropicalStorm": .heavyRain
        case "isolatedThunderstorms", "scatteredThunderstorms", "strongStorms", "thunderstorms": .thunderstorm
        case "sunShowers": partlyCloudy.with(rain: 0.45)
        case "sunFlurries": partlyCloudy.with(snow: 0.25)
        case "flurries": snow.with(snow: 0.25)
        case "snow": .snow
        case "heavySnow", "blowingSnow": snow.with(snow: 0.8)
        case "blizzard": .blizzard
        case "sleet", "wintryMix": snow.with(rain: 0.25, snow: 0.25)
        default: .partlyCloudy // includes "partlyCloudy", "breezy" and "windy"
        }
    }

    /// Fog that hides terrain at the given distance. 10 km or more counts as clear air, so ordinary
    /// days keep their tuned look. Koschmieder's law gives the haze per km as 3.912 / visibility;
    /// the shader's haze per km is 1.7 * fog², plus a little for falling rain and snow.
    private static func fog(visibilityKilometers visibility: Double) -> Double {
        guard visibility.isFinite, visibility >= 0, visibility < 10 else { return 0 }
        let extraHaze = 3.912 / max(visibility, 0.01) - 3.912 / 10
        return min(1, (extraHaze / 1.7).squareRoot())
    }

    private func with(fog: Double? = nil, rain: Double? = nil, snow: Double? = nil) -> SceneWeather {
        SceneWeather(cloudCover: cloudCover, darkness: darkness, fog: fog ?? self.fog, rain: rain ?? self.rain,
                     snow: snow ?? self.snow, storm: storm, windSpeed: windSpeed)
    }
}

/// Every distinct look the background can have, for showing one on request. Raw values are WeatherKit's names.
public enum WeatherLook: String, CaseIterable, Identifiable, Sendable {
    case clear, partlyCloudy, cloudy, foggy, haze, drizzle, sunShowers, rain, heavyRain, thunderstorms
    case sleet, sunFlurries, flurries, snow, heavySnow, blizzard

    public var id: Self { self }

    public var weather: SceneWeather { SceneWeather.look(forConditionRaw: rawValue) }
}
