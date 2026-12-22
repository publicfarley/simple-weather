import Foundation

/// A plain-value mirror of the WeatherKit fields the app uses. WeatherKit's own types have no
/// public initializers, so `WeatherLive` copies them into this (no logic) and the core parses it.
public struct WeatherSnapshot: Equatable, Sendable {
    public struct Current: Equatable, Sendable {
        public var date: Date
        public var temperature: Measurement<UnitTemperature>
        public var apparentTemperature: Measurement<UnitTemperature>
        public var windSpeed: Measurement<UnitSpeed>
        public var windDirection: Measurement<UnitAngle>?
        public var humidity: Double
        public var uvIndex: Int
        public var conditionRaw: String
        public var conditionDescription: String
        public var symbolName: String
        public var precipitationIntensity: Measurement<UnitSpeed>?
        public var pressure: Measurement<UnitPressure>
        public var cloudCover: Double
        public var visibility: Measurement<UnitLength>
        public var isDaylight: Bool

        public init(date: Date, temperature: Measurement<UnitTemperature>, apparentTemperature: Measurement<UnitTemperature>,
                    windSpeed: Measurement<UnitSpeed>, windDirection: Measurement<UnitAngle>?, humidity: Double,
                    uvIndex: Int, conditionRaw: String, conditionDescription: String, symbolName: String,
                    precipitationIntensity: Measurement<UnitSpeed>?, pressure: Measurement<UnitPressure>,
                    cloudCover: Double, visibility: Measurement<UnitLength>, isDaylight: Bool) {
            self.date = date; self.temperature = temperature; self.apparentTemperature = apparentTemperature
            self.windSpeed = windSpeed; self.windDirection = windDirection; self.humidity = humidity
            self.uvIndex = uvIndex; self.conditionRaw = conditionRaw; self.conditionDescription = conditionDescription
            self.symbolName = symbolName; self.precipitationIntensity = precipitationIntensity; self.pressure = pressure
            self.cloudCover = cloudCover; self.visibility = visibility; self.isDaylight = isDaylight
        }
    }

    public struct Hour: Equatable, Sendable {
        public var date: Date
        public var temperature: Measurement<UnitTemperature>
        public var conditionRaw: String
        public var conditionDescription: String
        public var symbolName: String
        public var precipitationChance: Double

        public init(date: Date, temperature: Measurement<UnitTemperature>, conditionRaw: String,
                    conditionDescription: String, symbolName: String, precipitationChance: Double) {
            self.date = date; self.temperature = temperature; self.conditionRaw = conditionRaw
            self.conditionDescription = conditionDescription; self.symbolName = symbolName
            self.precipitationChance = precipitationChance
        }
    }

    public struct Day: Equatable, Sendable {
        public var date: Date
        public var high: Measurement<UnitTemperature>
        public var low: Measurement<UnitTemperature>
        public var conditionRaw: String
        public var conditionDescription: String
        public var symbolName: String
        public var precipitationChance: Double

        public init(date: Date, high: Measurement<UnitTemperature>, low: Measurement<UnitTemperature>,
                    conditionRaw: String, conditionDescription: String, symbolName: String, precipitationChance: Double) {
            self.date = date; self.high = high; self.low = low; self.conditionRaw = conditionRaw
            self.conditionDescription = conditionDescription; self.symbolName = symbolName
            self.precipitationChance = precipitationChance
        }
    }

    public var current: Current
    public var hourly: [Hour]
    public var daily: [Day]

    public init(current: Current, hourly: [Hour], daily: [Day]) {
        self.current = current; self.hourly = hourly; self.daily = daily
    }
}
