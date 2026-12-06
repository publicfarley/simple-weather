import Foundation

public enum ForecastWindows {
    public static let maxHours = 12
    public static let maxDays = 7

    /// End of the calendar day containing `now`.
    public static func endOfDay(_ now: Date, calendar: Calendar) -> Date {
        calendar.dateInterval(of: .day, for: now)?.end ?? now.addingTimeInterval(86_400)
    }

    /// Hours from `now` to the end of the day, at most 12.
    public static func hourly<T: Dated>(_ hours: [T], now: Date, calendar: Calendar) -> [T] {
        Array(restOfDay(hours, now: now, calendar: calendar).prefix(maxHours))
    }

    /// Days starting from the start of today, at most 7.
    public static func daily<T: Dated>(_ days: [T], now: Date, calendar: Calendar) -> [T] {
        let today = calendar.startOfDay(for: now)
        return Array(days.filter { $0.date >= today }.prefix(maxDays))
    }

    public static func isToday(_ date: Date, now: Date, calendar: Calendar) -> Bool {
        calendar.isDate(date, inSameDayAs: now)
    }

    /// Highest precipitation chance across the rest of today; nil when no hours remain.
    public static func maxPrecipitationRestOfToday<T: Dated & HasPrecipitationChance>(
        _ hours: [T], now: Date, calendar: Calendar
    ) -> Double? {
        restOfDay(hours, now: now, calendar: calendar).map(\.precipitationChance).max()
    }

    private static func restOfDay<T: Dated>(_ hours: [T], now: Date, calendar: Calendar) -> [T] {
        let end = endOfDay(now, calendar: calendar)
        return hours.filter { $0.date >= now && $0.date <= end }
    }
}
