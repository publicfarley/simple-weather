import Foundation

public enum Staleness {
    public static let locationMaxAge: TimeInterval = 24 * 60 * 60
    public static let forecastMaxAge: TimeInterval = 30 * 60

    /// Stale when strictly older than `maxAge`. A timestamp in the future is never stale.
    public static func isStale(cachedAt: Date, now: Date, maxAge: TimeInterval) -> Bool {
        now.timeIntervalSince(cachedAt) > maxAge
    }

    public static func needsRefresh(fetchedAt: Date, now: Date, maxAge: TimeInterval = forecastMaxAge) -> Bool {
        isStale(cachedAt: fetchedAt, now: now, maxAge: maxAge)
    }
}
