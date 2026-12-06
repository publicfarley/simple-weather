import Foundation

/// Weather summaries for the location cards, per coordinate: stale-while-revalidate, with
/// in-flight de-duplication. Uses the same staleness rule as full forecasts.
public enum SummariesFeature: Feature {
    public struct State: Equatable, Sendable {
        public var summaries: [Coordinate: LoadState<WeatherSummary>]
        public var inFlight: Set<Coordinate>

        public init(summaries: [Coordinate: LoadState<WeatherSummary>] = [:], inFlight: Set<Coordinate> = []) {
            self.summaries = summaries
            self.inFlight = inFlight
        }
    }

    public enum Action: Sendable {
        case requested([Coordinate], at: Date)
        case loaded(Coordinate, WeatherSummary)
        case failed(Coordinate, WeatherFetchError)
    }

    public enum Effect: Equatable, Sendable {
        case fetch(Coordinate)
    }

    public typealias Environment = WeatherEnvironment

    public static func reduce(_ state: State, _ action: Action) -> Reduced<State, Effect> {
        var next = state
        switch action {
        case let .requested(coordinates, now):
            var effects: [Effect] = []
            for coordinate in coordinates where !next.inFlight.contains(coordinate) {
                let existing = next.summaries[coordinate] ?? .idle
                if case let .loaded(summary) = existing,
                   !Staleness.needsRefresh(fetchedAt: summary.fetchedAt, now: now) {
                    continue
                }
                next.summaries[coordinate] = .loading(previous: existing.value)
                next.inFlight.insert(coordinate)
                effects.append(.fetch(coordinate))
            }
            return Reduced(next, effects: effects)

        case let .loaded(coordinate, summary):
            next.summaries[coordinate] = .loaded(summary)
            next.inFlight.remove(coordinate)
            return Reduced(next)

        case let .failed(coordinate, error):
            next.summaries[coordinate] = .failed(error, previous: state.summaries[coordinate]?.value)
            next.inFlight.remove(coordinate)
            return Reduced(next)
        }
    }

    public static func perform(_ effect: Effect, _ env: Environment) async -> [Action] {
        switch effect {
        case let .fetch(coordinate):
            do {
                let snapshot = try await env.client.fetchSummary(coordinate)
                return [.loaded(coordinate, try WeatherSummary(snapshot: snapshot, fetchedAt: env.now()))]
            } catch {
                return [.failed(coordinate, WeatherFetchError(mapping: error))]
            }
        }
    }
}

extension LoadState {
    /// The same state with its value (current or previous) transformed.
    public func map<T>(_ transform: (Value) -> T) -> LoadState<T> {
        switch self {
        case .idle: .idle
        case let .loading(previous): .loading(previous: previous.map(transform))
        case let .loaded(value): .loaded(transform(value))
        case let .failed(error, previous): .failed(error, previous: previous.map(transform))
        }
    }
}
