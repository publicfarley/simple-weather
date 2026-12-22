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
