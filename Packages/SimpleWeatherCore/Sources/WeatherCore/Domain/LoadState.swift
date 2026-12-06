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
