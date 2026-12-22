import Foundation

/// Time by the sun at one longitude: the sun is highest at hour 12.
public struct SolarTime: Equatable, Sendable {
    /// 1 on January 1.
    public let dayOfYear: Int
    /// 0..<24.
    public let hour: Double

    public init(dayOfYear: Int, hour: Double) {
        self.dayOfYear = dayOfYear
        self.hour = hour
    }

    public init(date: Date, longitude: Double) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        func dayOfYear(_ date: Date) -> Int { calendar.ordinality(of: .day, in: .year, for: date) ?? 1 }

        let meanTime = date.addingTimeInterval(longitude / 15 * 3600)
        let solar = meanTime.addingTimeInterval(Self.equationOfTime(dayOfYear: dayOfYear(meanTime)) * 60)
        self.init(dayOfYear: dayOfYear(solar), hour: solar.timeIntervalSince(calendar.startOfDay(for: solar)) / 3600)
    }

    /// Minutes the real sun runs ahead of a clock that assumes every solar day is equally long.
    private static func equationOfTime(dayOfYear: Int) -> Double {
        let angle = 2 * Double.pi * Double(dayOfYear - 81) / 364
        return 9.87 * sin(2 * angle) - 7.53 * cos(angle) - 1.5 * sin(angle)
    }
}

public enum Sun {
    /// Degrees above the horizon; negative when the sun is down.
    public static func elevation(latitude: Double, at time: SolarTime) -> Double {
        let latitude = latitude * .pi / 180
        let declination = -23.44 * .pi / 180 * cos(2 * .pi * Double(time.dayOfYear + 10) / 365)
        let hourAngle = (time.hour - 12) * 15 * .pi / 180
        let height = sin(latitude) * sin(declination) + cos(latitude) * cos(declination) * cos(hourAngle)
        return asin(min(1, max(-1, height))) * 180 / .pi
    }
}
