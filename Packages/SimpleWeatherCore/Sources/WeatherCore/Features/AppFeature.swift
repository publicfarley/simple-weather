import Foundation

/// All the shell's capabilities, grouped by feature.
public struct AppEnvironment: Sendable {
    public var weather: WeatherEnvironment
    public var location: LocationEnvironment
    public var places: PlacesEnvironment
    public var search: SearchEnvironment

    public init(weather: WeatherEnvironment, location: LocationEnvironment, places: PlacesEnvironment,
                search: SearchEnvironment) {
        self.search = search
        self.weather = weather
        self.location = location
        self.places = places
    }
}

/// Root feature. It composes weather, location and places, and owns the wiring between them:
/// a new fix becomes the current place, and a change of the selected place loads its weather.
public enum AppFeature: Feature {
    public struct State: Equatable, Sendable {
        public var weather = WeatherFeature.State()
        public var location = LocationFeature.State()
        public var places = PlacesFeature.State()
        public var search = SearchFeature.State()
        public var summaries = SummariesFeature.State()
        public var isSplashVisible = true
        /// The time of the latest action that carried one; used for wired weather requests.
        public var clock = Date.distantPast
        public init() {}
    }

    public enum Action: Sendable {
        case weather(WeatherFeature.Action)
        case location(LocationFeature.Action)
        case places(PlacesFeature.Action)
        case search(SearchFeature.Action)
        case summaries(SummariesFeature.Action)
        case appLaunched(at: Date)
        case scenePhaseBecameActive(at: Date)
        case selected(PlaceID, at: Date)
        case useCurrentLocationTapped(at: Date)
        case refreshRequested(at: Date)
        case splashTimerFinished
        /// The Locations sheet appeared: load card summaries for every place that needs one.
        case locationsOpened(at: Date)
    }

    public enum Effect: Equatable, Sendable {
        case weather(WeatherFeature.Effect)
        case location(LocationFeature.Effect)
        case places(PlacesFeature.Effect)
        case search(SearchFeature.Effect)
        case summaries(SummariesFeature.Effect)
        case startSplashTimer(seconds: Int)
    }

    public typealias Environment = AppEnvironment

    public static func reduce(_ state: State, _ action: Action) -> Reduced<State, Effect> {
        var s = state
        var effects: [Effect] = []
        var weatherRequest: Bool?          // nil: none; otherwise `force`

        func weather(_ a: WeatherFeature.Action) {
            let r = WeatherFeature.reduce(s.weather, a); s.weather = r.state; effects += r.effects.map(Effect.weather)
        }
        func location(_ a: LocationFeature.Action) {
            let r = LocationFeature.reduce(s.location, a); s.location = r.state; effects += r.effects.map(Effect.location)
        }
        func places(_ a: PlacesFeature.Action) {
            let r = PlacesFeature.reduce(s.places, a); s.places = r.state; effects += r.effects.map(Effect.places)
        }

        func search(_ a: SearchFeature.Action) {
            let r = SearchFeature.reduce(s.search, a); s.search = r.state; effects += r.effects.map(Effect.search)
        }
        func summaries(_ a: SummariesFeature.Action) {
            let r = SummariesFeature.reduce(s.summaries, a); s.summaries = r.state
            effects += r.effects.map(Effect.summaries)
        }

        switch action {
        case let .weather(a): weather(a)
        case let .location(a):
            if case let .fixReceived(_, at) = a { s.clock = at }
            location(a)
        case let .places(a):
            places(a)
            if case .add = a { search(.reset) }
        case let .search(a): search(a)
        case let .summaries(a): summaries(a)
        case let .locationsOpened(at):
            s.clock = at
            summaries(.requested(s.coordinatesNeedingSummaries(now: at), at: at))
        case let .appLaunched(at):
            s.clock = at
            effects.append(.startSplashTimer(seconds: 3))
            location(.launched)
            places(.launched)
        case let .scenePhaseBecameActive(at):
            s.clock = at
            location(.refreshRequested)
            places(.selectCurrent)
            weatherRequest = false
        case let .selected(id, at):
            s.clock = at
            places(.select(id))
        case let .useCurrentLocationTapped(at):
            s.clock = at
            location(.refreshRequested)
            places(.selectCurrent)
        case .splashTimerFinished:
            s.isSplashVisible = false
        case let .refreshRequested(at):
            s.clock = at
            location(.refreshRequested)
            weatherRequest = true
        }

        if let fix = s.location.fix, fix != state.location.fix { places(.currentCoordinateChanged(fix)) }

        if let coordinate = s.places.selected?.coordinate {
            if coordinate != state.places.selected?.coordinate || weatherRequest != nil {
                weather(.requested(coordinate, at: s.clock, force: weatherRequest ?? false))
            }
        }
        return Reduced(s, effects: effects)
    }

    public static func perform(_ effect: Effect, _ env: Environment) async -> [Action] {
        switch effect {
        case let .weather(e): return await WeatherFeature.perform(e, env.weather).map(Action.weather)
        case let .location(e): return await LocationFeature.perform(e, env.location).map(Action.location)
        case let .places(e): return await PlacesFeature.perform(e, env.places).map(Action.places)
        case let .search(e): return await SearchFeature.perform(e, env.search).map(Action.search)
        case let .summaries(e): return await SummariesFeature.perform(e, env.weather).map(Action.summaries)
        case let .startSplashTimer(seconds):
            do { try await env.location.sleep(.seconds(seconds)) } catch { return [] }
            return [.splashTimerFinished]
        }
    }
}

extension AppFeature.State {
    /// True while the selected place's forecast is being fetched; pull-to-refresh waits on it.
    public var isLoadingSelectedWeather: Bool {
        places.selected.map { weather.inFlight.contains($0.coordinate) } ?? false
    }

    /// Every place's coordinate, current first, except those whose full forecast is fresh or loading:
    /// their cards reuse it.
    func coordinatesNeedingSummaries(now: Date) -> [Coordinate] {
        var seen = Set<Coordinate>()
        return ([places.current].compactMap { $0 } + places.saved).map(\.coordinate).filter { coordinate in
            guard seen.insert(coordinate).inserted, !weather.inFlight.contains(coordinate) else { return false }
            guard case let .loaded(forecast) = weather.forecasts[coordinate] else { return true }
            return Staleness.needsRefresh(fetchedAt: forecast.fetchedAt, now: now)
        }
    }

    /// The weather to draw behind the selected place. While its forecast loads, the card's summary
    /// stands in, so the background doesn't wait for it.
    public var backgroundWeather: SceneWeather? {
        guard let coordinate = places.selected?.coordinate else { return nil }
        switch weather.forecasts[coordinate] ?? .idle {
        case let .loaded(forecast), let .loading(.some(forecast)), let .failed(_, .some(forecast)): return forecast.current.scene
        case .idle, .loading(.none): return summaries.summaries[coordinate]?.value?.scene
        case .failed(_, .none): return nil
        }
    }

    /// What a location card shows: from the full forecast when it is at least as new as the summary,
    /// otherwise the summary's own state.
    public func cardSummary(for coordinate: Coordinate, now: Date) -> LoadState<WeatherSummary> {
        let summary = summaries.summaries[coordinate]
        if let forecastState = weather.forecasts[coordinate], let forecast = forecastState.value,
           summary?.value.map({ forecast.fetchedAt >= $0.fetchedAt }) ?? true {
            return forecastState.map { WeatherSummary(forecast: $0, now: now) }
        }
        return summary ?? .idle
    }
}
