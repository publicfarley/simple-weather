import Foundation

/// Everything the weather effects need from the outside world.
public struct WeatherEnvironment: Sendable {
    public var client: WeatherClient
    public var now: @Sendable () -> Date

    public init(client: WeatherClient, now: @escaping @Sendable () -> Date) {
        self.client = client
        self.now = now
    }
}

/// Forecast loading per coordinate: stale-while-revalidate, with in-flight de-duplication.
public enum WeatherFeature: Feature {
    public struct State: Equatable, Sendable {
        public var forecasts: [Coordinate: LoadState<Forecast>]
        public var inFlight: Set<Coordinate>

        public init(forecasts: [Coordinate: LoadState<Forecast>] = [:], inFlight: Set<Coordinate> = []) {
            self.forecasts = forecasts
            self.inFlight = inFlight
        }
    }

    public enum Action: Sendable {
        case requested(Coordinate, at: Date, force: Bool)
        case loaded(Coordinate, Forecast)
        case failed(Coordinate, WeatherFetchError)
    }

    public enum Effect: Equatable, Sendable {
        case fetch(Coordinate)
    }

    public typealias Environment = WeatherEnvironment

    public static func reduce(_ state: State, _ action: Action) -> Reduced<State, Effect> {
        var next = state
        switch action {
        case let .requested(coordinate, now, force):
            guard !state.inFlight.contains(coordinate) else { return Reduced(state) }
            let existing = state.forecasts[coordinate] ?? .idle
            if !force, case let .loaded(forecast) = existing,
               !Staleness.needsRefresh(fetchedAt: forecast.fetchedAt, now: now) {
                return Reduced(state)
            }
            next.forecasts[coordinate] = .loading(previous: existing.value)
            next.inFlight.insert(coordinate)
            return Reduced(next, effects: [.fetch(coordinate)])

        case let .loaded(coordinate, forecast):
            next.forecasts[coordinate] = .loaded(forecast)
            next.inFlight.remove(coordinate)
            return Reduced(next)

        case let .failed(coordinate, error):
            next.forecasts[coordinate] = .failed(error, previous: state.forecasts[coordinate]?.value)
            next.inFlight.remove(coordinate)
            return Reduced(next)
        }
    }

    public static func perform(_ effect: Effect, _ env: Environment) async -> [Action] {
        switch effect {
        case let .fetch(coordinate):
            do {
                let snapshot = try await env.client.fetch(coordinate)
                let forecast = try Forecast(snapshot: snapshot, fetchedAt: env.now())
                return [.loaded(coordinate, forecast)]
            } catch {
                return [.failed(coordinate, WeatherFetchError(mapping: error))]
            }
        }
    }
}

extension LoadState {
    /// The value to keep showing, if any: the loaded value or the previous one.
    public var value: Value? {
        switch self {
        case .idle: nil
        case let .loading(previous): previous
        case let .loaded(value): value
        case let .failed(_, previous): previous
        }
    }
}
