/// Root feature. Only the weather slice exists so far; location, places and search join in later phases.
public enum AppFeature: Feature {
    public struct State: Equatable, Sendable {
        public var weather: WeatherFeature.State
        public init(weather: WeatherFeature.State = .init()) { self.weather = weather }
    }

    public enum Action: Sendable {
        case weather(WeatherFeature.Action)
    }

    public enum Effect: Equatable, Sendable {
        case weather(WeatherFeature.Effect)
    }

    public typealias Environment = WeatherEnvironment

    public static func reduce(_ state: State, _ action: Action) -> Reduced<State, Effect> {
        switch action {
        case let .weather(inner):
            let r = WeatherFeature.reduce(state.weather, inner)
            return Reduced(State(weather: r.state), effects: r.effects.map(Effect.weather))
        }
    }

    public static func perform(_ effect: Effect, _ env: Environment) async -> [Action] {
        switch effect {
        case let .weather(inner):
            await WeatherFeature.perform(inner, env).map(Action.weather)
        }
    }
}
