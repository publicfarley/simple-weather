import Foundation

/// The weather boundary as a value: one combined fetch per refresh. `WeatherLive` supplies the
/// WeatherKit implementation; tests supply stubs.
public struct WeatherClient: Sendable {
    public var fetch: @Sendable (Coordinate) async throws -> WeatherSnapshot
    public init(fetch: @escaping @Sendable (Coordinate) async throws -> WeatherSnapshot) { self.fetch = fetch }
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
