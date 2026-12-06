public enum WeatherFetchError: Error, Equatable, Sendable {
    case offline, timedOut, noResults, throttled
    case malformed(String)
}

public enum LoadState<Value: Equatable & Sendable>: Equatable, Sendable {
    case idle
    case loading(previous: Value?)
    case loaded(Value)
    case failed(WeatherFetchError, previous: Value?)
}

extension WeatherFetchError {
    /// Short user-facing text for a failure.
    public var message: String {
        switch self {
        case .offline: "You appear to be offline. Check your connection and try again."
        case .timedOut: "The request timed out. Please try again."
        case .noResults: "No results were found."
        case .throttled: "Too many requests. Please wait a moment and try again."
        case .malformed: "Something went wrong. Please try again."
        }
    }
}
