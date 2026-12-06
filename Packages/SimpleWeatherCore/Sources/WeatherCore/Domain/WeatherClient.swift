import Foundation

/// The weather boundary as a value: one combined fetch per refresh. `WeatherLive` supplies the
/// WeatherKit implementation; tests supply stubs.
public struct WeatherClient: Sendable {
    public var fetch: @Sendable (Coordinate) async throws -> WeatherSnapshot
    /// The smaller request behind a location card: current conditions and daily only.
    public var fetchSummary: @Sendable (Coordinate) async throws -> WeatherSummarySnapshot

    public init(fetch: @escaping @Sendable (Coordinate) async throws -> WeatherSnapshot,
                fetchSummary: @escaping @Sendable (Coordinate) async throws -> WeatherSummarySnapshot) {
        self.fetch = fetch
        self.fetchSummary = fetchSummary
    }

    /// A client whose summary is cut from the full fetch; for stubs that only care about `fetch`.
    public init(fetch: @escaping @Sendable (Coordinate) async throws -> WeatherSnapshot) {
        self.init(fetch: fetch, fetchSummary: { coordinate in
            let snapshot = try await fetch(coordinate)
            return WeatherSummarySnapshot(current: snapshot.current, daily: snapshot.daily)
        })
    }
}

extension WeatherFetchError {
    /// Maps a thrown error from the boundary. Already-mapped errors pass through.
    public init(mapping error: Error) {
        if let e = error as? WeatherFetchError { self = e; return }
        if let u = error as? URLError {
            switch u.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .cannotFindHost, .cannotConnectToHost:
                self = .offline
            case .timedOut: self = .timedOut
            default: self = .malformed("URLError \(u.code.rawValue)")
            }
            return
        }
        self = .malformed(String(describing: error))
    }
}
