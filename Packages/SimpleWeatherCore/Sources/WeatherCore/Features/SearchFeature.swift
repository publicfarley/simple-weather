import Foundation

public struct SearchEnvironment: Sendable {
    public var search: @Sendable (String) async throws -> [PlaceCandidate]
    public init(search: @escaping @Sendable (String) async throws -> [PlaceCandidate]) { self.search = search }
}

/// Place search. Every response carries the query it answers; one that no longer matches the
/// query in flight is dropped, so a slow reply can never overwrite a newer one.
public enum SearchFeature: Feature {
    public struct State: Equatable, Sendable {
        public enum Status: Equatable, Sendable {
            case idle
            case searching(String)
            case finished(String)
            case failed(String)
        }
        public var query = ""
        public var results: [PlaceCandidate] = []
        public var status = Status.idle
        public init() {}
    }

    public enum Action: Sendable {
        case queryChanged(String)
        case submitted
        case resultsLoaded(query: String, [PlaceCandidate])
        case failed(query: String, WeatherFetchError)
        case reset
    }

    public enum Effect: Equatable, Sendable { case search(String) }

    public typealias Environment = SearchEnvironment

    private static func trimmed(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }

    public static func reduce(_ state: State, _ action: Action) -> Reduced<State, Effect> {
        var s = state
        switch action {
        case let .queryChanged(q):
            s.query = q
            let t = trimmed(q)
            if t.isEmpty { s.results = [] }
            if s.status != .searching(t) { s.status = .idle }
            return Reduced(s)

        case .submitted:
            let q = trimmed(s.query)
            guard !q.isEmpty, s.status != .searching(q) else { return Reduced(s) }
            s.status = .searching(q)
            return Reduced(s, effects: [.search(q)])

        case let .resultsLoaded(query, results):
            guard s.status == .searching(query), trimmed(s.query) == query else { return Reduced(s) }
            s.results = results
            s.status = .finished(query)
            return Reduced(s)

        case let .failed(query, error):
            guard s.status == .searching(query), trimmed(s.query) == query else { return Reduced(s) }
            s.results = []
            s.status = .failed(error.message)
            return Reduced(s)

        case .reset:
            return Reduced(State())
        }
    }

    public static func perform(_ effect: Effect, _ env: Environment) async -> [Action] {
        switch effect {
        case let .search(query):
            do {
                return [.resultsLoaded(query: query, try await env.search(query))]
            } catch is CancellationError {
                return []
            } catch {
                return [.failed(query: query, WeatherFetchError(mapping: error))]
            }
        }
    }
}
